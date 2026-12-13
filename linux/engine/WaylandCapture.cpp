#include "WaylandCapture.h"
#include "PixelBufferCache.h"
#include "VideoStreamLimits.h"

#include <pipewire/pipewire.h>
#include <spa/param/video/format-utils.h>
#include <spa/pod/builder.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cstring>
#include <mutex>

namespace osmium::linux_desktop {
namespace {
constexpr uint64_t kMaxFramePixels = static_cast<uint64_t>(osmium::video::kMaxStreamWidth) *
                                     osmium::video::kMaxStreamHeight;
constexpr uint32_t kMaxCursorSize = 256;

class LoopLock {
public:
    explicit LoopLock(pw_thread_loop* loop) : loop_(loop) { pw_thread_loop_lock(loop_); }
    ~LoopLock() { pw_thread_loop_unlock(loop_); }

private:
    pw_thread_loop* loop_;
};

AVPixelFormat PixelFormat(uint32_t format) {
    switch (format) {
    case SPA_VIDEO_FORMAT_BGRx: return AV_PIX_FMT_BGR0;
    case SPA_VIDEO_FORMAT_BGRA: return AV_PIX_FMT_BGRA;
    case SPA_VIDEO_FORMAT_RGBx: return AV_PIX_FMT_RGB0;
    case SPA_VIDEO_FORMAT_RGBA: return AV_PIX_FMT_RGBA;
    default: return AV_PIX_FMT_NONE;
    }
}

bool BlueFirst(AVPixelFormat format) {
    return format == AV_PIX_FMT_BGR0 || format == AV_PIX_FMT_BGRA;
}

struct Cursor {
    DesktopFrame image;
    int width = 0;
    int height = 0;
    int x = 0;
    int y = 0;
    bool visible = false;

    void Update(const spa_buffer* buffer) {
        const auto* meta = spa_buffer_find_meta(buffer, SPA_META_Cursor);
        if (!meta || meta->size < sizeof(spa_meta_cursor)) return;
        const auto* cursor = static_cast<const spa_meta_cursor*>(meta->data);
        visible = spa_meta_cursor_is_valid(cursor);
        if (!visible) return;
        x = cursor->position.x - cursor->hotspot.x;
        y = cursor->position.y - cursor->hotspot.y;
        if (!cursor->bitmap_offset) return;
        image.pixels.clear();
        if (cursor->bitmap_offset < sizeof(spa_meta_cursor) ||
            cursor->bitmap_offset > meta->size - sizeof(spa_meta_bitmap)) return;
        const auto* bitmap = SPA_MEMBER(cursor, cursor->bitmap_offset, const spa_meta_bitmap);
        const uint32_t bitmapBytes = meta->size - cursor->bitmap_offset;
        const auto format = PixelFormat(bitmap->format);
        if (format != AV_PIX_FMT_BGRA && format != AV_PIX_FMT_RGBA) return;
        if (!bitmap->size.width || !bitmap->size.height ||
            bitmap->size.width > kMaxCursorSize || bitmap->size.height > kMaxCursorSize ||
            bitmap->stride < static_cast<int32_t>(bitmap->size.width * 4) ||
            bitmap->offset < sizeof(spa_meta_bitmap) || bitmap->offset > bitmapBytes) return;
        const uint64_t bytes = static_cast<uint64_t>(bitmap->stride) * bitmap->size.height;
        if (bytes > bitmapBytes - bitmap->offset) return;
        width = bitmap->size.width;
        height = bitmap->size.height;
        image.format = format;
        image.stride = bitmap->stride;
        const auto* data = SPA_MEMBER(bitmap, bitmap->offset, const uint8_t);
        image.pixels.assign(data, data + bytes);
    }

    void Draw(DesktopFrame& frame, int frameWidth, int frameHeight) const {
        if (!visible || image.pixels.empty()) return;
        const bool swapChannels = BlueFirst(frame.format) != BlueFirst(image.format);
        for (int row = std::max(0, -y); row < std::min(height, frameHeight - y); ++row) {
            for (int col = std::max(0, -x); col < std::min(width, frameWidth - x); ++col) {
                const auto* source = image.pixels.data() + row * image.stride + col * 4;
                auto* dest = frame.pixels.data() + (row + y) * frame.stride + (col + x) * 4;
                const unsigned alpha = source[3];
                for (int channel = 0; channel < 3; ++channel) {
                    const unsigned value = source[swapChannels ? 2 - channel : channel];
                    dest[channel] = std::min(255u, value + dest[channel] * (255u - alpha) / 255u);
                }
            }
        }
    }
};
} // namespace

struct WaylandCapture::State {
    struct Stream {
        State* owner = nullptr;
        pw_stream* handle = nullptr;
        spa_hook listener{};
        DisplayInfo display;
        AVPixelFormat format = AV_PIX_FMT_NONE;
        PixelBufferCache<DesktopFrame, &DesktopFrame::pixels> buffers;
        std::shared_ptr<const DesktopFrame> frame;
        Cursor cursor;
        bool failed = false;
    };

