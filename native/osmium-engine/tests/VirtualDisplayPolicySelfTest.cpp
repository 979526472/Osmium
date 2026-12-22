#include "VirtualDisplayPolicy.h"
#include <cassert>

int main()
{
    using namespace osmium::display;

    DEVMODEW desktop{};
    desktop.dmPelsWidth = 3200;
    desktop.dmPelsHeight = 2136;
    desktop.dmDisplayFrequency = 120;
    assert(MatchesMode(desktop, 3200, 2136, 120));
    assert(!MatchesMode(desktop, 3840, 2160, 120));
    assert(!MatchesMode(desktop, 3200, 2136, 60));
    assert(MatchesMode(desktop, 3200, 2136, 0));

    SuperScreenModeGuard guard;
    assert(!guard.Active(0));
    guard.Start(1000);
    assert(guard.Active(3500));
    assert(guard.Active(6999));
    assert(!guard.Active(7000));
    guard.Start(8000);
    for (int i = 0; i < 3; ++i)
    {
        assert(guard.Active(8500 + i * 500));
        guard.Attempted();
    }
    assert(!guard.Active(10000));
    guard.Start(11000);
    assert(guard.Active(11500));
}
