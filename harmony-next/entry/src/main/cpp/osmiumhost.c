/*
 * Osmium host-side screen streaming for HarmonyOS.
 *
 * Pipeline (zero copy on the capture side):
 *   OH_AVScreenCapture (surface RGBA)  ->  OH_VideoEncoder input surface (H.264)
 *   ->  onNewOutputBuffer  ->  AVCC -> Annex-B  ->  ArkTS (thread safe function).
 *
 * The encoder surface is handed directly to the screen capture so frames never
 * travel through the CPU. Only the encoded access units are copied once into an
 * ArrayBuffer for the ArkTS protocol layer.
 */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <pthread.h>
#include <time.h>
#include <unistd.h>

#include <napi/native_api.h>
#include <hilog/log.h>
#include <native_window/external_window.h>
#include <multimedia/player_framework/native_avscreen_capture.h>
#include <multimedia/player_framework/native_avscreen_capture_base.h>
#include <multimedia/player_framework/native_avcodec_videoencoder.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avbuffer_info.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <native_buffer/native_buffer.h>

/* Bundled H.264 encoder used when the platform exposes no app accessible
   hardware/software encoder (the emulator image has none). Public domain,
   single header: https://github.com/lieff/minih264 */
#define MINIH264_IMPLEMENTATION
#include "third_party/minih264e.h"

#undef LOG_DOMAIN
#define LOG_DOMAIN 0x0D02
#undef LOG_TAG
#define LOG_TAG "OsmiumHost"
#define LOGI(...) OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)
#define LOGW(...) OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)
#define LOGE(...) OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)

#define MIME_H264 "video/avc"
#define TSFN_QUEUE 8

typedef struct {
  uint8_t *data;
  int32_t size;
  int32_t width;
  int32_t height;
  int64_t pts;
  int is_key;
} FrameMsg;

typedef struct {
  OH_AVCodec *codec;
  OH_AVScreenCapture *capture;
  OHNativeWindow *window;
  napi_threadsafe_function tsfn;
  napi_env env;
  pthread_mutex_t lock;
  int started;
  int width;
  int height;
  int fps;
  int bitrate_kbps;
  uint8_t *cfg; /* SPS/PPS in Annex-B, refreshed from codec data buffers */
  int32_t cfg_len;
  int64_t frames_out;
  int64_t bytes_out;
  int64_t key_frames;
  int64_t dropped;
  int last_error;
  int capture_state;
  int need_key;
  int mode; /* 0 = surface + system encoder, 1 = system encoded stream, 2 = raw + bundled software encoder */
  void *sw_persist;
  void *sw_scratch;
  uint8_t *sw_i420;
  int sw_w;
  int sw_h;
  volatile int sw_stop;
  volatile int64_t sw_frames;
  int sw_tried;
  int sw_enc_ok;
  int64_t sw_last_us;
  pthread_t sw_thread;
  int sw_thread_started;
  pthread_mutex_t sw_lock;
} HostEncoder;

static HostEncoder h;
static pthread_once_t h_once = PTHREAD_ONCE_INIT;

static void sw_encode_addr(uint8_t *addr, const OH_NativeBuffer_Config *cfg, int64_t timestamp);

static void host_once(void) {
  memset(&h, 0, sizeof(h));
  pthread_mutexattr_t attr;
  pthread_mutexattr_init(&attr);
  pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&h.lock, &attr);
  pthread_mutexattr_destroy(&attr);
  pthread_mutex_init(&h.sw_lock, NULL);
  h.last_error = 0;
}

static int64_t now_us(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000LL + ts.tv_nsec / 1000LL;
}

static const char *cap_name(OH_AVCapability *cap) {
  if (cap == NULL) {
    return "-";
  }
  const char *name = OH_AVCapability_GetName(cap);
  return name == NULL ? "?" : name;
}

static void log_encoder_caps(void) {
  const char *mimes[3] = {"video/avc", "video/hevc", "video/av01"};
  for (int i = 0; i < 3; i++) {
    OH_AVCapability *any = OH_AVCodec_GetCapability(mimes[i], true);
    OH_AVCapability *hw = OH_AVCodec_GetCapabilityByCategory(mimes[i], true, HARDWARE);
    OH_AVCapability *sw = OH_AVCodec_GetCapabilityByCategory(mimes[i], true, SOFTWARE);
    LOGI("enc caps mime=%{public}s any=%{public}s hw=%{public}s sw=%{public}s",
         mimes[i], cap_name(any), cap_name(hw), cap_name(sw));
  }
}

static int has_start_code(const uint8_t *p, int32_t size) {
  if (size >= 4 && p[0] == 0 && p[1] == 0 && p[2] == 0 && p[3] == 1) {
    return 4;
  }
  if (size >= 3 && p[0] == 0 && p[1] == 0 && p[2] == 1) {
    return 3;
  }
  return 0;
}

static int first_nal_type(const uint8_t *p, int32_t size) {
  int sc = has_start_code(p, size);
  if (sc == 0) {
    return -1;
  }
  if (sc >= size) {
    return -1;
  }
  return p[sc] & 0x1f;
}

/**
 * Converts the encoder output to Annex-B. HarmonyOS video encoders normally
 * emit 4-byte big-endian length prefixed NAL units (AVCC); some software
 * encoders already emit Annex-B, which is passed through untouched.
 * Returns bytes written, or -1 when the destination is too small.
 */
static int32_t annexb_convert(const uint8_t *in, int32_t size, uint8_t *out, int32_t cap) {
  if (size <= 0) {
    return 0;
  }
  if (has_start_code(in, size) > 0) {
    if (size > cap) {
      return -1;
    }
    memcpy(out, in, (size_t)size);
    return size;
  }
  int32_t off = 0;
  int32_t pos = 0;
  while (pos + 4 <= size) {
    const uint32_t len = ((uint32_t)in[pos] << 24) | ((uint32_t)in[pos + 1] << 16) |
                         ((uint32_t)in[pos + 2] << 8) | (uint32_t)in[pos + 3];
    pos += 4;
    if (len == 0 || (int64_t)pos + (int64_t)len > (int64_t)size) {
      /* Not AVCC after all: treat the remainder as raw Annex-B data. */
      if (off + (size - (pos - 4)) > cap) {
        return -1;
      }
      memcpy(out + off, in + pos - 4, (size_t)(size - (pos - 4)));
      return off + (size - (pos - 4));
    }
    if (off + 4 + (int32_t)len > cap) {
      return -1;
    }
    out[off] = 0;
    out[off + 1] = 0;
    out[off + 2] = 0;
    out[off + 3] = 1;
    memcpy(out + off + 4, in + pos, len);
    off += 4 + (int32_t)len;
    pos += (int32_t)len;
  }
  return off;
}

