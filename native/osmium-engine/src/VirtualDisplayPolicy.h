#pragma once

#include "OsmiumCommon.h"

namespace osmium::display
{
    inline bool MatchesMode(const DEVMODEW& current, int width, int height, int refreshHz)
    {
        return static_cast<int>(current.dmPelsWidth) == width &&
               static_cast<int>(current.dmPelsHeight) == height &&
               (refreshHz <= 0 || static_cast<int>(current.dmDisplayFrequency) == refreshHz);
    }

    // Windows may restore the previous desktop size after a new indirect monitor
    // is already streaming. Only correct the startup race, never pin a user's mode.
    class SuperScreenModeGuard
    {
    public:
        void Start(uint64_t nowMs)
        {
            m_UntilMs = nowMs + 6000;
            m_Attempts = 0;
        }

        bool Active(uint64_t nowMs) const { return nowMs < m_UntilMs && m_Attempts < 3; }
        void Attempted() { ++m_Attempts; }

    private:
        uint64_t m_UntilMs = 0;
        unsigned m_Attempts = 0;
    };
}
