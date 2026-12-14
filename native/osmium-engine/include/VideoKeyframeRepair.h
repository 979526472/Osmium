#pragma once

#include <algorithm>
#include <cstdint>

namespace osmium::video
{
    constexpr bool IsVideoReassemblyStalled(uint64_t nowMs, uint64_t lastRenderedMs,
                                           uint64_t lastVideoPacketMs, uint64_t rttMs)
    {
        const uint64_t stallMs = (std::clamp)(rttMs * 4 + 500, uint64_t{1000}, uint64_t{2500});
        return lastRenderedMs != 0 && lastVideoPacketMs > lastRenderedMs && lastVideoPacketMs <= nowMs &&
               nowMs - lastVideoPacketMs < stallMs && nowMs - lastRenderedMs >= stallMs;
    }

    struct KeyframeNackTiming
    {
        uint64_t reorderedMs;
        uint64_t stalledMs;
        uint64_t retryMs;
    };

    constexpr KeyframeNackTiming NackTiming(bool lan, uint32_t frameId, uint64_t rttMs)
    {
        if (lan && frameId == 1 && rttMs <= 50)
            return {12, (std::max)(uint64_t{18}, rttMs / 2 + 12), (std::max)(uint64_t{35}, rttMs + 20)};
        return {(std::clamp)(rttMs / 5 + 20, uint64_t{25}, uint64_t{55}),
                (std::clamp)(rttMs / 2 + 75, uint64_t{90}, uint64_t{220}),
                (std::clamp)(rttMs + 80, uint64_t{120}, uint64_t{380})};
    }

    inline uint64_t KeyframeRepairTimeoutMs(uint64_t rttMs)
    {
        return (std::clamp)(rttMs * 4 + 350, uint64_t{500}, uint64_t{1400});
    }

    inline uint64_t KeyframeRepairDeadlineMs(uint64_t firstMs, uint64_t lastChunkMs,
                                            uint64_t lastNackMs, uint64_t rttMs)
    {
        const uint64_t base = firstMs + KeyframeRepairTimeoutMs(rttMs);
        const uint64_t grace = (std::clamp)(rttMs + 100, uint64_t{150}, uint64_t{400});
        // Give a recent repair a round trip to finish, with a fixed upper bound.
        const uint64_t latest = (std::min)(base + 300, firstMs + 1400);
        const uint64_t progress = (std::max)(lastChunkMs, lastNackMs);
        return (std::clamp)(progress + grace, base, latest);
    }
}