    pw_thread_loop* loop = nullptr;
    pw_context* context = nullptr;
    pw_core* core = nullptr;
    spa_hook coreListener{};
    bool started = false;
    bool failed = false;
    std::vector<std::unique_ptr<Stream>> streams;

    ~State() {
        if (!loop) return;
        if (started) pw_thread_loop_lock(loop);
        for (const auto& stream : streams) {
            if (stream->handle) pw_stream_destroy(stream->handle);
        }
        if (core) pw_core_disconnect(core);
        if (context) pw_context_destroy(context);
        if (started) {
            pw_thread_loop_unlock(loop);
            pw_thread_loop_stop(loop);
        }
        pw_thread_loop_destroy(loop);
    }

    static void StreamState(void* data, pw_stream_state, pw_stream_state state, const char*) {
        auto& stream = *static_cast<Stream*>(data);
        stream.failed = state == PW_STREAM_STATE_ERROR || state == PW_STREAM_STATE_UNCONNECTED;
        pw_thread_loop_signal(stream.owner->loop, false);
    }

    static void FormatChanged(void* data, uint32_t id, const spa_pod* param) {
        auto& stream = *static_cast<Stream*>(data);
        if (id != SPA_PARAM_Format || !param) return;
        spa_video_info_raw format{};
        if (spa_format_video_raw_parse(param, &format) < 0 || format.size.width < 2 || format.size.height < 2 ||
            format.size.width > 16384 || format.size.height > 16384 ||
            static_cast<uint64_t>(format.size.width) * format.size.height > kMaxFramePixels) return;
        stream.display.width = format.size.width;
        stream.display.height = format.size.height;
        stream.frame.reset();
        stream.format = PixelFormat(format.format);

        uint8_t bytes[512];
        spa_pod_builder builder = SPA_POD_BUILDER_INIT(bytes, sizeof(bytes));
        const spa_pod* params[] = {
            static_cast<const spa_pod*>(spa_pod_builder_add_object(&builder,
                SPA_TYPE_OBJECT_ParamBuffers, SPA_PARAM_Buffers,
                SPA_PARAM_BUFFERS_dataType, SPA_POD_CHOICE_FLAGS_Int((1 << SPA_DATA_MemFd) | (1 << SPA_DATA_MemPtr)))),
            static_cast<const spa_pod*>(spa_pod_builder_add_object(&builder,
                SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta,
                SPA_PARAM_META_type, SPA_POD_Id(SPA_META_Cursor),
                SPA_PARAM_META_size, SPA_POD_Int(sizeof(spa_meta_cursor) + sizeof(spa_meta_bitmap) +
                    kMaxCursorSize * kMaxCursorSize * 4)))
        };
        pw_stream_update_params(stream.handle, params, std::size(params));
    }

    static void Process(void* data) {
        auto& stream = *static_cast<Stream*>(data);
        while (auto* packet = pw_stream_dequeue_buffer(stream.handle)) {
            const auto* buffer = packet->buffer;
            stream.cursor.Update(buffer);
            if (buffer->n_datas && stream.format != AV_PIX_FMT_NONE) {
                const auto& source = buffer->datas[0];
                const auto* chunk = source.chunk;
                const size_t rowBytes = stream.display.width * 4;
                if (source.data && chunk && chunk->stride >= static_cast<int>(rowBytes) &&
                    chunk->offset < source.maxsize) {
                    const size_t used = (stream.display.height - 1) * static_cast<size_t>(chunk->stride) + rowBytes;
                    if (used <= std::min(chunk->size, source.maxsize - chunk->offset)) {
                        const auto* pixels = static_cast<const uint8_t*>(source.data) + chunk->offset;
                        // Start with one buffer. After overlapping reads, rotate
                        // the spare instead of freeing it on every idle frame.
                        if (!stream.buffers.HasSpare()) stream.frame.reset();
                        auto frame = stream.buffers.Make(rowBytes * stream.display.height + 64);
                        frame->format = stream.format;
                        frame->stride = rowBytes;
                        for (int row = 0; row < stream.display.height; ++row) {
                            std::memcpy(frame->pixels.data() + row * rowBytes,
                                pixels + row * static_cast<size_t>(chunk->stride), rowBytes);
                        }
                        stream.frame = std::move(frame);
                    }
                }
            }
            pw_stream_queue_buffer(stream.handle, packet);
        }
        pw_thread_loop_signal(stream.owner->loop, false);
    }

