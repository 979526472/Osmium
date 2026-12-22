#pragma once

#include "OsmiumCommon.h"
#include "OsmiumNative.h"
#include <atomic>
#include <mutex>
#include <map>
#include <optional>
#include <string>
#include <thread>
#include <vector>

namespace osmium
{
    class DisplayRecovery;

    enum class HostDisplayBehavior : int32_t { Unchanged, Extend, Primary, Only };

    struct VirtualDisplayTopology
    {
        std::vector<DISPLAYCONFIG_PATH_INFO> paths;
        std::vector<DISPLAYCONFIG_MODE_INFO> modes;
    };

    class VirtualDisplayManager
    {
    public:
        static VirtualDisplayManager& Instance();
        static std::wstring PhysicalOutputId(const std::wstring& name);

        bool IsDriverInstalled(bool* outIsRunning = nullptr);
        bool IsDriverReady(uint32_t* outActiveCount = nullptr);
        bool EnsureDriverInstalled();
        bool UninstallDriver();

        bool PlugDisplay(
            int width,
            int height,
            int refreshHz,
            int physicalWidthMm,
            int physicalHeightMm,
            OsmiumVirtualDisplayInfo& outInfo);

        bool UnplugDisplay(uint32_t slotId, bool releaseOnFailure = true);
        void UnplugAll();
        bool GetDisplayPlacement(uint32_t slotId, OsmiumVirtualDisplayPlacement& placement);
        bool RestoreDisplayPlacement(uint32_t slotId, const OsmiumVirtualDisplayPlacement& placement);
        bool BeginHostDisplayBehavior(HostDisplayBehavior behavior, int width, int height, int refreshHz,
                                      OsmiumVirtualDisplayInfo& outInfo, DisplayRecovery* recovery = nullptr);
        bool ExclusiveModeMatches(const OsmiumVirtualDisplayInfo& info);
        bool TryExclusiveMode(int width, int height, int refreshHz, OsmiumVirtualDisplayInfo& info);
        bool IsExclusiveOutput(uint32_t slotId);
        int WatchMirroredDisplay(HANDLE pipe, HANDLE ready, HANDLE owner);
        bool EndHostDisplayBehavior(uint32_t slotId);

    private:
        VirtualDisplayManager() = default;
        ~VirtualDisplayManager();

        HANDLE OpenDeviceHandle();
        void EnsureHeartbeatStartedLocked();
        void StopHeartbeatThread();
        void HeartbeatLoop();

        struct DisplayTarget
        {
            LUID adapterId;
            UINT32 id;
            bool mirrored;
        };

        struct HostDisplayLease
        {
            uint32_t slotId;
            HostDisplayBehavior behavior;
            VirtualDisplayTopology before;
        };

        bool GetExclusiveSourceLocked(const OsmiumVirtualDisplayInfo& info, std::wstring& name);
        std::optional<DisplayTarget> GetTarget(uint32_t slotId);
        bool PlugDisplayLocked(int width, int height, int refreshHz, int physicalWidthMm, int physicalHeightMm,
                               OsmiumVirtualDisplayInfo& outInfo, DisplayRecovery* recovery = nullptr, bool exclusive = false);
        bool ActivateAndLocateDisplay(
            LUID adapterLuid,
            UINT targetId,
            int width,
            int height,
            int refreshHz,
            OsmiumVirtualDisplayInfo& outInfo);

        bool UnplugDisplayLocked(uint32_t slotId, bool releaseOnFailure);
        bool EndHostDisplayBehaviorLocked(uint32_t slotId);
        std::mutex m_TopologyMutex;
        std::mutex m_Mutex;
        std::map<uint32_t, DisplayTarget> m_ActiveSlots;
        std::optional<HostDisplayLease> m_HostDisplayLease;
        std::atomic<bool> m_HeartbeatStop{false};
        HANDLE m_HeartbeatWakeEvent = nullptr;
        std::thread m_HeartbeatThread;
    };
}
