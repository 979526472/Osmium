#include "HostSmartMouse.h"

#include <algorithm>
#include <cmath>

namespace osmium
{
    namespace
    {
        constexpr uint64_t kRelativeEnterMs = 80;
        constexpr uint64_t kRelativeReleaseMs = 80;
        constexpr uint64_t kRecentInputMs = 240;
        constexpr LONG kAnchorTolerance = 5;
        constexpr LONG kPointClipSize = 8;

        bool Near(POINT a, POINT b, LONG radius)
        {
            return std::abs(a.x - b.x) <= radius && std::abs(a.y - b.y) <= radius;
        }

        SmartMouseObservation Observe(RECT display, const SmartMouseInput& input, uint64_t nowMs)
        {
            SmartMouseObservation observation{};
            observation.display = display;
            observation.inputSequence = input.sequence;

            CURSORINFO cursor{};
            cursor.cbSize = sizeof(cursor);
            if (GetCursorInfo(&cursor) && !(cursor.flags & CURSOR_SUPPRESSED))
            {
                observation.cursor = cursor.ptScreenPos;
                observation.visibility = cursor.flags & CURSOR_SHOWING
                    ? SmartMouseVisibility::Visible : SmartMouseVisibility::Hidden;
            }

            const HWND foreground = GetForegroundWindow();
            const HMONITOR monitor = MonitorFromRect(&display, MONITOR_DEFAULTTONULL);
            if (!foreground || !monitor || MonitorFromWindow(foreground, MONITOR_DEFAULTTONULL) != monitor)
                return observation;

            RECT window{};
            RECT visible{};
            if (!GetWindowRect(foreground, &window) || !IntersectRect(&visible, &display, &window))
                return observation;

            GUITHREADINFO gui{};
            gui.cbSize = sizeof(gui);
            const DWORD thread = GetWindowThreadProcessId(foreground, nullptr);
            if (!thread || !GetGUIThreadInfo(thread, &gui)) return observation;

            observation.foreground = foreground;
            observation.desktopUiActive = (gui.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE |
                GUI_SYSTEMMENUMODE | GUI_INMOVESIZE)) != 0 ||
                (gui.hwndCaret && gui.hwndFocus &&
                    (gui.hwndCaret == gui.hwndFocus || IsChild(gui.hwndFocus, gui.hwndCaret)));
            RECT clip{};
            if (GetClipCursor(&clip))
                observation.confinement = HostSmartMouse::ClassifyClip(display, window, clip);

            RECT client{};
            if (GetClientRect(foreground, &client))
            {
                MapWindowPoints(foreground, nullptr, reinterpret_cast<POINT*>(&client), 2);
                IntersectRect(&visible, &display, &client);
            }
            if (IsRectEmpty(&visible)) return observation;

            const LONG width = visible.right - visible.left;
            const LONG height = visible.bottom - visible.top;
            const POINT center{visible.left + width / 2, visible.top + height / 2};
            observation.cursorNearCenter = Near(observation.cursor, center,
                std::clamp(std::min(width, height) / 12, 8L, 48L));