    void OpenStream(const PortalMonitor& monitor) {
        static const pw_stream_events events{
            .version = PW_VERSION_STREAM_EVENTS,
            .state_changed = StreamState,
            .param_changed = FormatChanged,
            .process = Process,
        };
        auto& stream = *streams.emplace_back(std::make_unique<Stream>());
        stream.owner = this;
        stream.display = monitor.logical;
        stream.handle = pw_stream_new(core, "Osmium screen capture", pw_properties_new(
            PW_KEY_MEDIA_TYPE, "Video", PW_KEY_MEDIA_CATEGORY, "Capture",
            PW_KEY_MEDIA_ROLE, "Screen", nullptr));
        if (!stream.handle) {
            stream.failed = true;
            return;
        }
        pw_stream_add_listener(stream.handle, &stream.listener, &events, &stream);
        uint8_t bytes[512];
        spa_pod_builder builder = SPA_POD_BUILDER_INIT(bytes, sizeof(bytes));
        const auto* format = static_cast<const spa_pod*>(spa_pod_builder_add_object(&builder,
            SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat,
            SPA_FORMAT_mediaType, SPA_POD_Id(SPA_MEDIA_TYPE_video),
            SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
            SPA_FORMAT_VIDEO_format, SPA_POD_CHOICE_ENUM_Id(5, SPA_VIDEO_FORMAT_BGRx,
                SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRA, SPA_VIDEO_FORMAT_RGBx, SPA_VIDEO_FORMAT_RGBA)));
        const auto flags = static_cast<pw_stream_flags>(PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS);
        if (pw_stream_connect(stream.handle, PW_DIRECTION_INPUT, monitor.logical.node, flags, &format, 1) < 0)
            stream.failed = true;
    }
};

WaylandCapture::WaylandCapture() : state_(std::make_unique<State>()) {}
WaylandCapture::~WaylandCapture() = default;

bool WaylandCapture::Open(int fd, const std::vector<PortalMonitor>& monitors) {
    if (fd < 0) return false;
    static std::once_flag init;
    std::call_once(init, [] { pw_init(nullptr, nullptr); });
    auto& state = *state_;
    state.loop = pw_thread_loop_new("osmium-screen", nullptr);
    if (!state.loop || pw_thread_loop_start(state.loop) < 0) {
        close(fd);
        return false;
    }
    state.started = true;
    LoopLock lock(state.loop);
    state.context = pw_context_new(pw_thread_loop_get_loop(state.loop), nullptr, 0);
    if (!state.context) {
        close(fd);
        return false;
    }
    state.core = pw_context_connect_fd(state.context, fd, nullptr, 0);
    if (!state.core) return false;
    static const pw_core_events coreEvents{
        .version = PW_VERSION_CORE_EVENTS,
        .error = [](void* data, uint32_t id, int, int, const char*) {
            if (id != PW_ID_CORE) return;
            auto& state = *static_cast<State*>(data);
            state.failed = true;
            pw_thread_loop_signal(state.loop, false);
        }
    };
    pw_core_add_listener(state.core, &state.coreListener, &coreEvents, &state);
    // Failed monitors retain their slots without blocking other authorized streams.
    for (const auto& monitor : monitors) state.OpenStream(monitor);
    timespec deadline{};
    pw_thread_loop_get_time(state.loop, &deadline, 4 * SPA_NSEC_PER_SEC);
    const auto hasFrame = [](const auto& s) { return !s->failed && s->frame; };
    const auto pending = [](const auto& s) { return !s->failed && !s->frame; };
    while (!state.failed && std::any_of(state.streams.begin(), state.streams.end(), pending)) {
        if (pw_thread_loop_timed_wait_full(state.loop, &deadline) < 0) break;
    }
    return !state.failed && std::any_of(state.streams.begin(), state.streams.end(), hasFrame);
}

std::vector<DisplayInfo> WaylandCapture::Displays() {
    auto& state = *state_;
    LoopLock lock(state.loop);
    if (state.failed) return {};
    std::vector<DisplayInfo> displays;
    for (const auto& stream : state.streams) {
        // Portal indices are also used for saved selections and switch requests.
        // Keep the slot and node even while the first frame is pending.
        auto& display = displays.emplace_back(stream->display);
        display.waitingForFrame = !stream->failed && !stream->frame;
        if (stream->failed || display.waitingForFrame) display.width = display.height = 0;
    }
    return displays;
}

bool WaylandCapture::Capture(const DisplayInfo& display, bool withCursor, DesktopFrame& frame) {
    auto& state = *state_;
    std::shared_ptr<const DesktopFrame> snapshot;
    Cursor cursor;
    {
        LoopLock lock(state.loop);
        if (state.failed) return false;
        for (const auto& stream : state.streams) {
            if (stream->display.node != display.node) continue;
            if (stream->failed || !stream->frame || stream->display.width != display.width ||
                stream->display.height != display.height) return false;
            snapshot = stream->frame;
            if (withCursor && stream->cursor.visible) cursor = stream->cursor;
            break;
        }
    }
    if (!snapshot) return false;
    frame = *snapshot;
    if (withCursor) cursor.Draw(frame, display.width, display.height);
    return true;
}

} // namespace osmium::linux_desktop
