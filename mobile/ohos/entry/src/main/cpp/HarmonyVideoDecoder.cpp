#include "HarmonyVideoDecoder.h"
#include "MobileTransport.h"
#include "OsmiumMobileApi.h"
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avformat.h>
#include <algorithm>
#include <cstring>

namespace
{
    const char* Mime(int id)
    {
        switch (id)
        {
        case 1: return "video/avc";
        case 2: return "video/hevc";
        case 3: return "video/av01";
        default: return nullptr;
        }
    }
}

extern "C" OSMIUM_MOBILE_API int32_t OsmiumMobile_HasDecoder(int32_t id)
{
    const char* mime = Mime(id);
    return mime && OH_AVCodec_GetCapability(mime, false) != nullptr;
}

namespace osmium::mobile
{
    HarmonyVideoDecoder::Surface HarmonyVideoDecoder::Acquire(int64_t id)
    {
        OHNativeWindow* window = nullptr;
        if (id <= 0 || OH_NativeWindow_CreateNativeWindowFromSurfaceId(static_cast<uint64_t>(id), &window) != 0)
            return {};
        return Surface(window, OH_NativeWindow_DestroyNativeWindow);
    }

    void HarmonyVideoDecoder::Stop()
    {
        if (decoder_)
        {
            OH_VideoDecoder_Stop(decoder_);
            OH_VideoDecoder_Destroy(decoder_);
            decoder_ = nullptr;
        }
        pending_ = 0;
        waiting_ = true;
    }

    void HarmonyVideoDecoder::SetSurface(Surface surface)
    {
        std::lock_guard guard(lock_);
        Stop();
        surface_ = std::move(surface);
        ready_ = static_cast<bool>(surface_);
        stale_ = !surface_;
        useLowLatency_ = true;
    }

    void HarmonyVideoDecoder::Release()
    {
        std::lock_guard guard(lock_);
        Stop();
        surface_.reset();
        ready_ = false;
    }

    void HarmonyVideoDecoder::SetRequestedFps(int fps)
    {
        fps_ = std::clamp(fps, 1, 480);
    }

    void HarmonyVideoDecoder::RecoverCodec(bool hard)
    {
        std::lock_guard guard(lock_);
        if (hard || !decoder_ || OH_VideoDecoder_Flush(decoder_) != AV_ERR_OK ||
            OH_VideoDecoder_Start(decoder_) != AV_ERR_OK) Stop();
        pending_ = 0;
        waiting_ = true;
    }