            if (input.sequence && input.timeMs <= nowMs && nowMs - input.timeMs <= kRecentInputMs)
            {
                const POINT expected{
                    display.left + std::lround(input.x * (display.right - display.left - 1)),
                    display.top + std::lround(input.y * (display.bottom - display.top - 1))};
                if (PtInRect(&visible, expected)) observation.inputTarget = expected;
            }
            return observation;
        }
    }

    SmartMouseConfinement HostSmartMouse::ClassifyClip(RECT display, RECT foreground, RECT clip)
    {
        RECT visible{};
        // Absolute input already spans exactly the captured display. A clip
        // covering it cannot displace the cursor, even on multi-monitor hosts.
        if (!IntersectRect(&visible, &clip, &display) || EqualRect(&visible, &display) ||
            !EqualRect(&visible, &clip) || !IntersectRect(&visible, &clip, &foreground))
            return SmartMouseConfinement::None;

        return clip.right - clip.left <= kPointClipSize && clip.bottom - clip.top <= kPointClipSize
            ? SmartMouseConfinement::Point : SmartMouseConfinement::Area;
    }

    void HostSmartMouse::Reset()
    {
        *this = HostSmartMouse{};
    }

    SmartMouseMode HostSmartMouse::Update(const SmartMouseObservation& sample, uint64_t nowMs)
    {
        const bool newContext = m_Foreground != sample.foreground || !EqualRect(&m_Display, &sample.display);
        if (newContext || !sample.foreground || sample.desktopUiActive ||
            sample.visibility != SmartMouseVisibility::Hidden)
        {
            Reset();
            m_Foreground = sample.foreground;
            m_Display = sample.display;
            m_LastInputSequence = sample.inputSequence;
            if (sample.foreground && !sample.desktopUiActive && sample.visibility == SmartMouseVisibility::Visible &&
                sample.confinement != SmartMouseConfinement::None)
                m_Mode = SmartMouseMode::Confined;
            if (!sample.foreground || sample.desktopUiActive || sample.visibility != SmartMouseVisibility::Hidden)
                return m_Mode;
        }

        const bool freshInput = sample.inputSequence != m_LastInputSequence;
        m_LastInputSequence = sample.inputSequence;
        const bool atAnchor = m_RecenterSamples && Near(sample.cursor, m_Anchor, kAnchorTolerance);
        if (m_Mode != SmartMouseMode::Relative && (!sample.cursorNearCenter || !atAnchor ||
            (m_RecenterSamples == 1 && nowMs - m_LastRecenterInputMs > kRecentInputMs)))
            m_RecenterSamples = 0;

        if (freshInput && sample.cursorNearCenter && sample.inputTarget && !Near(sample.cursor, *sample.inputTarget, 16))
        {
            if (!m_RecenterSamples)
            {
                m_Anchor = sample.cursor;
                m_LastOffAnchorTarget = *sample.inputTarget;
                m_LastRecenterInputMs = nowMs;
                m_RecenterSamples = 1;
            }
            else if (atAnchor && !Near(m_LastOffAnchorTarget, *sample.inputTarget, 8))
            {
                m_LastOffAnchorTarget = *sample.inputTarget;
                m_RecenterSamples = 2;
            }
        }

        const bool relativeEvidence = sample.confinement == SmartMouseConfinement::Point ||
            (m_RecenterSamples >= 2 && sample.cursorNearCenter && Near(sample.cursor, m_Anchor, kAnchorTolerance));
        if (relativeEvidence)
        {
            m_RelativeMissingSince = 0;
            if (!m_RelativeCandidateSince) m_RelativeCandidateSince = nowMs;
            if (nowMs - m_RelativeCandidateSince >= kRelativeEnterMs) m_Mode = SmartMouseMode::Relative;
        }
        else
        {
            m_RelativeCandidateSince = 0;
            if (m_Mode == SmartMouseMode::Relative)
            {
                if (!m_RelativeMissingSince) m_RelativeMissingSince = nowMs;
                if (nowMs - m_RelativeMissingSince >= kRelativeReleaseMs)
                {
                    m_Mode = SmartMouseMode::Absolute;
                    m_RecenterSamples = 0;
                }
            }
            else
            {
                m_Mode = SmartMouseMode::Absolute;
            }
        }
        return m_Mode;
    }

    SmartMouseStatus HostSmartMouse::Sample(RECT display, const SmartMouseInput& input, uint64_t nowMs)
    {
        const auto observation = Observe(display, input, nowMs);
        SmartMouseStatus status{Update(observation, nowMs), observation.visibility};
        if (observation.visibility == SmartMouseVisibility::Visible && PtInRect(&display, observation.cursor))
        {
            status.x = static_cast<float>(observation.cursor.x - display.left) /
                std::max(1L, display.right - display.left - 1);
            status.y = static_cast<float>(observation.cursor.y - display.top) /
                std::max(1L, display.bottom - display.top - 1);
        }
        return status;
    }
}
