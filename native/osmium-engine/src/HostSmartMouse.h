#pragma once

#include <cstdint>
#include <optional>
#include "OsmiumCommon.h"

namespace osmium
{
    enum class SmartMouseMode : uint8_t { Absolute, Confined, Relative };
    enum class SmartMouseVisibility : uint8_t { Unknown, Visible, Hidden };
    enum class SmartMouseConfinement : uint8_t { None, Area, Point };

    struct SmartMouseInput
    {
        uint64_t sequence = 0;
        uint64_t timeMs = 0;
        float x = 0.0f;
        float y = 0.0f;
    };

    struct SmartMouseObservation
    {
        HWND foreground = nullptr;
        RECT display{};
        POINT cursor{};
        SmartMouseVisibility visibility = SmartMouseVisibility::Unknown;
        SmartMouseConfinement confinement = SmartMouseConfinement::None;
        bool desktopUiActive = false;
        bool cursorNearCenter = false;
        uint64_t inputSequence = 0;
        std::optional<POINT> inputTarget;
    };

    struct SmartMouseStatus
    {
        SmartMouseMode mode = SmartMouseMode::Absolute;
        SmartMouseVisibility visibility = SmartMouseVisibility::Unknown;
        std::optional<float> x;
        std::optional<float> y;
    };

    class HostSmartMouse
    {
    public:
        static constexpr uint64_t SampleIntervalMs = 40;

        static SmartMouseConfinement ClassifyClip(RECT display, RECT foreground, RECT clip);
        SmartMouseStatus Sample(RECT display, const SmartMouseInput& input, uint64_t nowMs);
        SmartMouseMode Update(const SmartMouseObservation& observation, uint64_t nowMs);
        void Reset();

    private:
        HWND m_Foreground = nullptr;
        RECT m_Display{};
        SmartMouseMode m_Mode = SmartMouseMode::Absolute;
        uint64_t m_LastInputSequence = 0;
        uint64_t m_LastRecenterInputMs = 0;
        uint64_t m_RelativeCandidateSince = 0;
        uint64_t m_RelativeMissingSince = 0;
        POINT m_Anchor{};
        POINT m_LastOffAnchorTarget{};
        unsigned m_RecenterSamples = 0;
    };
}