static void free_frame_msg(void *raw) {
  FrameMsg *msg = (FrameMsg *)raw;
  if (msg == NULL) {
    return;
  }
  free(msg->data);
  free(msg);
}

static void tsfn_release_cb(napi_env env, void *finalize_data, void *finalize_hint) {
  (void)env;
  (void)finalize_data;
  (void)finalize_hint;
}

static void call_js(napi_env env, napi_value js_cb, void *context, void *raw) {
  (void)context;
  FrameMsg *msg = (FrameMsg *)raw;
  if (env == NULL || js_cb == NULL || msg == NULL) {
    free_frame_msg(msg);
    return;
  }
  napi_value argv[5];
  void *copy = NULL;
  napi_value buffer = NULL;
  napi_status st = napi_create_arraybuffer(env, (size_t)msg->size, &copy, &buffer);
  if (st == napi_ok && copy != NULL) {
    memcpy(copy, msg->data, (size_t)msg->size);
    argv[0] = buffer;
  } else {
    napi_get_null(env, &argv[0]);
  }
  napi_get_boolean(env, msg->is_key != 0, &argv[1]);
  napi_create_int32(env, msg->width, &argv[2]);
  napi_create_int32(env, msg->height, &argv[3]);
  napi_create_int64(env, msg->pts, &argv[4]);
  napi_value undefined;
  napi_get_undefined(env, &undefined);
  napi_call_function(env, undefined, js_cb, 5, argv, NULL);
  free_frame_msg(msg);
}

static void on_encoder_error(OH_AVCodec *codec, int32_t errorCode, void *userData) {
  (void)codec;
  (void)userData;
  pthread_mutex_lock(&h.lock);
  h.last_error = errorCode;
  pthread_mutex_unlock(&h.lock);
  LOGE("encoder error %{public}d", errorCode);
}

static void on_stream_changed(OH_AVCodec *codec, OH_AVFormat *format, void *userData) {
  (void)codec;
  (void)userData;
  int32_t w = 0;
  int32_t hh = 0;
  if (format != NULL) {
    OH_AVFormat_GetIntValue(format, OH_MD_KEY_WIDTH, &w);
    OH_AVFormat_GetIntValue(format, OH_MD_KEY_HEIGHT, &hh);
  }
  LOGI("encoder stream changed %{public}dx%{public}d", w, hh);
}

static void on_need_input(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer, void *userData) {
  (void)codec;
  (void)index;
  (void)buffer;
  (void)userData;
  /* Surface mode: the codec pulls frames from its own input surface, so the
     lent input buffer is simply left alone. */
}

static void on_output(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer, void *userData) {
  (void)userData;
  OH_AVCodecBufferAttr attr;
  memset(&attr, 0, sizeof(attr));
  uint8_t *addr = NULL;
  int32_t size = 0;
  int flags = 0;
  if (buffer != NULL) {
    addr = OH_AVBuffer_GetAddr(buffer);
    if (OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK) {
      size = attr.size;
      flags = (int)attr.flags;
    }
  }

  pthread_mutex_lock(&h.lock);
  int want_key = 0;
  if (size > 0 && addr != NULL && h.started) {
    if ((flags & (int)AVCODEC_BUFFER_FLAGS_CODEC_DATA) != 0) {
      /* SPS/PPS (AVCC or Annex-B); keep it to prefix the next key frame. */
      uint8_t *tmp = (uint8_t *)malloc((size_t)size + 16);
      if (tmp != NULL) {
        const int32_t n = annexb_convert(addr, size, tmp, size + 16);
        if (n > 0) {
          free(h.cfg);
          h.cfg = tmp;
          h.cfg_len = n;
          LOGI("codec config cached (%{public}d bytes)", n);
        } else {
          free(tmp);
        }
      }
    } else if ((flags & (int)AVCODEC_BUFFER_FLAGS_EOS) == 0) {
      const int is_key = (flags & (int)AVCODEC_BUFFER_FLAGS_SYNC_FRAME) != 0;
      const int prepend = is_key && h.cfg != NULL && h.cfg_len > 0 &&
                          first_nal_type(addr, size) != 7;
      const int32_t total = size + (prepend ? h.cfg_len : 0);
      uint8_t *out = (uint8_t *)malloc((size_t)total + 16);
      if (out != NULL) {
        int32_t off = 0;
        if (prepend) {
          memcpy(out, h.cfg, (size_t)h.cfg_len);
          off = h.cfg_len;
        }
        const int32_t n = annexb_convert(addr, size, out + off, total - off + 16);
        if (n > 0) {
          FrameMsg *msg = (FrameMsg *)malloc(sizeof(FrameMsg));
          if (msg != NULL) {
            msg->data = out;
            msg->size = off + n;
            msg->width = h.width;
            msg->height = h.height;
            msg->pts = (int64_t)(attr.pts > 0 ? attr.pts : now_us());
            msg->is_key = is_key;
            napi_threadsafe_function tsfn = h.tsfn;
            h.frames_out++;
            h.bytes_out += msg->size;
            if (is_key) {
              h.key_frames++;
            }
            if (tsfn != NULL) {
              if (napi_call_threadsafe_function(tsfn, msg, napi_tsfn_nonblocking) != napi_ok) {
                h.dropped++;
                want_key = 1;
                free_frame_msg(msg);
              }
            } else {
              free_frame_msg(msg);
            }
          } else {
            free(out);
          }
        } else {
          free(out);
          h.dropped++;
        }
      } else {
        h.dropped++;
      }
    }
  }
  if (want_key && h.codec != NULL && h.started) {
    OH_AVFormat *f = OH_AVFormat_Create();
    if (f != NULL) {
      OH_AVFormat_SetIntValue(f, OH_MD_KEY_REQUEST_I_FRAME, 1);
      OH_VideoEncoder_SetParameter(h.codec, f);
      OH_AVFormat_Destroy(f);
    }
  }
  pthread_mutex_unlock(&h.lock);

  OH_VideoEncoder_FreeOutputBuffer(codec, index);
}

