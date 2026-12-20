#pragma once

#include <algorithm>
#include <atomic>
#include <cstdint>

namespace osmium::recovery
{
    constexpr uint8_t interruptedFlag = 0x40;
    constexpr uint8_t progressFlag = 0x5a;
    constexpr uint8_t audioOnPrimary = 0x40;
    constexpr int requestFrame = 1;
    constexpr int resetCodec = 2;
    constexpr int restoreAudio = 4;
    constexpr int lostReturnPath = 8;
    constexpr int stalledMedia = 16;

    inline uint16_t Progress(uint32_t video, uint32_t audio)
    {
        return static_cast<uint16_t>((video & 255U) | ((audio & 255U) << 8));
    }

    class SessionHealth
    {
        struct Track
        {
            uint64_t since = 0;
            uint64_t last = 0;
            unsigned samples = 0;
            unsigned stage = 0;

            uint64_t Observe(uint64_t now, bool missing, bool evidence)
            {
                if (!missing || (last && now > last + 2500)) *this = {};
                if (missing && evidence)
                {
                    if (!since) since = now;
                    last = now;
                    if (samples < 10) ++samples;
                }
                return samples >= 3 && now >= since ? now - since : 0;
            }
        };

        std::atomic<uint64_t> pongMs{0};
        std::atomic<uint32_t> progress{0};
        std::atomic<uint64_t> audioRx{0};
        uint64_t observedPong = 0;
        uint64_t previousPoll = 0;
        uint64_t previousVideo = 0;
        uint32_t previousProgress = 0;
        int previousRoute = 0;
        Track video;
        Track silentVideo;
        Track audio;
        Track render;
        Track upstream;

        static bool Old(uint64_t now, uint64_t when, uint64_t age)
        {
            return !when || (now >= when && now - when >= age);
        }

    public:
        void Pong(uint64_t now, uint8_t flags, uint16_t marker)
        {
            progress.store(flags == progressFlag ? 0x10000U | marker : 0, std::memory_order_relaxed);
            pongMs.store(now, std::memory_order_release);
        }

        void Audio(uint64_t now) { audioRx.store(now, std::memory_order_relaxed); }

        int Poll(uint64_t now, int route, uint64_t lastRx, uint64_t videoRx, uint64_t lastPresented,
                 bool visible, bool muted)
        {
            const auto pong = pongMs.load(std::memory_order_acquire);
            const auto current = progress.load(std::memory_order_relaxed);
            const bool reset = route != previousRoute || !previousPoll || now < previousPoll ||
                               now - previousPoll > 2500;
            previousPoll = now;
            previousRoute = route;
            if (reset)
            {
                video = silentVideo = audio = render = upstream = {};
                previousProgress = current;
                previousVideo = videoRx;
                observedPong = pong;
                return 0;
            }

            const bool advanced = pong != observedPong && current && previousProgress && !Old(now, pong, 1800);
            const auto diff = current ^ previousProgress;
            const bool receiving = !Old(now, lastRx, 1200);
            const auto upGap = upstream.Observe(now, pong && Old(now, pong, 2500) && receiving, receiving);
            const auto videoGap = video.Observe(now, visible && Old(now, videoRx, 1200),
                                                 advanced && (diff & 255U));
            silentVideo.Observe(now, visible && lastPresented && videoRx && previousVideo == videoRx &&
                                receiving && Old(now, videoRx, 1200), pong != observedPong && !Old(now, pong, 1200));
            const auto audioGap = audio.Observe(now, !muted && Old(now, audioRx.load(), 1200),
                                                 advanced && (diff & 0xff00U));
            const auto renderGap = render.Observe(now, visible && Old(now, lastPresented, 1400),
                                                   videoRx != previousVideo && !Old(now, videoRx, 1000));
            previousProgress = current;
            previousVideo = videoRx;
            observedPong = pong;
            int actions = 0;
            if (upGap >= 4500) actions |= lostReturnPath;
            const bool needsRefresh = !silentVideo.stage && silentVideo.samples >= 3 && Old(now, videoRx, 1800);
            if (needsRefresh || (videoGap >= 1200 && !video.stage) || (renderGap >= 1200 && !render.stage))
            {
                if (needsRefresh || videoGap >= 1200) video.stage = silentVideo.stage = 1;
                if (renderGap >= 1200) render.stage = 1;
                actions |= requestFrame;
            }
            if (renderGap >= 3500 && render.stage < 2)
            {
                render.stage = 2;
                actions |= resetCodec | requestFrame;
            }
            if (audioGap >= 1800 && !audio.stage)
            {
                audio.stage = 1;
                actions |= restoreAudio;
            }
            if (videoGap >= 7500 || renderGap >= 10000 || audioGap >= 11000) actions |= stalledMedia;
            return actions;
        }
    };
}
