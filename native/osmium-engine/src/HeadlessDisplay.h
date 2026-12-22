#pragma once

#include "OsmiumCommon.h"
#include <algorithm>
#include <vector>

namespace osmium::display
{
    // Windows can keep the last indirect target as a synthetic desktop even
    // after the driver reports that all its monitors have been unplugged.
    inline bool IsForcedVirtual(const std::vector<DISPLAYCONFIG_PATH_INFO>& paths)
    {
        if (paths.size() != 1) return false;
        const auto& target = paths.front().targetInfo;
        return (target.outputTechnology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INDIRECT_WIRED ||
                target.outputTechnology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INDIRECT_VIRTUAL) &&
               (target.statusFlags & DISPLAYCONFIG_TARGET_FORCED_AVAILABILITY_SYSTEM) != 0;
    }

    // Unplug is asynchronous. Windows may still enumerate the retiring target,
    // or may already have assigned it a system-forced desktop.
    inline bool HasReplacement(const std::vector<DISPLAYCONFIG_PATH_INFO>& paths, LUID adapter, UINT32 id)
    {
        return std::any_of(paths.begin(), paths.end(), [&](const auto& path)
        {
            const auto& target = path.targetInfo;
            return target.targetAvailable && !(target.statusFlags & DISPLAYCONFIG_TARGET_FORCED_AVAILABILITY_SYSTEM) &&
                   (target.id != id || target.adapterId.LowPart != adapter.LowPart ||
                    target.adapterId.HighPart != adapter.HighPart);
        });
    }
}
