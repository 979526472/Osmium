/*
 * Osmium H.264/HEVC low-latency video sink for HarmonyOS.
 *
 * ArkTS owns the wire protocol and hands reassembled Annex-B access units to
 * this module. Frames are pushed into a system OH_VideoDecoder in surface mode
 * so they are composited directly by the render service (no JS pixel copies).
 */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <pthread.h>
#include <time.h>

#include <napi/native_api.h>
#include <hilog/log.h>
#include <native_window/external_window.h>
#include <multimedia/player_framework/native_avcodec_videodecoder.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avbuffer_info.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avcapability.h>

#undef LOG_DOMAIN
#define LOG_DOMAIN 0x0D01
#undef LOG_TAG
#define LOG_TAG "OsmiumDec"
#define LOGI(...) OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)
#define LOGW(...) OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)
#define LOGE(...) OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)

#define MIME_H264 "video/avc"
#define MIME_HEVC "video/hevc"
#define QUEUE_CAP 6
#define INPUT_CAP 32

typedef struct {
  uint32_t index;
  OH_AVBuffer *buffer;
} DecoderInput;

typedef struct {
  uint8_t *data;
  int32_t size;
  int64_t pts;
  uint32_t flags;
} Frame;

typedef struct {
  OH_AVCodec *codec;
  OHNativeWindow *window;
  pthread_mutex_t lock;
  Frame queue[QUEUE_CAP];
  int head;
  int tail;
  int count;
  DecoderInput pending[INPUT_CAP];
  int input_head;
  int input_count;
  int need_key;
  int started;
  int mime; /* 1 = H.264, 2 = HEVC */
  int width;
  int height;
  int64_t frames_in;
  int64_t frames_out;
  int64_t dropped;
  int64_t last_pts;
  int last_error;
  int stream_width;
  int stream_height;
  int eos;
} Decoder;

static Decoder g;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;

static void decoder_once(void) {
  memset(&g, 0, sizeof(g));
  pthread_mutexattr_t attr;
  pthread_mutexattr_init(&attr);
  pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&g.lock, &attr);
  pthread_mutexattr_destroy(&attr);
}

static int64_t now_us(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000LL + ts.tv_nsec / 1000LL;
}

static void clear_queue_locked(void) {
  while (g.count > 0) {
    Frame *f = &g.queue[g.head];
    free(f->data);
    f->data = NULL;
    g.head = (g.head + 1) % QUEUE_CAP;
    g.count--;
  }
  g.head = 0;
  g.tail = 0;
}

static void discard_backlog_locked(void) {
  g.dropped += g.count;
  clear_queue_locked();
}

static void retain_input_locked(uint32_t index, OH_AVBuffer *buffer) {
  if (g.input_count == INPUT_CAP || buffer == NULL) return;
  int slot = (g.input_head + g.input_count) % INPUT_CAP;
  g.pending[slot] = (DecoderInput){index, buffer};
  g.input_count++;
}

static int queue_push_locked(const uint8_t *data, int32_t size, uint32_t flags) {
  if (data == NULL || size <= 0) {
    return 0;
  }
  if (g.count >= QUEUE_CAP) {
    g.dropped++;
    return 0;
  }
  uint8_t *copy = (uint8_t *)malloc((size_t)size);
  if (copy == NULL) {
    g.dropped++;
    return 0;
  }
  memcpy(copy, data, (size_t)size);
  Frame *f = &g.queue[g.tail];
  f->data = copy;
  f->size = size;
  f->pts = now_us();
  f->flags = flags;
  g.tail = (g.tail + 1) % QUEUE_CAP;
  g.count++;
  return 1;
}

