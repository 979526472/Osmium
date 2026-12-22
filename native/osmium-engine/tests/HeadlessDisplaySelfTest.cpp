// Offline checks for Super Screen reconnects. No display configuration calls.
#include "HeadlessDisplay.h"
#include <cassert>

int main()
{
    using namespace osmium::display;

    assert(!IsForcedVirtual({}));
    DISPLAYCONFIG_PATH_INFO path{};
    path.targetInfo.statusFlags = DISPLAYCONFIG_TARGET_IN_USE | DISPLAYCONFIG_TARGET_FORCED_AVAILABILITY_SYSTEM;
    path.targetInfo.outputTechnology = DISPLAYCONFIG_OUTPUT_TECHNOLOGY_DISPLAYPORT_EXTERNAL;
    assert(!IsForcedVirtual({path}));
    for (auto technology : {DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INDIRECT_WIRED,
                            DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INDIRECT_VIRTUAL})
    {
        path.targetInfo.outputTechnology = technology;
        assert(IsForcedVirtual({path}));
        assert(!IsForcedVirtual({path, path}));
    }
    path.targetInfo.statusFlags = DISPLAYCONFIG_TARGET_IN_USE;
    assert(!IsForcedVirtual({path}));

    const LUID adapter{12, 3};
    path.targetInfo.adapterId = adapter;
    path.targetInfo.id = 256;
    path.targetInfo.targetAvailable = TRUE;
    assert(!HasReplacement({}, adapter, 256));
    assert(!HasReplacement({path}, adapter, 256));
    auto other = path;
    other.targetInfo.adapterId.HighPart++;
    assert(HasReplacement({path, other}, adapter, 256));
    other.targetInfo.targetAvailable = FALSE;
    assert(!HasReplacement({path, other}, adapter, 256));
    other.targetInfo.targetAvailable = TRUE;
    other.targetInfo.statusFlags |= DISPLAYCONFIG_TARGET_FORCED_AVAILABILITY_SYSTEM;
    assert(!HasReplacement({path, other}, adapter, 256));
}
