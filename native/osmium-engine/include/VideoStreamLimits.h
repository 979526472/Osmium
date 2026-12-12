#pragma once

#include <algorithm>
#include <initializer_list>

namespace osmium::video
{
    inline constexpr int kMaxStreamWidth = 8192;
    inline constexpr int kMaxStreamHeight = 4320;
    inline constexpr int kMaxStreamFps = 460;

    constexpr int RelayCaptureFpsLimit(int bitrateKbps)
    {
        if (bitrateKbps >= 8000) return 165;
        if (bitrateKbps >= 6000) return 120;
        if (bitrateKbps >= 4000) return 90;
        return 60;
    }

    struct VideoMode
    {
        int width;
        int height;
        int fps;
    };

    inline VideoMode FitVideoMode(VideoMode mode, int maxWidth, int maxHeight)
    {
        if (maxWidth > 0 && maxHeight > 0 && maxWidth != maxHeight &&
            (mode.width < mode.height) != (maxWidth < maxHeight))
            std::swap(maxWidth, maxHeight);
        const double scale = (std::min)({
            1.0,
            maxWidth > 0 ? static_cast<double>(maxWidth) / mode.width : 1.0,
            maxHeight > 0 ? static_cast<double>(maxHeight) / mode.height : 1.0
        });
        mode.width = (std::max)(2, static_cast<int>(mode.width * scale) & ~1);
        mode.height = (std::max)(2, static_cast<int>(mode.height * scale) & ~1);
        return mode;
    }

    inline VideoMode LowerH264Resolution(VideoMode mode)
    {
        for (const auto& limit : {VideoMode{3840, 2160, 120}, VideoMode{2560, 1440, 120},
                                  VideoMode{1920, 1080, 120}, VideoMode{1280, 720, 60}})
        {
            auto reduced = FitVideoMode(mode, limit.width, limit.height);
            if (reduced.width == mode.width && reduced.height == mode.height) continue;
            reduced.fps = (std::min)(mode.fps, limit.fps);
            return reduced;
        }
        return mode;
    }

    template<class Open>
    bool OpenVideoMode(VideoMode& mode, Open open)
    {
        if (open(mode)) return true;

        const bool above4K = (std::max)(mode.width, mode.height) > 3840 ||
                             (std::min)(mode.width, mode.height) > 2160;
        if (!above4K && mode.fps <= 240) return false;

        for (const int fps : {360, 240, 120, 60})
        {
            if (fps >= mode.fps) continue;
            const VideoMode candidate{mode.width, mode.height, fps};
            if (open(candidate))
            {
                mode = candidate;
                return true;
            }
        }

        if (!above4K) return false;
        auto candidate = FitVideoMode(mode, 3840, 2160);
        candidate.fps = (std::min)(candidate.fps, 120);
        if (!open(candidate))
        {
            if (candidate.fps <= 60) return false;
            candidate.fps = 60;
            if (!open(candidate)) return false;
        }

        mode = candidate;
        return true;
    }

    template<class Open>
    bool OpenH264VideoMode(VideoMode& mode, Open open)
    {
        if (OpenVideoMode(mode, open)) return true;
        auto current = FitVideoMode(mode, 3840, 2160);
        const bool triedLowerFpsAtCurrentSize = mode.fps > 240 ||
            current.width != mode.width || current.height != mode.height;
        if (!triedLowerFpsAtCurrentSize && current.fps > 60)
        {
            const VideoMode candidate{current.width, current.height, 60};
            if (open(candidate))
            {
                mode = candidate;
                return true;
            }
        }
        for (;;)
        {
            auto candidate = LowerH264Resolution(current);
            if (candidate.width == current.width && candidate.height == current.height) return false;
            current = candidate;
            if (!open(candidate))
            {
                if (candidate.fps <= 60) continue;
                candidate.fps = 60;
                if (!open(candidate)) continue;
            }
            mode = candidate;
            return true;
        }
    }
}