/* Copies a frame into the codec's input buffer and pushes it. Lock held. */
static int feed_index_locked(uint32_t index, OH_AVBuffer *buffer, Frame *f) {
  if (buffer == NULL) {
    return 0;
  }
  uint8_t *addr = OH_AVBuffer_GetAddr(buffer);
  const int32_t cap = OH_AVBuffer_GetCapacity(buffer);
  if (addr == NULL || cap <= 0 || f->size > cap) {
    LOGW("input buffer too small (cap=%{public}d need=%{public}d)", cap, f->size);
    if (addr != NULL && cap > 0) retain_input_locked(index, buffer);
    g.dropped++;
    return 0;
  }
  memcpy(addr, f->data, (size_t)f->size);

  OH_AVCodecBufferAttr attr;
  memset(&attr, 0, sizeof(attr));
  attr.pts = f->pts > g.last_pts ? f->pts : g.last_pts + 1;
  g.last_pts = attr.pts;
  attr.size = f->size;
  attr.offset = 0;
  attr.flags = f->flags;
  if (OH_AVBuffer_SetBufferAttr(buffer, &attr) != AV_ERR_OK) {
    LOGE("SetBufferAttr failed");
    retain_input_locked(index, buffer);
    g.dropped++;
    return 0;
  }
  const OH_AVErrCode rc = OH_VideoDecoder_PushInputBuffer(g.codec, index);
  if (rc != AV_ERR_OK) {
    g.last_error = (int)rc;
    g.dropped++;
    LOGW("PushInputBuffer failed rc=%{public}d", (int)rc);
    return 0;
  }
  g.frames_in++;
  return 1;
}

static void on_error(OH_AVCodec *codec, int32_t errorCode, void *userData) {
  (void)codec;
  (void)userData;
  pthread_mutex_lock(&g.lock);
  g.last_error = errorCode;
  pthread_mutex_unlock(&g.lock);
  LOGE("decoder error %{public}d", errorCode);
}

static void on_stream_changed(OH_AVCodec *codec, OH_AVFormat *format, void *userData) {
  (void)codec;
  (void)userData;
  int32_t w = 0;
  int32_t h = 0;
  if (format != NULL) {
    OH_AVFormat_GetIntValue(format, OH_MD_KEY_WIDTH, &w);
    OH_AVFormat_GetIntValue(format, OH_MD_KEY_HEIGHT, &h);
  }
  pthread_mutex_lock(&g.lock);
  g.stream_width = w;
  g.stream_height = h;
  pthread_mutex_unlock(&g.lock);
  LOGI("stream changed %{public}dx%{public}d", w, h);
}

static void on_need_input(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer, void *userData) {
  (void)userData;
  pthread_mutex_lock(&g.lock);
  if (!g.started || g.codec != codec || buffer == NULL) {
    pthread_mutex_unlock(&g.lock);
    return;
  }
  if (g.count == 0) {
    retain_input_locked(index, buffer);
  } else {
    Frame frame = g.queue[g.head];
    g.queue[g.head].data = NULL;
    g.head = (g.head + 1) % QUEUE_CAP;
    g.count--;
    if (!feed_index_locked(index, buffer, &frame)) {
      discard_backlog_locked();
      g.need_key = 1;
    }
    free(frame.data);
  }
  pthread_mutex_unlock(&g.lock);
}