static void push_encoded_payload(const uint8_t *addr, int32_t size, int flags, int64_t pts) {
  if (size <= 0 || addr == NULL) {
    return;
  }
  pthread_mutex_lock(&h.lock);
  int want_key = 0;
  if (h.started) {
    if ((flags & (int)AVCODEC_BUFFER_FLAGS_CODEC_DATA) != 0) {
      uint8_t *tmp = (uint8_t *)malloc((size_t)size + 16);
      if (tmp != NULL) {
        const int32_t n = annexb_convert(addr, size, tmp, size + 16);
        if (n > 0) {
          free(h.cfg);
          h.cfg = tmp;
          h.cfg_len = n;
          LOGI("codec config cached (%{public}d bytes)", n);
        } else {
          free(tmp);
        }
      }
    } else if ((flags & (int)AVCODEC_BUFFER_FLAGS_EOS) == 0) {
      int is_key = (flags & (int)AVCODEC_BUFFER_FLAGS_SYNC_FRAME) != 0;
      const int nt = first_nal_type(addr, size);
      if (nt == 7 || nt == 5) {
        is_key = 1;
      }
      const int prepend = is_key && h.cfg != NULL && h.cfg_len > 0 && nt != 7;
      const int32_t total = size + (prepend ? h.cfg_len : 0);
      uint8_t *out = (uint8_t *)malloc((size_t)total + 16);
      if (out != NULL) {
        int32_t off = 0;
        if (prepend) {
          memcpy(out, h.cfg, (size_t)h.cfg_len);
          off = h.cfg_len;
        }
        const int32_t n = annexb_convert(addr, size, out + off, total - off + 16);
        if (n > 0) {
          FrameMsg *msg = (FrameMsg *)malloc(sizeof(FrameMsg));
          if (msg != NULL) {
            msg->data = out;
            msg->size = off + n;
            msg->width = h.width;
            msg->height = h.height;
            msg->pts = pts > 0 ? pts : now_us();
            msg->is_key = is_key;
            napi_threadsafe_function tsfn = h.tsfn;
            h.frames_out++;
            h.bytes_out += msg->size;
            if (is_key) {
              h.key_frames++;
            }
            if (tsfn != NULL) {
              if (napi_call_threadsafe_function(tsfn, msg, napi_tsfn_nonblocking) != napi_ok) {
                h.dropped++;
                free_frame_msg(msg);
              }
            } else {
              free_frame_msg(msg);
            }
          } else {
            free(out);
          }
        } else {
          free(out);
          h.dropped++;
        }
      } else {
        h.dropped++;
      }
    }
  }
  pthread_mutex_unlock(&h.lock);
}

static void log_create_attempts(void) {
  const char *mimes[3] = {"video/avc", "video/hevc", "video/av01"};
  for (int i = 0; i < 3; i++) {
    OH_AVCodec *c = OH_VideoEncoder_CreateByMime(mimes[i]);
    LOGI("create by mime %{public}s -> %{public}s", mimes[i], c != NULL ? "ok" : "null");
    if (c != NULL) {
      OH_VideoEncoder_Destroy(c);
    }
  }
  const char *names[7] = {
      "OH.Media.Codec.Encoder.Video.AVC",
      "OH.Media.Codec.Encoder.Video.AVC.SOFTWARE",
      "OH.Media.Codec.Encoder.Video.HEVC",
      "c2.android.avc.encoder",
      "c2.android.hevc.encoder",
      "OMX.hisi.video.encoder.avc",
      "OMX.rk.video_encoder.avc"};
  for (int i = 0; i < 7; i++) {
    OH_AVCodec *c = OH_VideoEncoder_CreateByName(names[i]);
    LOGI("create by name %{public}s -> %{public}s", names[i], c != NULL ? "ok" : "null");
    if (c != NULL) {
      OH_VideoEncoder_Destroy(c);
    }
  }
}

static void on_capture_buffer(OH_AVScreenCapture *capture, OH_AVBuffer *buffer,
                              OH_AVScreenCaptureBufferType bufferType, int64_t timestamp,
                              void *userData) {
  (void)capture;
  (void)userData;
  if (bufferType != OH_SCREEN_CAPTURE_BUFFERTYPE_VIDEO || buffer == NULL) {
    return;
  }
  if (h.mode == 2) {
    OH_NativeBuffer *native = OH_AVBuffer_GetNativeBuffer(buffer);
    OH_NativeBuffer_Config cfg;
    memset(&cfg, 0, sizeof(cfg));
    if (native != NULL) {
      OH_NativeBuffer_GetConfig(native, &cfg);
    }
    uint8_t *addr = OH_AVBuffer_GetAddr(buffer);
    int mapped = 0;
    if (addr == NULL && native != NULL) {
      void *vir = NULL;
      if (OH_NativeBuffer_Map(native, &vir) == 0 && vir != NULL) {
        addr = (uint8_t *)vir;
        mapped = 1;
      }
    }
    if (!h.sw_tried) {
      LOGI("capture callback w=%{public}d h=%{public}d stride=%{public}d fmt=%{public}d addr=%{public}s",
           cfg.width, cfg.height, cfg.stride, (int)cfg.format, addr != NULL ? "ok" : "null");
    }
    if (addr != NULL) {
      sw_encode_addr(addr, &cfg, timestamp);
    }
    if (mapped) {
      OH_NativeBuffer_Unmap(native);
    }
    if (native != NULL) {
      OH_NativeBuffer_Unreference(native);
    }
    return;
  }
  OH_AVCodecBufferAttr attr;
  memset(&attr, 0, sizeof(attr));
  uint8_t *addr = OH_AVBuffer_GetAddr(buffer);
  int32_t size = 0;
  int flags = 0;
  if (OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK) {
    size = attr.size;
    flags = (int)attr.flags;
  }
  push_encoded_payload(addr, size, flags, timestamp);
}

