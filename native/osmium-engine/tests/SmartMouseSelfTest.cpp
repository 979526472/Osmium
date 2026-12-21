// Compile with HostSmartMouse.cpp and user32.lib. No live input or cursor clipping.
#include "HostSmartMouse.h"
#include <cassert>
#include <cstdio>

using namespace osmium;
using Clip = SmartMouseConfinement;
using Mode = SmartMouseMode;

int main()
{
    for (const RECT display : {RECT{0, 0, 1920, 1080}, RECT{-3840, 0, 0, 2160}})
    {
        const RECT virtualScreen{-3840, 0, 1920, 2160};
        const RECT inset{display.left + 16, 16, display.right - 16, display.bottom - 16};
        const RECT point{display.left + 100, 50, display.left + 101, 51};
        assert(HostSmartMouse::ClassifyClip(display, display, virtualScreen) == Clip::None);
        assert(HostSmartMouse::ClassifyClip(display, display, display) == Clip::None);
        assert(HostSmartMouse::ClassifyClip(display, display, inset) == Clip::Area);
        assert(HostSmartMouse::ClassifyClip(display, display, point) == Clip::Point);
        assert(HostSmartMouse::ClassifyClip(display, point, RECT{0, 0, 0, 0}) == Clip::None);

        HostSmartMouse mouse;
        SmartMouseObservation sample{};
        sample.display = display;
        sample.foreground = reinterpret_cast<HWND>(1);
        sample.visibility = SmartMouseVisibility::Visible;
        sample.confinement = HostSmartMouse::ClassifyClip(display, display, display);
        assert(mouse.Update(sample, 100) == Mode::Absolute);
        sample.confinement = Clip::Area;
        assert(mouse.Update(sample, 140) == Mode::Confined);
        sample.desktopUiActive = true;
        assert(mouse.Update(sample, 180) == Mode::Absolute);
        sample.desktopUiActive = false;
        sample.visibility = SmartMouseVisibility::Hidden;
        sample.confinement = Clip::Point;
        assert(mouse.Update(sample, 220) == Mode::Absolute);
        assert(mouse.Update(sample, 300) == Mode::Relative);
        sample.confinement = Clip::None;
        sample.visibility = SmartMouseVisibility::Visible;
        assert(mouse.Update(sample, 340) == Mode::Absolute);
        std::printf("%ldx%ld smart cursor: whole display, partial bounds, desktop UI and relative mode passed\n",
                    display.right - display.left, display.bottom - display.top);
    }
}
