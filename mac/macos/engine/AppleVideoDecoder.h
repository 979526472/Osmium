#pragma once

// VideoToolbox hardware decoder for the macOS client. Mirrors the public
// surface of AndroidVideoDecoder so the shared OsmiumMobileApi.cpp drives both.
// The Flutter texture reads IOSurface-backed BGRA frames from AppleFrameSink.
// HDR frames are tone-mapped to sRGB before reaching the sink.

#include "VideoReassembler.h"

#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <utility>
#include <vector>

namespace osmium::mobile
{
    // Latest-frame mailbox between the decoder and the Flutter texture.
    class AppleFrameSink
    {
    public:
        using FrameReadyFn = void (*)(void* ctx);

        AppleFrameSink(void* ctx, FrameReadyFn fn) : m_Ctx(ctx), m_Fn(fn) {}
        ~AppleFrameSink();

        AppleFrameSink(const AppleFrameSink&) = delete;
        AppleFrameSink& operator=(const AppleFrameSink&) = delete;

        // Retains pb, drops the previous frame, then notifies the texture.
        void Present(CVPixelBufferRef pb);

        // +1 retained, or nullptr when nothing was decoded yet.
        CVPixelBufferRef CopyLatest();

        // No callbacks after this returns.
        void Detach();

    private:
        std::mutex m_Mutex;
        void* m_Ctx;
        FrameReadyFn m_Fn;
        CVPixelBufferRef m_Latest = nullptr;
    };

    std::shared_ptr<AppleFrameSink> AcquireAppleFrameSink(int64_t id);

    class AppleVideoDecoder
    {
    public:
        AppleVideoDecoder() = default;
        ~AppleVideoDecoder();

        AppleVideoDecoder(const AppleVideoDecoder&) = delete;
        AppleVideoDecoder& operator=(const AppleVideoDecoder&) = delete;

        void SetSurface(std::shared_ptr<AppleFrameSink> sink);
        void Release();

        // Decodes synchronously; returns 1 when a frame reached the sink.
        uint32_t DecodeAndRender(const AssembledVideoFrame& frame, uint32_t& outDecodeTimeUs,
                                 bool hasBacklog = false, uint64_t* outRenderedCaptureUs = nullptr);

        // Decoding is synchronous, so nothing is ever pending.
        uint32_t DrainPendingOutput(uint32_t& outDecodeTimeUs, uint64_t* outRenderedCaptureUs = nullptr);

        void RecoverCodec(bool hardRebuild);

        uint32_t GetWidth() const { return m_Width.load(std::memory_order_relaxed); }
        uint32_t GetHeight() const { return m_Height.load(std::memory_order_relaxed); }
        uint8_t GetCodecId() const { return m_CodecId.load(std::memory_order_relaxed); }
        bool IsWaitingForKeyFrame() const { return m_WaitForKeyFrame.load(std::memory_order_relaxed); }
        bool HasSurface() const { return m_HasSurface.load(std::memory_order_acquire); }
        bool HasInFlightFrames() const { return false; }
        bool ConsumeSurfaceStale() { return m_SurfaceStale.exchange(false, std::memory_order_acq_rel); }
#if defined(OSMIUM_IOS_CLIENT)
        bool ConsumeYuv444DecodeFailure() { return std::exchange(m_Yuv444DecodeFailed, false); }
#endif
        void ResyncAtNextKeyFrame() { m_WaitForKeyFrame.store(true, std::memory_order_relaxed); }

    private:
        struct Nal
        {
            const uint8_t* data;
            size_t size;
        };

        bool EnsureSessionLocked(const AssembledVideoFrame& frame, const std::vector<Nal>& units);
        bool BuildFormatLocked(uint8_t codecId, const std::vector<Nal>& units, uint16_t width, uint16_t height,
                               bool isHdr);
        void DestroySessionLocked();
        CVPixelBufferRef ToneMapHdr(CVPixelBufferRef source);
        CMBlockBufferRef BuildSampleLocked(uint8_t codecId, std::vector<Nal>& units) const;

        static void SplitAnnexB(const uint8_t* data, size_t size, std::vector<Nal>& out);
        static void SplitObus(const uint8_t* data, size_t size, std::vector<Nal>& out);
        static void OnDecoded(void* refCon, void* frameRefCon, OSStatus status, VTDecodeInfoFlags flags,
                              CVImageBufferRef image, CMTime pts, CMTime duration);

        std::mutex m_Mutex;
        std::shared_ptr<AppleFrameSink> m_Sink;
        VTDecompressionSessionRef m_Session = nullptr;
        CMVideoFormatDescriptionRef m_Format = nullptr;
#if defined(OSMIUM_IOS_CLIENT)
        bool m_Yuv444DecodeFailed = false;
        OSStatus m_DecodeOutputStatus = noErr;
#endif
        std::vector<std::vector<uint8_t>> m_ParamSets; // parameter sets / AV1 sequence header in use

        std::atomic<bool> m_WaitForKeyFrame{true};
        std::atomic<bool> m_HasSurface{false};
        std::atomic<bool> m_SurfaceStale{false};
        std::atomic<uint8_t> m_CodecId{0};
        std::atomic<uint32_t> m_Width{0};
        std::atomic<uint32_t> m_Height{0};
        uint32_t m_ConsecutiveErrors = 0;
        bool m_IsHdr = false;
        CVPixelBufferPoolRef m_HdrOutputPool = nullptr;
        size_t m_HdrOutputWidth = 0;
        size_t m_HdrOutputHeight = 0;

        // Written by OnDecoded during the synchronous DecodeFrame call.
        uint32_t m_FramesOut = 0;
    };
}