static void on_output(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer, void *userData) {
  (void)userData;
  OH_AVCodecBufferAttr attr;
  memset(&attr, 0, sizeof(attr));
  if (buffer == NULL || OH_AVBuffer_GetBufferAttr(buffer, &attr) != AV_ERR_OK ||
      (attr.flags & (AVCODEC_BUFFER_FLAGS_EOS | AVCODEC_BUFFER_FLAGS_CODEC_DATA)) != 0) {
    if ((attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0) {
      pthread_mutex_lock(&g.lock);
      g.eos = 1;
      pthread_mutex_unlock(&g.lock);
      LOGI("decoder reached EOS");
    }
    OH_VideoDecoder_FreeOutputBuffer(codec, index);
    return;
  }
  pthread_mutex_lock(&g.lock);
  const int64_t frameNo = g.frames_out;
  pthread_mutex_unlock(&g.lock);
  const OH_AVErrCode rrc = OH_VideoDecoder_RenderOutputBuffer(codec, index);
  // RenderOutputBuffer returns the buffer to the decoder; FreeOutputBuffer must
  // not be called for the same index afterwards or the frame is discarded.
  if (rrc != AV_ERR_OK) {
    const OH_AVErrCode frc = OH_VideoDecoder_FreeOutputBuffer(codec, index);
    if (frameNo < 5) {
      LOGE("render failed rc=%{public}d free=%{public}d size=%{public}d",
           (int)rrc, (int)frc, attr.size);
    }
    return;
  }
  if (frameNo < 5 || (frameNo % 120) == 0) {
    LOGI("output #%{public}lld render=ok size=%{public}d",
         (long long)frameNo, attr.size);
  }
  pthread_mutex_lock(&g.lock);
  g.frames_out++;
  pthread_mutex_unlock(&g.lock);
}

static void destroy_codec_locked(void) {
  if (g.codec != NULL) {
    g.started = 0;
    OH_AVCodec *codec = g.codec;
    g.codec = NULL;
    // Stop can wait for an in-flight output callback that takes this lock.
    pthread_mutex_unlock(&g.lock);
    OH_VideoDecoder_Stop(codec);
    OH_VideoDecoder_Destroy(codec);
    pthread_mutex_lock(&g.lock);
  }
  clear_queue_locked();
  g.input_head = 0;
  g.input_count = 0;
  g.need_key = 0;
  g.eos = 0;
  g.last_pts = 0;
  g.last_error = 0;
}

/* Accepts either an ArrayBuffer or a typed array view (Uint8Array). */
static int get_buffer_span(napi_env env, napi_value value, void **data,
                           size_t *total, size_t *offset) {
  bool is_ab = false;
  if (napi_is_arraybuffer(env, value, &is_ab) == napi_ok && is_ab) {
    if (napi_get_arraybuffer_info(env, value, data, total) == napi_ok) {
      *offset = 0;
      return 1;
    }
    return 0;
  }
  bool is_ta = false;
  if (napi_is_typedarray(env, value, &is_ta) == napi_ok && is_ta) {
    napi_typedarray_type type;
    size_t length = 0;
    void *base = NULL;
    size_t byte_offset = 0;
    if (napi_get_typedarray_info(env, value, &type, &length, &base, NULL,
                                 &byte_offset) == napi_ok) {
      (void)byte_offset;
      *data = base;
      *total = length;
      *offset = 0;
      return 1;
    }
  }
  return 0;
}

static napi_value js_probe(napi_env env, napi_callback_info info) {
  (void)info;
  pthread_once(&g_once, decoder_once);
  char buf[256];
  const char *mimes[2] = {MIME_H264, MIME_HEVC};
  const char *names[2] = {"avc", "hevc"};
  int off = 0;
  off += snprintf(buf + off, sizeof(buf) - (size_t)off, "cpu=%s", "ohos");
  for (int i = 0; i < 2; i++) {
    OH_AVCapability *cap = OH_AVCodec_GetCapabilityByCategory(mimes[i], false, HARDWARE);
    int hw = 1;
    if (cap == NULL) {
      cap = OH_AVCodec_GetCapabilityByCategory(mimes[i], false, SOFTWARE);
      hw = 0;
    }
    if (cap == NULL) {
      /* Some images only expose the default capability. */
      cap = OH_AVCodec_GetCapability(mimes[i], false);
      hw = cap != NULL && OH_AVCapability_IsHardware(cap) ? 1 : 0;
    }
    if (cap != NULL) {
      const char *name = OH_AVCapability_GetName(cap);
      off += snprintf(buf + off, sizeof(buf) - (size_t)off,
                      ";%s=%s%s", names[i], hw ? "hw:" : "sw:",
                      name == NULL ? "?" : name);
    } else {
      off += snprintf(buf + off, sizeof(buf) - (size_t)off, ";%s=none", names[i]);
    }
  }
  napi_value out;
  napi_create_string_utf8(env, buf, NAPI_AUTO_LENGTH, &out);
  LOGI("probe %{public}s", buf);
  return out;
}

static napi_value js_create(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value argv[4];
  napi_get_cb_info(env, info, &argc, argv, NULL, NULL);
  pthread_once(&g_once, decoder_once);

  char surface_id[64];
  size_t len = 0;
  if (argc < 1 || napi_get_value_string_utf8(env, argv[0], surface_id, sizeof(surface_id), &len) != napi_ok) {
    return NULL;
  }
  int32_t mime = 1;
  int32_t width = 1280;
  int32_t height = 720;
  if (argc > 1) napi_get_value_int32(env, argv[1], &mime);
  if (argc > 2) napi_get_value_int32(env, argv[2], &width);
  if (argc > 3) napi_get_value_int32(env, argv[3], &height);
  if (width < 16) width = 16;
  if (height < 16) height = 16;

  uint64_t sid = 0;
  if (len > 0) {
    sid = strtoull(surface_id, NULL, 10);
  }

  pthread_mutex_lock(&g.lock);
  destroy_codec_locked();
  if (g.window != NULL) {
    OH_NativeWindow_DestroyNativeWindow(g.window);
    g.window = NULL;
  }
  int ok = 0;
  OHNativeWindow *window = NULL;
  if (sid != 0) {
    const int32_t wrc = OH_NativeWindow_CreateNativeWindowFromSurfaceId(sid, &window);
    if (wrc != 0 || window == NULL) {
      LOGE("CreateNativeWindowFromSurfaceId failed rc=%{public}d id=%{public}s", wrc, surface_id);
      window = NULL;
    } else {
      LOGI("native window ok id=%{public}s ptr=%{public}p", surface_id, (void *)window);
    }
  }
  if (window == NULL) {
    LOGE("no native window for surface %{public}s", surface_id);
    pthread_mutex_unlock(&g.lock);
    return NULL;
  }
  g.window = window;
  OH_NativeWindow_NativeWindowHandleOpt(window, SET_BUFFER_GEOMETRY, width, height);

  const char *mimeName = (mime == 2) ? MIME_HEVC : MIME_H264;
  OH_AVCodec *codec = OH_VideoDecoder_CreateByMime(mimeName);
  if (codec == NULL) {
    /* Emulator images may only expose a software HEVC decoder by name. */
    OH_AVCapability *cap = OH_AVCodec_GetCapabilityByCategory(mimeName, false, HARDWARE);
    if (cap == NULL) {
      cap = OH_AVCodec_GetCapabilityByCategory(mimeName, false, SOFTWARE);
    }
    const char *codecName = cap == NULL ? NULL : OH_AVCapability_GetName(cap);
    if (codecName != NULL) {
      LOGW("CreateByMime failed, retry by name %{public}s", codecName);
      codec = OH_VideoDecoder_CreateByName(codecName);
    }
  }
  if (codec == NULL) {
    LOGE("CreateByMime(%{public}s) failed", mimeName);
    OH_NativeWindow_DestroyNativeWindow(g.window);
    g.window = NULL;
    pthread_mutex_unlock(&g.lock);
    return NULL;
  }
  g.codec = codec;
  g.mime = mime;
  g.width = width;
  g.height = height;
  g.stream_width = width;
  g.stream_height = height;

  OH_AVCodecCallback cb;
  memset(&cb, 0, sizeof(cb));
  cb.onError = on_error;
  cb.onStreamChanged = on_stream_changed;
  cb.onNeedInputBuffer = on_need_input;
  cb.onNewOutputBuffer = on_output;
  OH_VideoDecoder_RegisterCallback(codec, cb, NULL);

  OH_AVFormat *format = OH_AVFormat_Create();
  if (format != NULL) {
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_WIDTH, width);
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_HEIGHT, height);
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_NV12);
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENABLE_LOW_LATENCY, 1);
    OH_AVFormat_SetStringValue(format, OH_MD_KEY_CODEC_MIME, mimeName);
    const OH_AVErrCode crc = OH_VideoDecoder_Configure(codec, format);
    OH_AVFormat_Destroy(format);
    if (crc != AV_ERR_OK) {
      LOGE("Configure failed rc=%{public}d", (int)crc);
      destroy_codec_locked();
      OH_NativeWindow_DestroyNativeWindow(g.window);
      g.window = NULL;
      pthread_mutex_unlock(&g.lock);
      return NULL;
    }
  }
  /* Surface mode: Configure must happen first, SetSurface before Prepare. */
  const OH_AVErrCode ssrc = OH_VideoDecoder_SetSurface(codec, window);
  if (ssrc != AV_ERR_OK) {
    LOGE("SetSurface failed rc=%{public}d", (int)ssrc);
    destroy_codec_locked();
    OH_NativeWindow_DestroyNativeWindow(g.window);
    g.window = NULL;
    pthread_mutex_unlock(&g.lock);
    return NULL;
  }
  const OH_AVErrCode prc = OH_VideoDecoder_Prepare(codec);
  if (prc == AV_ERR_OK) {
    g.started = 1;
    const OH_AVErrCode src = OH_VideoDecoder_Start(codec);
    if (src == AV_ERR_OK) {
      ok = 1;
      LOGI("decoder started mime=%{public}d %{public}dx%{public}d surface=%{public}s",
           mime, width, height, surface_id);
    } else {
      LOGE("Start failed rc=%{public}d", (int)src);
    }
  } else {
    LOGE("Prepare failed rc=%{public}d", (int)prc);
  }
  if (!ok) {
    destroy_codec_locked();
    OH_NativeWindow_DestroyNativeWindow(g.window);
    g.window = NULL;
  }
  pthread_mutex_unlock(&g.lock);

  napi_value result;
  napi_get_boolean(env, ok != 0, &result);
  return result;
}