static void on_capture_state(OH_AVScreenCapture *capture, OH_AVScreenCaptureStateCode stateCode,
                             void *userData);
static void on_capture_error(OH_AVScreenCapture *capture, int32_t errorCode, void *userData);

static int start_encoded_capture(int32_t width, int32_t height, int32_t fps, int32_t bitrateKbps) {
  OH_AVScreenCapture *capture = OH_AVScreenCapture_Create();
  if (capture == NULL) {
    LOGW("encoded capture create failed, falling back");
    return 0;
  }
  OH_AVScreenCaptureConfig config;
  memset(&config, 0, sizeof(config));
  config.captureMode = OH_CAPTURE_HOME_SCREEN;
  config.dataType = OH_ENCODED_STREAM;
  config.videoInfo.videoCapInfo.displayId = 0;
  config.videoInfo.videoCapInfo.missionIDs = NULL;
  config.videoInfo.videoCapInfo.missionIDsLen = 0;
  config.videoInfo.videoCapInfo.videoFrameWidth = width;
  config.videoInfo.videoCapInfo.videoFrameHeight = height;
  config.videoInfo.videoCapInfo.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;
  config.videoInfo.videoEncInfo.videoCodec = OH_H264;
  config.videoInfo.videoEncInfo.videoBitrate = bitrateKbps;
  config.videoInfo.videoEncInfo.videoFrameRate = fps;

  OH_AVSCREEN_CAPTURE_ErrCode irc = OH_AVScreenCapture_Init(capture, config);
  if (irc != AV_SCREEN_CAPTURE_ERR_OK) {
    LOGW("encoded capture Init failed rc=%{public}d", (int)irc);
    OH_AVScreenCapture_Release(capture);
    return 0;
  }
  OH_AVScreenCapture_SetStateCallback(capture, on_capture_state, NULL);
  OH_AVScreenCapture_SetErrorCallback(capture, on_capture_error, NULL);
  OH_AVScreenCapture_SetDataCallback(capture, on_capture_buffer, NULL);
  OH_AVScreenCapture_SetCanvasRotation(capture, false);
  h.capture = capture;
  h.codec = NULL;
  h.window = NULL;
  h.mode = 1;
  h.started = 1;
  const OH_AVSCREEN_CAPTURE_ErrCode startrc = OH_AVScreenCapture_StartScreenRecording(capture);
  if (startrc != AV_SCREEN_CAPTURE_ERR_OK) {
    LOGW("StartScreenRecording failed rc=%{public}d", (int)startrc);
    h.started = 0;
    h.capture = NULL;
    h.mode = 0;
    OH_AVScreenCapture_Release(capture);
    return 0;
  }
  LOGI("encoded capture started %{public}dx%{public}d@%{public}d %{public}dkbps",
       width, height, fps, bitrateKbps);
  return 1;
}

static void on_capture_state(OH_AVScreenCapture *capture, OH_AVScreenCaptureStateCode stateCode,
                             void *userData) {
  (void)capture;
  (void)userData;
  pthread_mutex_lock(&h.lock);
  h.capture_state = (int)stateCode;
  pthread_mutex_unlock(&h.lock);
  LOGI("capture state %{public}d", (int)stateCode);
}

static void on_capture_error(OH_AVScreenCapture *capture, int32_t errorCode, void *userData) {
  (void)capture;
  (void)userData;
  pthread_mutex_lock(&h.lock);
  h.last_error = 1000 + errorCode;
  pthread_mutex_unlock(&h.lock);
  LOGE("capture error %{public}d", errorCode);
}

/* ------------------------------------------------------------------------- *
 * Bundled software encoder path (mode 2).
 *
 * Some images expose no app accessible H.264 encoder, so encoded screen
 * capture is refused and `OH_VideoEncoder_CreateByMime` returns null. This
 * path receives raw RGBA frames from the `OH_AVScreenCapture` data callback,
 * converts them to I420 and encodes in-process with the bundled minih264
 * encoder. It is slower than hardware encoding but needs no platform encoder.
 * ------------------------------------------------------------------------- */

static void sw_deliver(const uint8_t *data, int32_t size, int is_key, int64_t pts) {
  if (size <= 0 || data == NULL) {
    return;
  }
  FrameMsg *msg = (FrameMsg *)malloc(sizeof(FrameMsg));
  uint8_t *copy = (uint8_t *)malloc((size_t)size);
  if (msg == NULL || copy == NULL) {
    free(msg);
    free(copy);
    h.dropped++;
    return;
  }
  memcpy(copy, data, (size_t)size);
  msg->data = copy;
  msg->size = size;
  msg->width = h.sw_w;
  msg->height = h.sw_h;
  msg->pts = pts > 0 ? pts : now_us();
  msg->is_key = is_key;
  napi_threadsafe_function tsfn = h.tsfn;
  h.frames_out++;
  h.bytes_out += size;
  if (is_key) {
    h.key_frames++;
  }
  if (tsfn != NULL) {
    if (napi_call_threadsafe_function(tsfn, msg, napi_tsfn_nonblocking) != napi_ok) {
      h.dropped++;
      __atomic_store_n(&h.need_key, 1, __ATOMIC_RELAXED);
      free_frame_msg(msg);
    }
  } else {
    free_frame_msg(msg);
  }
}

/**
 * BT.601 limited range RGBA/BGRA to I420. `stride` is the source row stride in
 * bytes, which the capture service usually pads beyond `width * 4`.
 */