    bool HarmonyVideoDecoder::Configure(const AssembledVideoFrame& frame)
    {
        Stop();
        const char* mime = Mime(frame.codecId);
        if (!mime || !surface_ || !frame.width || !frame.height || frame.width > 8192 || frame.height > 8192)
            return false;
        OH_NativeWindow_NativeWindowHandleOpt(surface_.get(), SET_BUFFER_GEOMETRY, frame.width, frame.height);
        for (;;)
        {
            decoder_ = OH_VideoDecoder_CreateByMime(mime);
            if (!decoder_) return false;
            auto* format = OH_AVFormat_Create();
            if (!format) { Stop(); return false; }
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_WIDTH, frame.width);
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_HEIGHT, frame.height);
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_ENABLE_SYNC_MODE, 1);
            OH_AVFormat_SetDoubleValue(format, OH_MD_KEY_FRAME_RATE, static_cast<double>(fps_.load()));
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_MAX_INPUT_SIZE,
                static_cast<int32_t>(std::clamp<size_t>(frame.payload.size(), 2u << 20, 16u << 20)));
            if (useLowLatency_) OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENABLE_LOW_LATENCY, 1);
            auto result = OH_VideoDecoder_Configure(decoder_, format);
            OH_AVFormat_Destroy(format);
            if (result == AV_ERR_OK)
            {
                result = OH_VideoDecoder_SetSurface(decoder_, surface_.get());
                if (result != AV_ERR_OK) stale_ = true;
            }
            if (result == AV_ERR_OK && OH_VideoDecoder_Prepare(decoder_) == AV_ERR_OK &&
                OH_VideoDecoder_Start(decoder_) == AV_ERR_OK) break;
            Stop();
            if (!useLowLatency_) return false;
            useLowLatency_ = false;
        }
        stale_ = false;
        width_ = frame.width;
        height_ = frame.height;
        codec_ = frame.codecId;
        flags_ = frame.colorFlags;
        return true;
    }

    uint32_t HarmonyVideoDecoder::Drain(uint64_t* capture, bool& failed)
    {
        uint32_t rendered = 0;
        for (int i = 0; decoder_ && i < 12; ++i)
        {
            uint32_t index = 0;
            const auto result = OH_VideoDecoder_QueryOutputBuffer(decoder_, &index, 0);
            if (result == AV_ERR_STREAM_CHANGED) continue;
            if (result == AV_ERR_TRY_AGAIN_LATER) break;
            if (result != AV_ERR_OK) { failed = true; break; }
            OH_AVCodecBufferAttr attr{};
            auto* buffer = OH_VideoDecoder_GetOutputBuffer(decoder_, index);
            if (buffer) OH_AVBuffer_GetBufferAttr(buffer, &attr);
            if (pending_.load() != 0) --pending_;
            if (OH_VideoDecoder_RenderOutputBuffer(decoder_, index) != AV_ERR_OK)
            {
                OH_VideoDecoder_FreeOutputBuffer(decoder_, index);
                stale_ = true;
                failed = true;
                break;
            }
            if (capture && attr.pts > 0) *capture = static_cast<uint64_t>(attr.pts);
            ++rendered;
        }
        if (failed)
        {
            if (flags_ & proto::kVideoFlagYuv444) unsupported444_ = true;
            Stop();
        }
        return rendered;
    }

    uint32_t HarmonyVideoDecoder::DrainPendingOutput(uint32_t& decodeUs, uint64_t* capture)
    {
        std::lock_guard guard(lock_);
        const auto began = MobileTransport::NowMicros();
        bool failed = false;
        auto count = Drain(capture, failed);
        decodeUs = static_cast<uint32_t>(MobileTransport::NowMicros() - began);
        return count;
    }

    uint32_t HarmonyVideoDecoder::DecodeAndRender(const AssembledVideoFrame& frame, uint32_t& decodeUs,
        bool backlog, uint64_t* capture, bool* h264Failure)
    {
        std::lock_guard guard(lock_);
        if (!surface_ || frame.payload.empty() || frame.payload.size() > (16u << 20)) return 0;
        const auto began = MobileTransport::NowMicros();
        const bool change = !decoder_ || codec_ != frame.codecId || width_ != frame.width ||
                            height_ != frame.height || flags_ != frame.colorFlags;
        if ((change || waiting_) && !frame.isKeyFrame) { waiting_ = true; return 0; }
        auto reject = [&] {
            if (h264Failure && frame.codecId == 1) *h264Failure = true;
            if (frame.colorFlags & proto::kVideoFlagYuv444) unsupported444_ = true;
            Stop();
        };
        if (change && !Configure(frame)) { reject(); return 0; }
        bool failed = false;
        uint32_t count = Drain(capture, failed);
        if (failed) return count;
        uint32_t index = 0;
        if (OH_VideoDecoder_QueryInputBuffer(decoder_, &index, backlog ? 1500 : 5000) != AV_ERR_OK)
        {
            waiting_ = true;
            return count;
        }
        auto* input = OH_VideoDecoder_GetInputBuffer(decoder_, index);
        auto* address = input ? OH_AVBuffer_GetAddr(input) : nullptr;
        const auto bytes = static_cast<int32_t>(frame.payload.size());
        if (!address || OH_AVBuffer_GetCapacity(input) < bytes) { reject(); return count; }
        std::memcpy(address, frame.payload.data(), frame.payload.size());
        OH_AVCodecBufferAttr attr{};
        attr.pts = static_cast<int64_t>(frame.captureTimeUs);
        attr.size = bytes;
        attr.flags = frame.isKeyFrame ? AVCODEC_BUFFER_FLAGS_SYNC_FRAME : AVCODEC_BUFFER_FLAGS_NONE;
        if (OH_AVBuffer_SetBufferAttr(input, &attr) != AV_ERR_OK ||
            OH_VideoDecoder_PushInputBuffer(decoder_, index) != AV_ERR_OK)
        {
            reject();
            return count;
        }
        ++pending_;
        waiting_ = false;
        count += Drain(capture, failed);
        decodeUs = static_cast<uint32_t>(MobileTransport::NowMicros() - began);
        return count;
    }
}