static napi_value js_push_frame(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value argv[4];
  napi_get_cb_info(env, info, &argc, argv, NULL, NULL);
  pthread_once(&g_once, decoder_once);
  if (argc < 3) {
    return NULL;
  }
  void *data = NULL;
  size_t total = 0;
  size_t span_offset = 0;
  if (!get_buffer_span(env, argv[0], &data, &total, &span_offset) || data == NULL) {
    return NULL;
  }
  int64_t offset = 0;
  int64_t length = 0;
  bool is_key = false;
  napi_get_value_int64(env, argv[1], &offset);
  napi_get_value_int64(env, argv[2], &length);
  if (argc > 3) napi_get_value_bool(env, argv[3], &is_key);
  if (length <= 0 && offset >= 0 && (uint64_t)offset <= total) {
    length = (int64_t)total - offset;
  }
  if (offset < 0 || length <= 0 || length > INT32_MAX ||
      (uint64_t)offset > total || (size_t)length > total - (size_t)offset) {
    LOGE("bad frame span off=%{public}lld len=%{public}lld total=%{public}zu",
         (long long)offset, (long long)length, total);
    return NULL;
  }

  pthread_mutex_lock(&g.lock);
  if (g.started) {
    const uint32_t flags = is_key ? (uint32_t)AVCODEC_BUFFER_FLAGS_SYNC_FRAME
                                  : (uint32_t)AVCODEC_BUFFER_FLAGS_NONE;
    if (is_key) {
      discard_backlog_locked();
      g.need_key = 0;
    }
    if (g.need_key) {
      g.dropped++;
    } else {
      uint8_t *bytes = (uint8_t *)data + span_offset + offset;
      int accepted;
      if (g.input_count > 0 && g.count == 0) {
        DecoderInput input = g.pending[g.input_head];
        g.input_head = (g.input_head + 1) % INPUT_CAP;
        g.input_count--;
        Frame frame = {bytes, (int32_t)length, now_us(), flags};
        accepted = feed_index_locked(input.index, input.buffer, &frame);
      } else {
        accepted = queue_push_locked(bytes, (int32_t)length, flags);
      }
      if (!accepted) {
        discard_backlog_locked();
        g.need_key = 1;
      }
    }
  }
  const int64_t queued = g.need_key ? -1 : g.count;
  pthread_mutex_unlock(&g.lock);

  napi_value result;
  napi_create_int32(env, (int32_t)queued, &result);
  return result;
}