static void rgba_to_i420(const uint8_t *src, int32_t stride, int32_t w, int32_t hgt,
                         uint8_t *dst, int bgra) {
  uint8_t *plane_y = dst;
  uint8_t *plane_u = dst + (size_t)w * (size_t)hgt;
  uint8_t *plane_v = plane_u + (size_t)(w / 2) * (size_t)(hgt / 2);
  const int ri = bgra ? 2 : 0;
  const int bi = bgra ? 0 : 2;
  for (int32_t y = 0; y < hgt; y += 2) {
    const uint8_t *row0 = src + (size_t)y * (size_t)stride;
    const uint8_t *row1 = row0 + stride;
    uint8_t *line0 = plane_y + (size_t)y * (size_t)w;
    uint8_t *line1 = line0 + w;
    uint8_t *uline = plane_u + (size_t)(y / 2) * (size_t)(w / 2);
    uint8_t *vline = plane_v + (size_t)(y / 2) * (size_t)(w / 2);
    for (int32_t x = 0; x < w; x += 2) {
      const uint8_t *p00 = row0 + (size_t)x * 4;
      const uint8_t *p01 = p00 + 4;
      const uint8_t *p10 = row1 + (size_t)x * 4;
      const uint8_t *p11 = p10 + 4;
      const int r00 = p00[ri];
      const int g00 = p00[1];
      const int b00 = p00[bi];
      const int r01 = p01[ri];
      const int g01 = p01[1];
      const int b01 = p01[bi];
      const int r10 = p10[ri];
      const int g10 = p10[1];
      const int b10 = p10[bi];
      const int r11 = p11[ri];
      const int g11 = p11[1];
      const int b11 = p11[bi];
      line0[x] = (uint8_t)(((66 * r00 + 129 * g00 + 25 * b00 + 128) >> 8) + 16);
      line0[x + 1] = (uint8_t)(((66 * r01 + 129 * g01 + 25 * b01 + 128) >> 8) + 16);
      line1[x] = (uint8_t)(((66 * r10 + 129 * g10 + 25 * b10 + 128) >> 8) + 16);
      line1[x + 1] = (uint8_t)(((66 * r11 + 129 * g11 + 25 * b11 + 128) >> 8) + 16);
      const int r = (r00 + r01 + r10 + r11 + 2) >> 2;
      const int g = (g00 + g01 + g10 + g11 + 2) >> 2;
      const int b = (b00 + b01 + b10 + b11 + 2) >> 2;
      uline[x / 2] = (uint8_t)(((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128);
      vline[x / 2] = (uint8_t)(((112 * r - 94 * g - 18 * b + 128) >> 8) + 128);
    }
  }
}

static int sw_encoder_init(int32_t w, int32_t hgt, int32_t fps, int32_t bitrateKbps) {
  H264E_create_param_t par;
  memset(&par, 0, sizeof(par));
  par.width = w;
  par.height = hgt;
  par.gop = fps > 0 ? fps * 2 : 60;
  par.vbv_size_bytes = bitrateKbps * 1000 / 8 * 2;
  par.const_input_flag = 1;
  par.fine_rate_control_flag = 0;
  par.enableNEON = 1;
#if H264E_SVC_API
  par.num_layers = 1;
  par.inter_layer_pred_flag = 0;
#endif
  int sizeof_persist = 0;
  int sizeof_scratch = 0;
  int rc = H264E_sizeof(&par, &sizeof_persist, &sizeof_scratch);
  if (rc != H264E_STATUS_SUCCESS) {
    LOGE("minih264 sizeof failed rc=%{public}d", rc);
    return 0;
  }
  void *persist = NULL;
  void *scratch = NULL;
  void *i420 = NULL;
  if (posix_memalign(&persist, 64, (size_t)sizeof_persist) != 0) {
    return 0;
  }
  if (posix_memalign(&scratch, 64, (size_t)sizeof_scratch) != 0) {
    free(persist);
    return 0;
  }
  const size_t y_size = (size_t)w * (size_t)hgt;
  const size_t c_size = (size_t)(w / 2) * (size_t)(hgt / 2);
  if (posix_memalign(&i420, 64, y_size + 2 * c_size) != 0) {
    free(persist);
    free(scratch);
    return 0;
  }
  memset(i420, 0, y_size + 2 * c_size);
  rc = H264E_init((H264E_persist_t *)persist, &par);
  if (rc != H264E_STATUS_SUCCESS) {
    LOGE("minih264 init failed rc=%{public}d", rc);
    free(persist);
    free(scratch);
    free(i420);
    return 0;
  }
  h.sw_persist = persist;
  h.sw_scratch = scratch;
  h.sw_i420 = (uint8_t *)i420;
  h.sw_w = w;
  h.sw_h = hgt;
  LOGI("minih264 ready %{public}dx%{public}d gop=%{public}d vbv=%{public}d",
       w, hgt, par.gop, par.vbv_size_bytes);
  return 1;
}

static void sw_encode_addr(uint8_t *addr, const OH_NativeBuffer_Config *cfg, int64_t timestamp) {
  if (addr == NULL || cfg == NULL || h.sw_stop) {
    return;
  }
  const OH_NativeBuffer_Config config = *cfg;
  pthread_mutex_lock(&h.sw_lock);
  if (h.sw_stop) {
    pthread_mutex_unlock(&h.sw_lock);
    return;
  }
  const int32_t fps = h.fps > 0 ? h.fps : 30;
  const int32_t bitrate = h.bitrate_kbps > 0 ? h.bitrate_kbps : 4000;
  if (!h.sw_tried) {
    h.sw_tried = 1;
    int ew = (config.width > 0 ? config.width : h.width) & ~15;
    int eh = (config.height > 0 ? config.height : h.height) & ~15;
    if (ew < 160) {
      ew = 160;
    }
    if (eh < 160) {
      eh = 160;
    }
    LOGI("raw capture frame %{public}dx%{public}d stride=%{public}d fmt=%{public}d",
         config.width, config.height, config.stride, (int)config.format);
    h.sw_enc_ok = sw_encoder_init(ew, eh, fps, bitrate);
    if (!h.sw_enc_ok) {
      LOGW("software encoder init failed");
    }
  }
  const int64_t now = now_us();
  if (h.sw_enc_ok && now - h.sw_last_us >= 1000000LL / fps) {
    h.sw_last_us = now;
    const int32_t src_stride = config.stride > 0 ? config.stride : h.sw_w * 4;
    const int bgra = config.format == NATIVEBUFFER_PIXEL_FMT_BGRA_8888 ||
                     config.format == NATIVEBUFFER_PIXEL_FMT_BGRX_8888;
    rgba_to_i420((const uint8_t *)addr, src_stride, h.sw_w, h.sw_h, h.sw_i420, bgra);
    H264E_io_yuv_t yuv;
    const int32_t w = h.sw_w;
    const int32_t hh = h.sw_h;
    yuv.yuv[0] = h.sw_i420;
    yuv.stride[0] = w;
    yuv.yuv[1] = h.sw_i420 + (size_t)w * (size_t)hh;
    yuv.stride[1] = w / 2;
    yuv.yuv[2] = h.sw_i420 + (size_t)w * (size_t)hh + (size_t)(w / 2) * (size_t)(hh / 2);
    yuv.stride[2] = w / 2;
    H264E_run_param_t run;
    memset(&run, 0, sizeof(run));
    run.encode_speed = 2;
    run.desired_frame_bytes = (bitrate * 1000 / 8) / fps;
    run.qp_min = 10;
    run.qp_max = 51;
    run.frame_type = (h.sw_frames == 0 || __atomic_exchange_n(&h.need_key, 0, __ATOMIC_RELAXED))
                         ? H264E_FRAME_TYPE_KEY
                         : 0;
    unsigned char *out = NULL;
    int out_size = 0;
    const int rc = H264E_encode((H264E_persist_t *)h.sw_persist, (H264E_scratch_t *)h.sw_scratch,
                                &run, &yuv, &out, &out_size);
    if (rc == H264E_STATUS_SUCCESS && out != NULL && out_size > 0) {
      const int nt = first_nal_type(out, out_size);
      const int is_key = (nt == 7 || nt == 5) ? 1 : 0;
      if (h.sw_frames == 0) {
        LOGI("software encoder first frame %{public}d bytes nal=%{public}d", out_size, nt);
      }
      sw_deliver(out, out_size, is_key, timestamp);
      h.sw_frames++;
    } else if (rc != H264E_STATUS_SUCCESS) {
      LOGE("minih264 encode failed rc=%{public}d", rc);
    }
  }
  pthread_mutex_unlock(&h.sw_lock);
}

static int start_software_capture(int32_t width, int32_t height, int32_t fps, int32_t bitrateKbps) {
  const int32_t max_edge = 1024;
  int32_t sw = width;
  int32_t sh = height;
  const int32_t long_edge = width > height ? width : height;
  if (long_edge > max_edge) {
    sw = (int32_t)((int64_t)width * max_edge / long_edge);
    sh = (int32_t)((int64_t)height * max_edge / long_edge);
  }
  sw &= ~15;
  sh &= ~15;
  if (sw < 160) {
    sw = 160;
  }
  if (sh < 160) {
    sh = 160;
  }

  OH_AVScreenCapture *capture = OH_AVScreenCapture_Create();
  if (capture == NULL) {
    LOGW("software capture create failed");
    return 0;
  }
  OH_AVScreenCaptureConfig config;
  memset(&config, 0, sizeof(config));
  config.captureMode = OH_CAPTURE_HOME_SCREEN;
  config.dataType = OH_ORIGINAL_STREAM;
  config.videoInfo.videoCapInfo.displayId = 0;
  config.videoInfo.videoCapInfo.missionIDs = NULL;
  config.videoInfo.videoCapInfo.missionIDsLen = 0;
  config.videoInfo.videoCapInfo.videoFrameWidth = sw;
  config.videoInfo.videoCapInfo.videoFrameHeight = sh;
  config.videoInfo.videoCapInfo.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;
  config.videoInfo.videoEncInfo.videoCodec = OH_H264;
  config.videoInfo.videoEncInfo.videoBitrate = bitrateKbps;
  config.videoInfo.videoEncInfo.videoFrameRate = fps;

  const OH_AVSCREEN_CAPTURE_ErrCode irc = OH_AVScreenCapture_Init(capture, config);
  if (irc != AV_SCREEN_CAPTURE_ERR_OK) {
    LOGW("raw capture Init failed rc=%{public}d", (int)irc);
    OH_AVScreenCapture_Release(capture);
    return 0;
  }
  OH_AVScreenCapture_SetStateCallback(capture, on_capture_state, NULL);
  OH_AVScreenCapture_SetErrorCallback(capture, on_capture_error, NULL);
  const OH_AVSCREEN_CAPTURE_ErrCode dcrc = OH_AVScreenCapture_SetDataCallback(capture, on_capture_buffer, NULL);
  LOGI("SetDataCallback rc=%{public}d", (int)dcrc);
  OH_AVScreenCapture_SetCanvasRotation(capture, false);

  h.capture = capture;
  h.codec = NULL;
  h.window = NULL;
  h.mode = 2;
  h.started = 1;
  h.width = sw;
  h.height = sh;
  h.sw_w = sw;
  h.sw_h = sh;
  h.sw_stop = 0;
  h.sw_frames = 0;
  h.sw_tried = 0;
  h.sw_enc_ok = 0;
  h.sw_last_us = 0;

  const OH_AVSCREEN_CAPTURE_ErrCode startrc = OH_AVScreenCapture_StartScreenCapture(capture);
  if (startrc != AV_SCREEN_CAPTURE_ERR_OK) {
    LOGW("StartScreenCapture failed rc=%{public}d", (int)startrc);
    h.started = 0;
    h.capture = NULL;
    h.mode = 0;
    OH_AVScreenCapture_Release(capture);
    return 0;
  }
  LOGI("software capture started %{public}dx%{public}d@%{public}d %{public}dkbps",
       sw, sh, fps, bitrateKbps);
  return 1;
}

static void destroy_locked(void) {
  h.started = 0;
  h.sw_stop = 1;
  if (h.capture != NULL) {
    if (h.mode == 1) {
      OH_AVScreenCapture_StopScreenRecording(h.capture);
    } else {
      OH_AVScreenCapture_StopScreenCapture(h.capture);
    }
  }
  if (h.sw_thread_started) {
    pthread_join(h.sw_thread, NULL);
    h.sw_thread_started = 0;
  }
  if (h.capture != NULL) {
    OH_AVScreenCapture_Release(h.capture);
    h.capture = NULL;
  }
  if (h.codec != NULL) {
    OH_VideoEncoder_Stop(h.codec);
    OH_VideoEncoder_Destroy(h.codec);
    h.codec = NULL;
  }
  h.window = NULL;
  free(h.cfg);
  h.cfg = NULL;
  h.cfg_len = 0;
  pthread_mutex_lock(&h.sw_lock);
  free(h.sw_persist);
  h.sw_persist = NULL;
  free(h.sw_scratch);
  h.sw_scratch = NULL;
  free(h.sw_i420);
  h.sw_i420 = NULL;
  h.sw_w = 0;
  h.sw_h = 0;
  h.sw_tried = 0;
  h.sw_enc_ok = 0;
  h.sw_last_us = 0;
  pthread_mutex_unlock(&h.sw_lock);
}

static napi_value js_start(napi_env env, napi_callback_info info) {
  size_t argc = 5;
  napi_value argv[5];
  napi_get_cb_info(env, info, &argc, argv, NULL, NULL);
  pthread_once(&h_once, host_once);

  int32_t width = 720;
  int32_t height = 1280;
  int32_t fps = 30;
  int32_t bitrateKbps = 4000;
  if (argc > 0) napi_get_value_int32(env, argv[0], &width);
  if (argc > 1) napi_get_value_int32(env, argv[1], &height);
  if (argc > 2) napi_get_value_int32(env, argv[2], &fps);
  if (argc > 3) napi_get_value_int32(env, argv[3], &bitrateKbps);
  if (width < 160) width = 160;
  if (height < 160) height = 160;
  if (width > 2560) width = 2560;
  if (height > 2560) height = 2560;
  if (fps < 5) fps = 5;
  if (fps > 60) fps = 60;
  if (bitrateKbps < 500) bitrateKbps = 500;
  if (bitrateKbps > 40000) bitrateKbps = 40000;

  napi_value js_cb = NULL;
  napi_valuetype cb_type = napi_undefined;
  if (argc > 4) {
    napi_typeof(env, argv[4], &cb_type);
  }
  if (cb_type != napi_function) {
    LOGE("start requires a frame callback");
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  js_cb = argv[4];

  pthread_mutex_lock(&h.lock);
  destroy_locked();
  if (h.tsfn != NULL) {
    napi_release_threadsafe_function(h.tsfn, napi_tsfn_release);
    h.tsfn = NULL;
  }
  h.env = env;
  h.width = width;
  h.height = height;
  h.fps = fps;
  h.bitrate_kbps = bitrateKbps;
  h.frames_out = 0;
  h.bytes_out = 0;
  h.key_frames = 0;
  h.dropped = 0;
  h.last_error = 0;
  h.capture_state = 0;
  h.need_key = 0;

  napi_threadsafe_function tsfn = NULL;
  napi_value name;
  napi_create_string_utf8(env, "OsmiumHostFrame", NAPI_AUTO_LENGTH, &name);
  const napi_status ts = napi_create_threadsafe_function(env, js_cb, NULL, name, 0, TSFN_QUEUE,
                                                        NULL, tsfn_release_cb, NULL, call_js, &tsfn);
  if (ts != napi_ok || tsfn == NULL) {
    LOGE("create_threadsafe_function failed %{public}d", (int)ts);
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  h.tsfn = tsfn;

  int ok = 0;
  log_encoder_caps();
  log_create_attempts();
  if (start_encoded_capture(width, height, fps, bitrateKbps)) {
    pthread_mutex_unlock(&h.lock);
    napi_value encoded;
    napi_get_boolean(env, true, &encoded);
    return encoded;
  }
  h.mode = 0;
  OH_AVCodec *codec = OH_VideoEncoder_CreateByMime(MIME_H264);
  if (codec == NULL) {
    OH_AVCapability *cap = OH_AVCodec_GetCapabilityByCategory(MIME_H264, true, HARDWARE);
    if (cap == NULL) {
      cap = OH_AVCodec_GetCapabilityByCategory(MIME_H264, true, SOFTWARE);
    }
    const char *codecName = cap == NULL ? NULL : OH_AVCapability_GetName(cap);
    if (codecName != NULL) {
      LOGW("CreateByMime failed, retry encoder by name %{public}s", codecName);
      codec = OH_VideoEncoder_CreateByName(codecName);
    }
  }
  if (codec == NULL) {
    LOGW("no platform H.264 encoder, using bundled software encoder");
    if (start_software_capture(width, height, fps, bitrateKbps)) {
      pthread_mutex_unlock(&h.lock);
      napi_value sw;
      napi_get_boolean(env, true, &sw);
      return sw;
    }
    LOGE("software capture start failed");
    h.last_error = -1;
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  h.codec = codec;

  OH_AVCodecCallback cb;
  memset(&cb, 0, sizeof(cb));
  cb.onError = on_encoder_error;
  cb.onStreamChanged = on_stream_changed;
  cb.onNeedInputBuffer = on_need_input;
  cb.onNewOutputBuffer = on_output;
  OH_VideoEncoder_RegisterCallback(codec, cb, NULL);

  OH_AVFormat *format = OH_AVFormat_Create();
  if (format == NULL) {
    LOGE("OH_AVFormat_Create failed");
    destroy_locked();
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_WIDTH, width);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_HEIGHT, height);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_SURFACE_FORMAT);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_PROFILE, AVC_PROFILE_BASELINE);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_BITRATE, bitrateKbps * 1000);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_FRAME_RATE, fps);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_I_FRAME_INTERVAL, 2000);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENCODE_BITRATE_MODE, BITRATE_MODE_CBR);
  OH_AVFormat_SetIntValue(format, OH_MD_KEY_RANGE_FLAG, 0);
  OH_AVFormat_SetStringValue(format, OH_MD_KEY_CODEC_MIME, MIME_H264);
  const OH_AVErrCode crc = OH_VideoEncoder_Configure(codec, format);
  OH_AVFormat_Destroy(format);
  if (crc != AV_ERR_OK) {
    LOGE("encoder Configure failed rc=%{public}d", (int)crc);
    h.last_error = (int)crc;
    destroy_locked();
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }

  OHNativeWindow *win = NULL;
  const OH_AVErrCode grc = OH_VideoEncoder_GetSurface(codec, &win);
  if (grc != AV_ERR_OK || win == NULL) {
    LOGE("GetSurface failed rc=%{public}d", (int)grc);
    h.last_error = (int)grc;
    destroy_locked();
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  h.window = win;

  const OH_AVErrCode prc = OH_VideoEncoder_Prepare(codec);
  if (prc != AV_ERR_OK) {
    LOGE("encoder Prepare failed rc=%{public}d", (int)prc);
    h.last_error = (int)prc;
    destroy_locked();
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  const OH_AVErrCode src = OH_VideoEncoder_Start(codec);
  if (src != AV_ERR_OK) {
    LOGE("encoder Start failed rc=%{public}d", (int)src);
    h.last_error = (int)src;
    destroy_locked();
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }

  OH_AVScreenCapture *capture = OH_AVScreenCapture_Create();
  if (capture == NULL) {
    LOGE("OH_AVScreenCapture_Create failed");
    h.last_error = -2;
    destroy_locked();
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  h.capture = capture;

  OH_AVScreenCaptureConfig config;
  memset(&config, 0, sizeof(config));
  config.captureMode = OH_CAPTURE_HOME_SCREEN;
  config.dataType = OH_ORIGINAL_STREAM;
  config.videoInfo.videoCapInfo.displayId = 0;
  config.videoInfo.videoCapInfo.missionIDs = NULL;
  config.videoInfo.videoCapInfo.missionIDsLen = 0;
  config.videoInfo.videoCapInfo.videoFrameWidth = width;
  config.videoInfo.videoCapInfo.videoFrameHeight = height;
  config.videoInfo.videoCapInfo.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;
  config.videoInfo.videoEncInfo.videoCodec = OH_H264;
  config.videoInfo.videoEncInfo.videoBitrate = bitrateKbps;
  config.videoInfo.videoEncInfo.videoFrameRate = fps;

  OH_AVSCREEN_CAPTURE_ErrCode irc = OH_AVScreenCapture_Init(capture, config);
  if (irc != AV_SCREEN_CAPTURE_ERR_OK) {
    LOGE("capture Init failed rc=%{public}d", (int)irc);
    h.last_error = 2000 + (int)irc;
    destroy_locked();
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  OH_AVScreenCapture_SetStateCallback(capture, on_capture_state, NULL);
  OH_AVScreenCapture_SetErrorCallback(capture, on_capture_error, NULL);
  OH_AVScreenCapture_SetCanvasRotation(capture, false);

  const OH_AVSCREEN_CAPTURE_ErrCode startrc = OH_AVScreenCapture_StartScreenCaptureWithSurface(capture, win);
  if (startrc != AV_SCREEN_CAPTURE_ERR_OK) {
    LOGE("StartScreenCaptureWithSurface failed rc=%{public}d", (int)startrc);
    h.last_error = 2000 + (int)startrc;
    destroy_locked();
    pthread_mutex_unlock(&h.lock);
    napi_value fail;
    napi_get_boolean(env, false, &fail);
    return fail;
  }
  h.started = 1;
  ok = 1;
  pthread_mutex_unlock(&h.lock);

  LOGI("host encoder started %{public}dx%{public}d@%{public}d %{public}dkbps",
       width, height, fps, bitrateKbps);
  napi_value result;
  napi_get_boolean(env, ok != 0, &result);
  return result;
}

static napi_value js_stop(napi_env env, napi_callback_info info) {
  (void)env;
  (void)info;
  pthread_once(&h_once, host_once);
  pthread_mutex_lock(&h.lock);
  destroy_locked();
  napi_threadsafe_function tsfn = h.tsfn;
  h.tsfn = NULL;
  pthread_mutex_unlock(&h.lock);
  if (tsfn != NULL) {
    napi_release_threadsafe_function(tsfn, napi_tsfn_release);
  }
  LOGI("host encoder stopped");
  return NULL;
}

static napi_value js_request_key_frame(napi_env env, napi_callback_info info) {
  (void)info;
  pthread_once(&h_once, host_once);
  pthread_mutex_lock(&h.lock);
  OH_AVCodec *codec = h.codec;
  const int started = h.started;
  if (h.mode == 2) {
    __atomic_store_n(&h.need_key, 1, __ATOMIC_RELAXED);
  }
  if (codec != NULL && started) {
    OH_AVFormat *f = OH_AVFormat_Create();
    if (f != NULL) {
      OH_AVFormat_SetIntValue(f, OH_MD_KEY_REQUEST_I_FRAME, 1);
      OH_VideoEncoder_SetParameter(codec, f);
      OH_AVFormat_Destroy(f);
    }
  }
  pthread_mutex_unlock(&h.lock);
  napi_value ok;
  napi_get_boolean(env, true, &ok);
  return ok;
}

static napi_value js_stats(napi_env env, napi_callback_info info) {
  (void)info;
  pthread_once(&h_once, host_once);
  char buf[256];
  pthread_mutex_lock(&h.lock);
  snprintf(buf, sizeof(buf),
           "frames=%lld,bytes=%lld,key=%lld,drop=%lld,err=%d,cap=%d,mode=%d,%dx%d@%d",
           (long long)h.frames_out, (long long)h.bytes_out, (long long)h.key_frames,
           (long long)h.dropped, h.last_error, h.capture_state, h.mode,
           h.width, h.height, h.fps);
  pthread_mutex_unlock(&h.lock);
  napi_value out;
  napi_create_string_utf8(env, buf, NAPI_AUTO_LENGTH, &out);
  return out;
}

static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor desc[] = {
      {"start", NULL, js_start, NULL, NULL, NULL, napi_default, NULL},
      {"stop", NULL, js_stop, NULL, NULL, NULL, napi_default, NULL},
      {"requestKeyFrame", NULL, js_request_key_frame, NULL, NULL, NULL, napi_default, NULL},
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
    .nm_modname = "osmiumhost",
    .nm_priv = NULL,
    .reserved = {0},
};

__attribute__((constructor)) static void register_osmiumhost(void) {
  napi_module_register(&g_module);
}
