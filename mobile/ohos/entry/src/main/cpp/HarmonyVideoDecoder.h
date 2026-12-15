#pragma once

#include "VideoReassembler.h"
#include <native_window/external_window.h>
#include <multimedia/player_framework/native_avcodec_videodecoder.h>
#include <atomic>
#include <memory>
#include <mutex>

namespace osmium::mobile
{
    class HarmonyVideoDecoder
    {
        using Surface = std::shared_ptr<OHNativeWindow>;
        std::mutex lock_;
        OH_AVCodec* decoder_ = nullptr;
        Surface surface_;
        std::atomic<uint32_t> width_{0}, height_{0}, pending_{0};
        std::atomic<int> fps_{60};
        std::atomic<uint8_t> codec_{0};
        std::atomic<bool> ready_{false}, waiting_{true}, stale_{false}, unsupported444_{false};
        uint8_t flags_ = 0;
        bool useLowLatency_ = true;

        void Stop();
        bool Configure(const AssembledVideoFrame& frame);
        uint32_t Drain(uint64_t* capture, bool& failed);

    public:
        static Surface Acquire(int64_t id);
        ~HarmonyVideoDecoder() { Release(); }
        void SetSurface(Surface surface);
        void SetRequestedFps(int fps);
        void Release();
        uint32_t DecodeAndRender(const AssembledVideoFrame& frame, uint32_t& decodeUs, bool backlog,
                                 uint64_t* capture, bool* h264Failure);
        uint32_t DrainPendingOutput(uint32_t& decodeUs, uint64_t* capture);
        void RecoverCodec(bool hard);
        uint32_t GetWidth() const { return width_.load(); }
        uint32_t GetHeight() const { return height_.load(); }
        uint8_t GetCodecId() const { return codec_.load(); }
        bool IsWaitingForKeyFrame() const { return waiting_.load(); }
        bool HasSurface() const { return ready_.load(); }
        bool HasInFlightFrames() const { return pending_.load() > 0; }
        bool ConsumeSurfaceStale() { return stale_.exchange(false); }
        bool ConsumeYuv444DecodeFailure() { return unsupported444_.exchange(false); }
        void ResyncAtNextKeyFrame() { waiting_.store(true); }
    };
}