static napi_value js_release(napi_env env, napi_callback_info info) {
  (void)env;
  (void)info;
  pthread_once(&g_once, decoder_once);
  pthread_mutex_lock(&g.lock);
  destroy_codec_locked();
  if (g.window != NULL) {
    OH_NativeWindow_DestroyNativeWindow(g.window);
    g.window = NULL;
  }
  pthread_mutex_unlock(&g.lock);
  LOGI("decoder released");
  return NULL;
}

static napi_value js_stats(napi_env env, napi_callback_info info) {
  (void)info;
  pthread_once(&g_once, decoder_once);
  char buf[256];
  pthread_mutex_lock(&g.lock);
  snprintf(buf, sizeof(buf),
           "in=%lld,out=%lld,drop=%lld,q=%d,mime=%d,stream=%dx%d,err=%d,eos=%d",
           (long long)g.frames_in, (long long)g.frames_out, (long long)g.dropped,
           g.count, g.mime, g.stream_width, g.stream_height, g.last_error, g.eos);
  pthread_mutex_unlock(&g.lock);
  napi_value out;
  napi_create_string_utf8(env, buf, NAPI_AUTO_LENGTH, &out);
  return out;
}

static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor desc[] = {
      {"probe", NULL, js_probe, NULL, NULL, NULL, napi_default, NULL},
      {"create", NULL, js_create, NULL, NULL, NULL, napi_default, NULL},
      {"pushFrame", NULL, js_push_frame, NULL, NULL, NULL, napi_default, NULL},
      {"release", NULL, js_release, NULL, NULL, NULL, napi_default, NULL},
      {"stats", NULL, js_stats, NULL, NULL, NULL, napi_default, NULL},
  };
  napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
  return exports;
}

static napi_module g_module = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = NULL,
    .nm_register_func = Init,
    .nm_modname = "osmiumdec",
    .nm_priv = NULL,
    .reserved = {0},
};

__attribute__((constructor)) static void register_osmiumdec(void) {
  napi_module_register(&g_module);
}
