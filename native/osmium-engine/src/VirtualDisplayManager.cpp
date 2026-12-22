#include "VirtualDisplayManager.h"
#include "DisplayRecovery.h"
#include "HeadlessDisplay.h"
#include "DriverSetupHelper.h"
#include "HostCapture.h"
#include "OsmiumCommon.h"
#include "VideoStreamLimits.h"
#include "../../osmium-vdd/OsmiumVddShared.h"
#include "VirtualDisplayPolicy.h"

#include <setupapi.h>
#include <algorithm>
#include <cstring>
#include <limits>
#include <utility>
#include <vector>

#pragma comment(lib, "setupapi.lib")

namespace osmium
{
    namespace
    {
        // The bundled driver targets IddCx 1.4, introduced in Windows 10 1903.
        constexpr DWORD kVirtualDisplayMinimumBuild = 18362;
        constexpr uint32_t kMirrorLeaseMs = 9000;
        constexpr uint32_t kDisplayLeaseMs = 20000;

        bool LuidsEqual(LUID a, LUID b)
        {
            return a.LowPart == b.LowPart && a.HighPart == b.HighPart;
        }

        bool SharesSource(const DISPLAYCONFIG_PATH_INFO& first, const DISPLAYCONFIG_PATH_INFO& second)
        {
            return first.sourceInfo.id == second.sourceInfo.id &&
                LuidsEqual(first.sourceInfo.adapterId, second.sourceInfo.adapterId);
        }

        bool ReadTopology(UINT32 flags, VirtualDisplayTopology& topology)
        {
            for (int attempt = 0; attempt < 3; ++attempt)
            {
                UINT32 pathCount = 0, modeCount = 0;
                if (GetDisplayConfigBufferSizes(flags, &pathCount, &modeCount) != ERROR_SUCCESS)
                    return false;
                topology.paths.resize(pathCount);
                topology.modes.resize(modeCount);
                if (pathCount == 0)
                {
                    topology.modes.clear();
                    return true;
                }

                const LONG result = QueryDisplayConfig(
                    flags, &pathCount, topology.paths.data(), &modeCount, topology.modes.data(), nullptr);
                if (result == ERROR_INSUFFICIENT_BUFFER) continue;
                if (result != ERROR_SUCCESS) return false;
                topology.paths.resize(pathCount);
                topology.modes.resize(modeCount);
                return true;
            }
            return false;
        }

        bool MatchesTarget(const DISPLAYCONFIG_PATH_INFO& path, LUID adapterId, UINT32 id)
        {
            return path.targetInfo.id == id && LuidsEqual(path.targetInfo.adapterId, adapterId);
        }

        auto FindTarget(const VirtualDisplayTopology& topology, LUID adapterId, UINT32 id)
        {
            return std::find_if(topology.paths.begin(), topology.paths.end(),
                [&](const auto& path) { return MatchesTarget(path, adapterId, id); });
        }

        const DISPLAYCONFIG_SOURCE_MODE* SourceMode(const VirtualDisplayTopology& topology,
                                                    const DISPLAYCONFIG_PATH_INFO& path)
        {
            const UINT32 index = path.sourceInfo.modeInfoIdx;
            if (index >= topology.modes.size() ||
                topology.modes[index].infoType != DISPLAYCONFIG_MODE_INFO_TYPE_SOURCE)
                return nullptr;
            return &topology.modes[index].sourceMode;
        }

        POINTL RightmostPosition(const VirtualDisplayTopology& topology)
        {
            POINTL position{};
            for (const auto& path : topology.paths)
            {
                const auto* source = SourceMode(topology, path);
                if (!source) continue;
                const LONG right = source->position.x + static_cast<LONG>(source->width);
                if (right > position.x) position = {right, source->position.y};
            }
            return position;
        }

        LONG ApplyTopology(VirtualDisplayTopology& topology, UINT32 extraFlags = 0)
        {
            return SetDisplayConfig(
                static_cast<UINT32>(topology.paths.size()), topology.paths.data(),
                static_cast<UINT32>(topology.modes.size()), topology.modes.data(),
                SDC_APPLY | SDC_USE_SUPPLIED_DISPLAY_CONFIG | extraFlags);
        }

        UINT32 AddMode(VirtualDisplayTopology& topology, const DISPLAYCONFIG_MODE_INFO& mode)
        {
            const auto existing = std::find_if(topology.modes.begin(), topology.modes.end(), [&](const auto& other)
            {
                return mode.id == other.id && mode.infoType == other.infoType &&
                    LuidsEqual(mode.adapterId, other.adapterId);
            });
            if (existing != topology.modes.end())
                return static_cast<UINT32>(existing - topology.modes.begin());
            topology.modes.push_back(mode);
            return static_cast<UINT32>(topology.modes.size() - 1);
        }

        void AppendPath(VirtualDisplayTopology& topology, const VirtualDisplayTopology& from,
                        DISPLAYCONFIG_PATH_INFO path, std::optional<POINTL> position = std::nullopt)
        {
            if (path.sourceInfo.modeInfoIdx < from.modes.size())
            {
                auto mode = from.modes[path.sourceInfo.modeInfoIdx];
                if (position) mode.sourceMode.position = *position;
                path.sourceInfo.modeInfoIdx = AddMode(topology, mode);
            }
            if (path.targetInfo.modeInfoIdx < from.modes.size())
                path.targetInfo.modeInfoIdx = AddMode(topology, from.modes[path.targetInfo.modeInfoIdx]);
            topology.paths.push_back(path);
        }

        bool MatchesCurrentLayout(const VirtualDisplayTopology& expected)
        {
            VirtualDisplayTopology current;
            if (!ReadTopology(QDC_ONLY_ACTIVE_PATHS, current) || current.paths.size() != expected.paths.size())
                return false;
            return std::all_of(expected.paths.begin(), expected.paths.end(), [&](const auto& path)
            {
                const auto active = FindTarget(current, path.targetInfo.adapterId, path.targetInfo.id);
                if (active == current.paths.end() || !SharesSource(*active, path) ||
                    active->targetInfo.rotation != path.targetInfo.rotation ||
                    active->targetInfo.scaling != path.targetInfo.scaling)
                    return false;
                const auto& beforeRate = path.targetInfo.refreshRate;
                const auto& afterRate = active->targetInfo.refreshRate;
                if (beforeRate.Denominator && afterRate.Denominator &&
                    static_cast<uint64_t>(beforeRate.Numerator) * afterRate.Denominator !=
                        static_cast<uint64_t>(afterRate.Numerator) * beforeRate.Denominator)
                    return false;
                const auto* before = SourceMode(expected, path);
                const auto* after = SourceMode(current, *active);
                return before && after && before->width == after->width && before->height == after->height &&
                    before->position.x == after->position.x && before->position.y == after->position.y;
            });
        }

        bool RestoreTopology(VirtualDisplayTopology& topology)
        {
            if (topology.paths.empty() || MatchesCurrentLayout(topology)) return true;
            const LONG result = ApplyTopology(topology);
            if (result == ERROR_SUCCESS && MatchesCurrentLayout(topology)) return true;
            OSM_LOG_WARN("Could not restore the exact pre-stream display topology (result=%ld)", result);
            return ApplyTopology(topology, SDC_ALLOW_CHANGES) == ERROR_SUCCESS;
        }

        void RestoreWindowsTopology(const LUID* removedAdapter, UINT32 removedId)
        {
            VirtualDisplayTopology all;
            if (removedAdapter && (!ReadTopology(QDC_ALL_PATHS, all) ||
                !display::HasReplacement(all.paths, *removedAdapter, removedId)))
            {
                OSM_LOG_WARN("No connected display to restore; preserving the Windows fallback desktop");
                return;
            }
            const LONG result = SetDisplayConfig(0, nullptr, 0, nullptr, SDC_APPLY | SDC_USE_DATABASE_CURRENT);
            if (result != ERROR_SUCCESS) OSM_LOG_ERROR("Could not restore Windows display topology (result=%ld)", result);
        }

        bool PlacementFits(const VirtualDisplayTopology& topology, const DISPLAYCONFIG_PATH_INFO& display,
                           const DISPLAYCONFIG_SOURCE_MODE& mode, int64_t x, int64_t y)
        {
            const int64_t right = x + mode.width;
            const int64_t bottom = y + mode.height;
            if (x < (std::numeric_limits<LONG>::min)() || right > (std::numeric_limits<LONG>::max)() ||
                y < (std::numeric_limits<LONG>::min)() || bottom > (std::numeric_limits<LONG>::max)() ||
                (x == 0 && y == 0))
                return false;

            bool adjacent = false;
            for (const auto& path : topology.paths)
            {
                if (SharesSource(path, display)) continue;
                const auto* source = SourceMode(topology, path);
                if (!source) return false;
                const int64_t left = source->position.x, top = source->position.y;
                const int64_t otherRight = left + source->width, otherBottom = top + source->height;
                const bool overlapsX = x < otherRight && left < right;
                const bool overlapsY = y < otherBottom && top < bottom;
                if (overlapsX && overlapsY) return false;
                adjacent |= (overlapsY && (x == otherRight || right == left)) ||
                    (overlapsX && (y == otherBottom || bottom == top));
            }
            return adjacent;
        }

        bool QuerySourceGdiName(LUID adapterId, UINT32 sourceId, std::wstring& outName)
        {
            DISPLAYCONFIG_SOURCE_DEVICE_NAME srcName{};
            srcName.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
            srcName.header.size = sizeof(srcName);
            srcName.header.adapterId = adapterId;
            srcName.header.id = sourceId;
            if (DisplayConfigGetDeviceInfo(&srcName.header) != ERROR_SUCCESS)
            {
                return false;
            }
            outName = srcName.viewGdiDeviceName;
            return !outName.empty();
        }

        bool ReadDisplayInfo(const std::wstring& gdiName, int refreshHz, OsmiumVirtualDisplayInfo& outInfo)
        {
            std::vector<std::wstring> names;
            const auto displays = HostCapture::EnumerateDisplays(&names);
            const auto match = std::find(names.begin(), names.end(), gdiName);
            if (match == names.end()) return false;
            const auto& display = displays[match - names.begin()];
            if (display.width <= 0 || display.height <= 0) return false;

            char name[sizeof(outInfo.deviceName)]{};
            if (!WideCharToMultiByte(CP_UTF8, 0, gdiName.c_str(), -1, name, sizeof(name), nullptr, nullptr))
                return false;
            outInfo.displayIndex = display.index;
            outInfo.width = display.width;
            outInfo.height = display.height;
            outInfo.refreshRate = display.refreshRate > 0 ? display.refreshRate : refreshHz;
            outInfo.left = display.left;
            outInfo.top = display.top;
            CopyStringSafe(outInfo.deviceName, sizeof(outInfo.deviceName), name);
            return true;
        }

        bool FindActiveTargetGdiName(LUID adapterLuid, UINT targetId, std::wstring& outGdiName)
        {
            VirtualDisplayTopology topology;
            if (!ReadTopology(QDC_ONLY_ACTIVE_PATHS, topology)) return false;
            const auto path = FindTarget(topology, adapterLuid, targetId);
            if (path == topology.paths.end()) return false;
            if (std::any_of(topology.paths.begin(), topology.paths.end(),
                [&](const auto& other) { return &other != &*path && SharesSource(*path, other); }))
                return false;
            return QuerySourceGdiName(path->sourceInfo.adapterId, path->sourceInfo.id, outGdiName);
        }

        bool TryExtendWithTarget(LUID adapterLuid, UINT targetId, int width, int height, int refreshHz)
        {
            VirtualDisplayTopology all, active;
            if (!ReadTopology(QDC_ALL_PATHS, all) || !ReadTopology(QDC_ONLY_ACTIVE_PATHS, active))
                return false;
            const auto target = FindTarget(active, adapterLuid, targetId);
            if (target != active.paths.end())
            {
                if (std::none_of(active.paths.begin(), active.paths.end(),
                    [&](const auto& other) { return &other != &*target && SharesSource(*target, other); }))
                    return true;
                VirtualDisplayTopology reduced;
                for (const auto& path : active.paths)
                {
                    if (&path != &*target) AppendPath(reduced, active, path);
                }
                active = std::move(reduced);
            }

            const auto candidate = std::find_if(all.paths.begin(), all.paths.end(), [&](const auto& path)
            {
                return MatchesTarget(path, adapterLuid, targetId) && path.targetInfo.targetAvailable &&
                    std::none_of(active.paths.begin(), active.paths.end(),
                        [&](const auto& other) { return SharesSource(path, other); });
            });
            if (candidate == all.paths.end()) return false;

            DISPLAYCONFIG_PATH_INFO newPath = *candidate;
            newPath.flags = DISPLAYCONFIG_PATH_ACTIVE;
            newPath.targetInfo.modeInfoIdx = DISPLAYCONFIG_PATH_MODE_IDX_INVALID;
            newPath.targetInfo.refreshRate.Numerator = static_cast<UINT32>(refreshHz);
            newPath.targetInfo.refreshRate.Denominator = 1;
            newPath.targetInfo.scanLineOrdering = DISPLAYCONFIG_SCANLINE_ORDERING_PROGRESSIVE;
            newPath.targetInfo.rotation = DISPLAYCONFIG_ROTATION_IDENTITY;
            newPath.targetInfo.scaling = DISPLAYCONFIG_SCALING_IDENTITY;

            DISPLAYCONFIG_MODE_INFO newSrcMode{};
            newSrcMode.infoType = DISPLAYCONFIG_MODE_INFO_TYPE_SOURCE;
            newSrcMode.id = newPath.sourceInfo.id;
            newSrcMode.adapterId = newPath.sourceInfo.adapterId;
            newSrcMode.sourceMode.width = static_cast<UINT32>(width);
            newSrcMode.sourceMode.height = static_cast<UINT32>(height);
            newSrcMode.sourceMode.pixelFormat = DISPLAYCONFIG_PIXELFORMAT_32BPP;
            newSrcMode.sourceMode.position = RightmostPosition(active);

            newPath.sourceInfo.modeInfoIdx = AddMode(active, newSrcMode);
            active.paths.push_back(newPath);

            return ApplyTopology(active) == ERROR_SUCCESS;
        }

        void EnsureDisplayModeMatches(const std::wstring& gdiDeviceName, int width, int height, int refreshHz)
        {
            DEVMODEW cur{};
            cur.dmSize = sizeof(cur);
            if (!EnumDisplaySettingsExW(gdiDeviceName.c_str(), ENUM_CURRENT_SETTINGS, &cur, 0))
            {
                return;
            }

            if (display::MatchesMode(cur, width, height, refreshHz)) return;

            DEVMODEW desired = cur;
            desired.dmPelsWidth = static_cast<DWORD>(width);
            desired.dmPelsHeight = static_cast<DWORD>(height);
            desired.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT;
            if (refreshHz >= 30 && refreshHz <= video::kMaxStreamFps)
            {
                desired.dmDisplayFrequency = static_cast<DWORD>(refreshHz);
                desired.dmFields |= DM_DISPLAYFREQUENCY;
            }

            const LONG rc = ChangeDisplaySettingsExW(gdiDeviceName.c_str(), &desired, nullptr, 0, nullptr);
            if (rc != DISP_CHANGE_SUCCESSFUL)
            {
                OSM_LOG_WARN("ChangeDisplaySettingsExW(%ls, %dx%d@%d) returned %ld",
                             gdiDeviceName.c_str(), width, height, refreshHz, rc);
            }
        }
    }

    VirtualDisplayManager& VirtualDisplayManager::Instance()
    {
        static VirtualDisplayManager s_Instance;
        return s_Instance;
    }

    VirtualDisplayManager::~VirtualDisplayManager()
    {
        UnplugAll();
    }

    HANDLE VirtualDisplayManager::OpenDeviceHandle()
    {
        HDEVINFO devInfo = SetupDiGetClassDevsW(
            &GUID_DEVINTERFACE_OSMIUM_VDD,
            nullptr,
            nullptr,
            DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
        if (devInfo == INVALID_HANDLE_VALUE)
        {
            return INVALID_HANDLE_VALUE;
        }

        HANDLE result = INVALID_HANDLE_VALUE;
        SP_DEVICE_INTERFACE_DATA ifData{};
        ifData.cbSize = sizeof(ifData);
        if (SetupDiEnumDeviceInterfaces(devInfo, nullptr, &GUID_DEVINTERFACE_OSMIUM_VDD, 0, &ifData))
        {
            DWORD reqSize = 0;
            SetupDiGetDeviceInterfaceDetailW(devInfo, &ifData, nullptr, 0, &reqSize, nullptr);
            if (reqSize > 0)
            {
                std::vector<BYTE> buf(reqSize);
                auto* detail = reinterpret_cast<PSP_DEVICE_INTERFACE_DETAIL_DATA_W>(buf.data());
                detail->cbSize = sizeof(SP_DEVICE_INTERFACE_DETAIL_DATA_W);
                if (SetupDiGetDeviceInterfaceDetailW(devInfo, &ifData, detail, reqSize, nullptr, nullptr))
                {
                    result = CreateFileW(
                        detail->DevicePath,
                        GENERIC_READ | GENERIC_WRITE,
                        FILE_SHARE_READ | FILE_SHARE_WRITE,
                        nullptr,
                        OPEN_EXISTING,
                        FILE_ATTRIBUTE_NORMAL,
                        nullptr);
                }
            }
        }

        SetupDiDestroyDeviceInfoList(devInfo);
        return result;
    }

    bool VirtualDisplayManager::IsDriverInstalled(bool* outIsRunning)
    {
        return DriverSetupHelper::IsDeviceInstalled(OSMIUM_VDD_HARDWARE_ID, outIsRunning);
    }

    bool VirtualDisplayManager::IsDriverReady(uint32_t* outActiveCount)
    {
        if (outActiveCount) *outActiveCount = 0;
        if (!IsWindowsBuildAtLeast(kVirtualDisplayMinimumBuild)) return false;

        HANDLE hDev = OpenDeviceHandle();
        if (hDev == INVALID_HANDLE_VALUE)
        {
            return false;
        }

        OsmiumVddStatusResponse status{};
        DWORD bytesRet = 0;
        BOOL ok = DeviceIoControl(
            hDev,
            IOCTL_OSMIUM_VDD_QUERY_STATUS,
            nullptr, 0,
            &status, sizeof(status),
            &bytesRet,
            nullptr);
        CloseHandle(hDev);

        if (!ok || bytesRet < sizeof(status))
        {
            return false;
        }

        if (outActiveCount) *outActiveCount = status.activeCount;
        return status.adapterReady != 0;
    }

    bool VirtualDisplayManager::EnsureDriverInstalled()
    {
        if (!IsWindowsBuildAtLeast(kVirtualDisplayMinimumBuild)) return false;

        if (IsDriverReady())
        {
            return true;
        }

        if (!DriverSetupHelper::IsProcessElevated())
        {
            return DriverSetupHelper::RunElevatedSelfArgs(L"--install-vdd", 60000) && IsDriverReady();
        }

        const std::wstring baseDir = DriverSetupHelper::GetDriversBaseDir() + L"\\osmium_vdd";
        const std::wstring infPath = baseDir + L"\\" + OSMIUM_VDD_INF_NAME;
        const std::wstring catPath = baseDir + L"\\osmiumvdd.cat";

        if (!DriverSetupHelper::InstallRootDriver(infPath, OSMIUM_VDD_HARDWARE_ID, catPath))
        {
            OSM_LOG_ERROR("Failed to install OsmiumVdd driver from %ls", infPath.c_str());
            return false;
        }

        for (int attempt = 0; attempt < 40; ++attempt)
        {
            if (IsDriverReady())
            {
                OSM_LOG_INFO("OsmiumVdd driver installed and adapter ready");
                return true;
            }
            Sleep(150);
        }

        OSM_LOG_WARN("OsmiumVdd driver installed, but adapter did not report ready within timeout");
        return IsDriverReady();
    }

    bool VirtualDisplayManager::UninstallDriver()
    {
        UnplugAll();
        if (!DriverSetupHelper::IsProcessElevated())
        {
            return DriverSetupHelper::RunElevatedSelfArgs(L"--uninstall-vdd", 60000);
        }
        return DriverSetupHelper::UninstallRootDriver(OSMIUM_VDD_HARDWARE_ID, OSMIUM_VDD_INF_NAME);
    }

    void VirtualDisplayManager::EnsureHeartbeatStartedLocked()
    {
        if (m_HeartbeatThread.joinable())
        {
            return;
        }
        m_HeartbeatStop.store(false);
        m_HeartbeatWakeEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        m_HeartbeatThread = std::thread(&VirtualDisplayManager::HeartbeatLoop, this);
    }

    void VirtualDisplayManager::StopHeartbeatThread()
    {
        m_HeartbeatStop.store(true);
        HANDLE wake = nullptr;
        {
            std::lock_guard<std::mutex> lock(m_Mutex);
            wake = m_HeartbeatWakeEvent;
        }
        if (wake)
        {
            SetEvent(wake);
        }
        if (m_HeartbeatThread.joinable())
        {
            m_HeartbeatThread.join();
        }
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (m_HeartbeatWakeEvent)
        {
            CloseHandle(m_HeartbeatWakeEvent);
            m_HeartbeatWakeEvent = nullptr;
        }
    }

    void VirtualDisplayManager::HeartbeatLoop()
    {
        while (!m_HeartbeatStop.load())
        {
            uint32_t mask = 0;
            uint32_t mirrorMask = 0;
            HANDLE wake = nullptr;
            {
                std::lock_guard<std::mutex> lock(m_Mutex);
                for (const auto& slot : m_ActiveSlots)
                {
                    const uint32_t slotId = slot.first;
                    if (slotId < OSMIUM_VDD_MAX_MONITORS)
                    {
                        (slot.second.mirrored ? mirrorMask : mask) |= (1U << slotId);
                    }
                }
                wake = m_HeartbeatWakeEvent;
            }

            if (mask || mirrorMask)
            {
                HANDLE hDev = OpenDeviceHandle();
                if (hDev != INVALID_HANDLE_VALUE)
                {
                    const auto renew = [hDev](uint32_t slots, uint32_t lease)
                    {
                        if (!slots) return;
                        OsmiumVddHeartbeatRequest req{};
                        req.structSize = sizeof(req);
                        req.slotMask = slots;
                        req.leaseMs = lease;
                        DWORD bytesRet = 0;
                        if (!DeviceIoControl(hDev, IOCTL_OSMIUM_VDD_HEARTBEAT, &req, sizeof(req),
                                             nullptr, 0, &bytesRet, nullptr))
                            OSM_LOG_WARN("Virtual display lease renewal failed (error=%lu)", GetLastError());
                    };
                    renew(mirrorMask, kMirrorLeaseMs);
                    renew(mask, kDisplayLeaseMs);
                    CloseHandle(hDev);
                }
            }

            if (wake)
            {
                WaitForSingleObject(wake, 3000);
            }
            else
            {
                Sleep(3000);
            }
        }
    }

    bool VirtualDisplayManager::ActivateAndLocateDisplay(
        LUID adapterLuid,
        UINT targetId,
        int width,
        int height,
        int refreshHz,
        OsmiumVirtualDisplayInfo& outInfo)
    {
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

        bool triedExtend = false;
        uint64_t lastExtendAttemptMs = 0;
        const uint64_t startMs = NowMillis();

        while (NowMillis() - startMs < 6000ULL)
        {
            std::wstring gdiName;
            if (!FindActiveTargetGdiName(adapterLuid, targetId, gdiName))
            {
                const uint64_t nowMs = NowMillis();
                if (!triedExtend || (nowMs - lastExtendAttemptMs) >= 800ULL)
                {
                    triedExtend = true;
                    lastExtendAttemptMs = nowMs;
                    TryExtendWithTarget(adapterLuid, targetId, width, height, refreshHz);
                }
                Sleep(120);
                continue;
            }

            EnsureDisplayModeMatches(gdiName, width, height, refreshHz);
            if (ReadDisplayInfo(gdiName, refreshHz, outInfo) &&
                outInfo.width == width && outInfo.height == height && outInfo.refreshRate == refreshHz)
            {
                return true;
            }

            Sleep(120);
        }

        return false;
    }

    bool VirtualDisplayManager::PlugDisplay(
        int width,
        int height,
        int refreshHz,
        int physicalWidthMm,
        int physicalHeightMm,
        OsmiumVirtualDisplayInfo& outInfo)
    {
        std::lock_guard<std::mutex> topologyLock(m_TopologyMutex);
        if (m_HostDisplayLease && m_HostDisplayLease->behavior == HostDisplayBehavior::Only)
            return false;
        return PlugDisplayLocked(width, height, refreshHz, physicalWidthMm, physicalHeightMm, outInfo);
    }

    bool VirtualDisplayManager::PlugDisplayLocked(
        int width, int height, int refreshHz, int physicalWidthMm, int physicalHeightMm,
        OsmiumVirtualDisplayInfo& outInfo, DisplayRecovery* recovery, bool exclusive)
    {
        memset(&outInfo, 0, sizeof(outInfo));
        if (!IsWindowsBuildAtLeast(kVirtualDisplayMinimumBuild)) return false;

        width = std::clamp(width, 320, video::kMaxStreamWidth) & ~1;
        height = std::clamp(height, 320, video::kMaxStreamHeight) & ~1;
        refreshHz = std::clamp(refreshHz > 0 ? refreshHz : 60, 30, video::kMaxStreamFps);

        HANDLE hDev = OpenDeviceHandle();
        if (hDev == INVALID_HANDLE_VALUE)
        {
            OSM_LOG_ERROR("VirtualDisplayManager::PlugDisplay failed: OsmiumVdd device interface unavailable");
            return false;
        }

        OsmiumVddPlugRequest req{};
        req.structSize = sizeof(req);
        req.width = static_cast<uint32_t>(width);
        req.height = static_cast<uint32_t>(height);
        req.refreshHz = static_cast<uint32_t>(refreshHz);
        req.physicalWidthMm = physicalWidthMm > 0 ? static_cast<uint32_t>(physicalWidthMm) : 0U;
        req.physicalHeightMm = physicalHeightMm > 0 ? static_cast<uint32_t>(physicalHeightMm) : 0U;
        req.leaseMs = recovery ? kMirrorLeaseMs : kDisplayLeaseMs;

        OsmiumVddPlugResponse resp{};
        DWORD bytesRet = 0;
        BOOL ok = DeviceIoControl(
            hDev,
            IOCTL_OSMIUM_VDD_PLUG_MONITOR,
            &req, sizeof(req),
            &resp, sizeof(resp),
            &bytesRet,
            nullptr);
        DWORD err = GetLastError();
        CloseHandle(hDev);

        if (!ok || bytesRet < sizeof(resp))
        {
            OSM_LOG_ERROR("IOCTL_OSMIUM_VDD_PLUG_MONITOR failed (err=%lu)", err);
            return false;
        }

        LUID adapterLuid{};
        adapterLuid.LowPart = resp.adapterLuidLow;
        adapterLuid.HighPart = resp.adapterLuidHigh;
        if (recovery && !recovery->Arm({adapterLuid, resp.targetId, resp.slotId, exclusive}))
        {
            UnplugDisplayLocked(resp.slotId, true);
            return false;
        }
        {
            std::lock_guard<std::mutex> lock(m_Mutex);
            m_ActiveSlots.emplace(resp.slotId, DisplayTarget{adapterLuid, resp.targetId, recovery != nullptr});
            EnsureHeartbeatStartedLocked();
        }

        outInfo.slotId = resp.slotId;
        if (!ActivateAndLocateDisplay(adapterLuid, resp.targetId, width, height, refreshHz, outInfo))
        {
            OSM_LOG_ERROR("Virtual display slot %u arrived, but failed to activate/locate in Windows display topology",
                          resp.slotId);
            UnplugDisplayLocked(resp.slotId, true);
            return false;
        }

        OSM_LOG_INFO("Plugged virtual extended display slot=%u -> %s (index=%d, %dx%d@%dHz, pos=%d,%d)",
                     outInfo.slotId, outInfo.deviceName, outInfo.displayIndex,
                     outInfo.width, outInfo.height, outInfo.refreshRate,
                     outInfo.left, outInfo.top);
        return true;
    }

    bool VirtualDisplayManager::UnplugDisplay(uint32_t slotId, bool releaseOnFailure)
    {
        std::lock_guard<std::mutex> topologyLock(m_TopologyMutex);
        if (m_HostDisplayLease && m_HostDisplayLease->slotId == slotId)
            return EndHostDisplayBehaviorLocked(slotId);
        return UnplugDisplayLocked(slotId, releaseOnFailure);
    }

    bool VirtualDisplayManager::UnplugDisplayLocked(uint32_t slotId, bool releaseOnFailure)
    {
        HANDLE hDev = OpenDeviceHandle();
        bool ok = false;
        if (hDev != INVALID_HANDLE_VALUE)
        {
            OsmiumVddUnplugRequest req{};
            req.structSize = sizeof(req);
            req.slotId = slotId;
            DWORD bytesRet = 0;
            ok = DeviceIoControl(
                hDev,
                IOCTL_OSMIUM_VDD_UNPLUG_MONITOR,
                &req, sizeof(req),
                nullptr, 0,
                &bytesRet,
                nullptr) != FALSE;
            CloseHandle(hDev);
        }

        if (ok || releaseOnFailure)
        {
            bool shouldStopHeartbeat;
            {
                std::lock_guard<std::mutex> lock(m_Mutex);
                const auto slot = m_ActiveSlots.find(slotId);
                if (slot != m_ActiveSlots.end())
                {
                    if (m_HostDisplayLease)
                    {
                        auto& paths = m_HostDisplayLease->before.paths;
                        const auto& target = slot->second;
                        paths.erase(std::remove_if(paths.begin(), paths.end(), [&](const auto& path)
                        {
                            return MatchesTarget(path, target.adapterId, target.id);
                        }), paths.end());
                    }
                    m_ActiveSlots.erase(slot);
                }
                shouldStopHeartbeat = m_ActiveSlots.empty();
            }
            if (shouldStopHeartbeat) StopHeartbeatThread();
        }

        OSM_LOG_INFO("Unplugged virtual extended display slot=%u (ok=%d)", slotId, ok ? 1 : 0);
        return ok;
    }

    std::optional<VirtualDisplayManager::DisplayTarget> VirtualDisplayManager::GetTarget(uint32_t slotId)
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        const auto slot = m_ActiveSlots.find(slotId);
        if (slot == m_ActiveSlots.end()) return std::nullopt;
        return slot->second;
    }

    bool VirtualDisplayManager::GetDisplayPlacement(uint32_t slotId, OsmiumVirtualDisplayPlacement& placement)
    {
        std::lock_guard<std::mutex> topologyLock(m_TopologyMutex);
        const auto target = GetTarget(slotId);
        if (!target) return false;

        VirtualDisplayTopology current;
        const VirtualDisplayTopology* topology = nullptr;
        if (m_HostDisplayLease && m_HostDisplayLease->behavior != HostDisplayBehavior::Extend)
        {
            const auto& before = m_HostDisplayLease->before;
            if (FindTarget(before, target->adapterId, target->id) != before.paths.end())
                topology = &before;
        }
        if (!topology)
        {
            if (!ReadTopology(QDC_ONLY_ACTIVE_PATHS, current)) return false;
            topology = &current;
        }

        const auto path = FindTarget(*topology, target->adapterId, target->id);
        if (path == topology->paths.end()) return false;
        const auto* source = SourceMode(*topology, *path);
        if (!source) return false;
        placement = {source->position.x, source->position.y,
                     static_cast<int32_t>(source->width), static_cast<int32_t>(source->height)};
        return true;
    }

    bool VirtualDisplayManager::RestoreDisplayPlacement(uint32_t slotId, const OsmiumVirtualDisplayPlacement& placement)
    {
        if (placement.width <= 0 || placement.height <= 0) return false;
        std::lock_guard<std::mutex> topologyLock(m_TopologyMutex);
        const auto target = GetTarget(slotId);
        VirtualDisplayTopology topology;
        if (!target || !ReadTopology(QDC_ONLY_ACTIVE_PATHS, topology)) return false;
        const auto path = FindTarget(topology, target->adapterId, target->id);
        if (path == topology.paths.end() ||
            std::any_of(topology.paths.begin(), topology.paths.end(),
                [&](const auto& other) { return &other != &*path && SharesSource(*path, other); }))
            return false;
        const auto* source = SourceMode(topology, *path);
        if (!source) return false;

        const int64_t left = placement.left, top = placement.top;
        const int64_t rightAligned = left + placement.width - source->width;
        const int64_t bottomAligned = top + placement.height - source->height;
        const POINTL original = source->position;
        auto originalTopology = topology;
        auto& position = topology.modes[path->sourceInfo.modeInfoIdx].sourceMode.position;
        for (const auto& [x, y] : {std::pair{left, top}, std::pair{rightAligned, top},
                                  std::pair{left, bottomAligned}, std::pair{rightAligned, bottomAligned}})
        {
            if (x == original.x && y == original.y) return true;
            if (!PlacementFits(topology, *path, *source, x, y)) continue;
            position = {static_cast<LONG>(x), static_cast<LONG>(y)};
            if (ApplyTopology(topology) != ERROR_SUCCESS) continue;
            if (MatchesCurrentLayout(topology)) return true;
            RestoreTopology(originalTopology);
            return false;
        }
        return false;
    }

    int VirtualDisplayManager::WatchMirroredDisplay(HANDLE pipe, HANDLE ready, HANDLE owner)
    {
        const auto readSlots = [&]() -> std::optional<uint32_t>
        {
            HANDLE device = OpenDeviceHandle();
            if (device == INVALID_HANDLE_VALUE) return {};
            OsmiumVddStatusResponse status{};
            DWORD bytes = 0;
            const bool ok = DeviceIoControl(device, IOCTL_OSMIUM_VDD_QUERY_STATUS, nullptr, 0,
                                            &status, sizeof(status), &bytes, nullptr);
            CloseHandle(device);
            if (!ok || bytes != sizeof(status) || !status.adapterReady) return {};
            return status.activeSlotMask;
        };
        VirtualDisplayTopology original;
        const auto before = readSlots();
        if (!before || !ReadTopology(QDC_ONLY_ACTIVE_PATHS, original) || !SetEvent(ready))
            return 2;
        DisplayRecovery::Target target{};
        DWORD count = 0;
        if (!ReadFile(pipe, &target, sizeof(target), &count, nullptr) || count != sizeof(target)) return 0;
        if (target.slot == UINT32_MAX) return 0;
        if (target.exclusive && !*before && display::IsForcedVirtual(original.paths) &&
            MatchesTarget(original.paths.front(), target.adapter, target.id))
            original = {};
        if ((!target.exclusive && original.paths.empty()) ||
            target.slot >= OSMIUM_VDD_MAX_MONITORS || (*before & (1U << target.slot)) ||
            FindTarget(original, target.adapter, target.id) != original.paths.end()) return 3;
        DisplayRecovery::Target done{};
        if (ReadFile(pipe, &done, sizeof(done), &count, nullptr) &&
            count == sizeof(done) && done.slot == UINT32_MAX) return 0;
        if (WaitForSingleObject(owner, 5000) != WAIT_OBJECT_0) return 4;
        const bool exclusive = target.exclusive;
        if (exclusive) RestoreTopology(original);

        for (int attempt = 0; attempt < 20; ++attempt)
        {
            VirtualDisplayTopology current;
            const auto slots = readSlots();
            if (slots && !(*slots & (1U << target.slot))) return 0;
            if (slots && ReadTopology(QDC_ALL_PATHS, current) &&
                FindTarget(current, target.adapter, target.id) != current.paths.end())
            {
                if (!UnplugDisplayLocked(target.slot, true))
                {
                    Sleep(100);
                    continue;
                }
                Sleep(350);
                if (exclusive && !RestoreTopology(original))
                    RestoreWindowsTopology(&target.adapter, target.id);
                if (!original.paths.empty() && ReadTopology(QDC_ONLY_ACTIVE_PATHS, current) &&
                    current.paths.size() == original.paths.size() &&
                    std::all_of(original.paths.begin(), original.paths.end(), [&](const auto& path)
                    {
                        return FindTarget(current, path.targetInfo.adapterId, path.targetInfo.id) != current.paths.end();
                    }) && !MatchesCurrentLayout(original))
                {
                    ApplyTopology(original);
                }
                return 0;
            }
            Sleep(100);
        }
        return 6;
    }

    std::wstring VirtualDisplayManager::PhysicalOutputId(const std::wstring& name)
    {
        VirtualDisplayTopology topology;
        if (!ReadTopology(QDC_ONLY_ACTIVE_PATHS, topology)) return {};
        for (const auto& path : topology.paths)
        {
            std::wstring source;
            if (!QuerySourceGdiName(path.sourceInfo.adapterId, path.sourceInfo.id, source) || source != name)
                continue;
            if (std::any_of(topology.paths.begin(), topology.paths.end(),
                [&](const auto& other) { return &other != &path && SharesSource(path, other); }))
                return {};
            const auto technology = path.targetInfo.outputTechnology;
            if (technology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INDIRECT_WIRED ||
                technology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INDIRECT_VIRTUAL ||
                technology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_MIRACAST) return {};
            DISPLAYCONFIG_TARGET_DEVICE_NAME target{};
            target.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
            target.header.size = sizeof(target);
            target.header.adapterId = path.targetInfo.adapterId;
            target.header.id = path.targetInfo.id;
            if (DisplayConfigGetDeviceInfo(&target.header) == ERROR_SUCCESS)
                return target.monitorDevicePath;
        }
        return {};
    }

    bool VirtualDisplayManager::IsExclusiveOutput(uint32_t slotId)
    {
        const auto target = GetTarget(slotId);
        VirtualDisplayTopology current;
        return target && ReadTopology(QDC_ONLY_ACTIVE_PATHS, current) && current.paths.size() == 1 &&
               MatchesTarget(current.paths.front(), target->adapterId, target->id);
    }

    bool VirtualDisplayManager::GetExclusiveSourceLocked(const OsmiumVirtualDisplayInfo& info, std::wstring& name)
    {
        if (!m_HostDisplayLease || m_HostDisplayLease->behavior != HostDisplayBehavior::Only ||
            m_HostDisplayLease->slotId != info.slotId) return false;
        const auto target = GetTarget(info.slotId);
        VirtualDisplayTopology current;
        if (!target || !target->mirrored || !ReadTopology(QDC_ONLY_ACTIVE_PATHS, current) ||
            current.paths.size() != 1) return false;
        const auto& path = current.paths.front();
        if (!MatchesTarget(path, target->adapterId, target->id) || !path.targetInfo.targetAvailable ||
            (path.targetInfo.statusFlags & DISPLAYCONFIG_TARGET_FORCED_AVAILABILITY_SYSTEM) ||
            !QuerySourceGdiName(path.sourceInfo.adapterId, path.sourceInfo.id, name)) return false;
        return name == std::wstring(info.deviceName, info.deviceName + std::strlen(info.deviceName));
    }

    bool VirtualDisplayManager::ExclusiveModeMatches(const OsmiumVirtualDisplayInfo& info)
    {
        std::lock_guard lock(m_TopologyMutex);
        std::wstring name;
        DEVMODEW current{};
        current.dmSize = sizeof(current);
        return GetExclusiveSourceLocked(info, name) &&
            EnumDisplaySettingsExW(name.c_str(), ENUM_CURRENT_SETTINGS, &current, 0) &&
            display::MatchesMode(current, info.width, info.height, info.refreshRate);
    }

    bool VirtualDisplayManager::TryExclusiveMode(int width, int height, int refreshHz, OsmiumVirtualDisplayInfo& info)
    {
        std::lock_guard lock(m_TopologyMutex);
        std::wstring name;
        if (!GetExclusiveSourceLocked(info, name)) return false;

        DEVMODEW mode{};
        mode.dmSize = sizeof(mode);
        for (DWORD i = 0; EnumDisplaySettingsExW(name.c_str(), i, &mode, 0); ++i)
        {
            if (!display::MatchesMode(mode, width, height, refreshHz)) continue;
            if (!GetExclusiveSourceLocked(info, name)) return false;
            EnsureDisplayModeMatches(name, width, height, refreshHz);
            auto applied = info;
            if (!ReadDisplayInfo(name, 0, applied) || applied.width != width || applied.height != height ||
                applied.refreshRate != refreshHz || !IsExclusiveOutput(info.slotId)) return false;
            info = applied;
            return true;
        }
        return false;
    }

    bool VirtualDisplayManager::BeginHostDisplayBehavior(
        HostDisplayBehavior behavior, int width, int height, int refreshHz, OsmiumVirtualDisplayInfo& outInfo,
        DisplayRecovery* recovery)
    {
        if (behavior != HostDisplayBehavior::Extend && behavior != HostDisplayBehavior::Primary &&
            behavior != HostDisplayBehavior::Only)
            return false;
        std::lock_guard<std::mutex> topologyLock(m_TopologyMutex);
        if (m_HostDisplayLease) return false;
        if (recovery && behavior == HostDisplayBehavior::Only)
        {
            uint32_t active = 0;
            if (!IsDriverReady(&active) || active != 0) return false;
        }

        VirtualDisplayTopology before;
        if (!ReadTopology(QDC_ONLY_ACTIVE_PATHS, before)) return false;
        if (recovery && before.paths.empty() && behavior != HostDisplayBehavior::Only) return false;
        if (width <= 0 || height <= 0)
        {
            for (const auto& path : before.paths)
            {
                const auto* source = SourceMode(before, path);
                if (source && source->position.x == 0 && source->position.y == 0)
                {
                    width = static_cast<int>(source->width);
                    height = static_cast<int>(source->height);
                    break;
                }
            }
        }

        if (!PlugDisplayLocked(width > 0 ? width : 1920, height > 0 ? height : 1080,
                               refreshHz, 0, 0, outInfo, recovery, behavior == HostDisplayBehavior::Only))
        {
            RestoreTopology(before);
            return false;
        }
        const auto target = GetTarget(outInfo.slotId);
        if (recovery && behavior == HostDisplayBehavior::Only && target && display::IsForcedVirtual(before.paths) &&
            MatchesTarget(before.paths.front(), target->adapterId, target->id))
            before = {};
        m_HostDisplayLease.emplace(HostDisplayLease{outInfo.slotId, behavior, std::move(before)});
        const auto& original = m_HostDisplayLease->before;
        VirtualDisplayTopology active;
        bool applied = false;
        if (target && ReadTopology(QDC_ONLY_ACTIVE_PATHS, active))
        {
            const auto path = FindTarget(active, target->adapterId, target->id);
            if (path != active.paths.end() && SourceMode(active, *path) &&
                std::none_of(original.paths.begin(), original.paths.end(),
                    [&](const auto& other) { return SharesSource(*path, other); }))
            {
                VirtualDisplayTopology desired;
                const POINTL append = RightmostPosition(original);
                if (behavior != HostDisplayBehavior::Only) desired = original;
                AppendPath(desired, active, *path, behavior == HostDisplayBehavior::Only ? POINTL{} : append);
                if (behavior == HostDisplayBehavior::Primary)
                {
                    for (auto& mode : desired.modes)
                    {
                        if (mode.infoType != DISPLAYCONFIG_MODE_INFO_TYPE_SOURCE) continue;
                        mode.sourceMode.position.x -= append.x;
                        mode.sourceMode.position.y -= append.y;
                    }
                    std::rotate(desired.paths.begin(), desired.paths.end() - 1, desired.paths.end());
                }
                const LONG result = MatchesCurrentLayout(desired) ? ERROR_SUCCESS : ApplyTopology(desired);
                if (result == ERROR_SUCCESS)
                {
                    std::wstring name;
                    for (int attempt = 0; attempt < 8; ++attempt)
                    {
                        if (MatchesCurrentLayout(desired) &&
                            QuerySourceGdiName(path->sourceInfo.adapterId, path->sourceInfo.id, name) &&
                            ReadDisplayInfo(name, outInfo.refreshRate, outInfo))
                        {
                            applied = true;
                            break;
                        }
                        Sleep(120);
                    }
                }
                if (!applied) OSM_LOG_ERROR("Could not apply host display behavior (result=%ld)", result);
            }
        }

        if (!applied) EndHostDisplayBehaviorLocked(outInfo.slotId);
        return applied;
    }

    bool VirtualDisplayManager::EndHostDisplayBehavior(uint32_t slotId)
    {
        std::lock_guard<std::mutex> topologyLock(m_TopologyMutex);
        return EndHostDisplayBehaviorLocked(slotId);
    }

    bool VirtualDisplayManager::EndHostDisplayBehaviorLocked(uint32_t slotId)
    {
        if (!m_HostDisplayLease || m_HostDisplayLease->slotId != slotId) return false;
        VirtualDisplayTopology restore;
        const auto leased = GetTarget(slotId);
        const bool exclusive = m_HostDisplayLease->behavior == HostDisplayBehavior::Only;
        const auto& before = m_HostDisplayLease->before;
        for (const auto& path : before.paths) AppendPath(restore, before, path);

        VirtualDisplayTopology active;
        if (ReadTopology(QDC_ONLY_ACTIVE_PATHS, active))
        {
            if (leased && leased->mirrored && !exclusive)
            {
                const bool sameOutputs = active.paths.size() == before.paths.size() + 1 &&
                    FindTarget(active, leased->adapterId, leased->id) != active.paths.end() &&
                    std::all_of(before.paths.begin(), before.paths.end(), [&](const auto& path)
                    {
                        return FindTarget(active, path.targetInfo.adapterId, path.targetInfo.id) != active.paths.end();
                    });
                if (!sameOutputs)
                {
                    m_HostDisplayLease.reset();
                    return UnplugDisplayLocked(slotId, true);
                }
            }
            std::lock_guard<std::mutex> lock(m_Mutex);
            for (const auto& [id, target] : m_ActiveSlots)
            {
                if (id == slotId || FindTarget(restore, target.adapterId, target.id) != restore.paths.end()) continue;
                const auto path = FindTarget(active, target.adapterId, target.id);
                if (path != active.paths.end() && SourceMode(active, *path) &&
                    std::none_of(restore.paths.begin(), restore.paths.end(),
                        [&](const auto& other) { return SharesSource(*path, other); }))
                    AppendPath(restore, active, *path, RightmostPosition(restore));
            }
        }

        m_HostDisplayLease.reset();
        const bool restored = RestoreTopology(restore);
        const bool unplugged = UnplugDisplayLocked(slotId, true);
        if (restored && (restore.paths.empty() || MatchesCurrentLayout(restore))) return unplugged;
        if (RestoreTopology(restore)) return unplugged;

        RestoreWindowsTopology(exclusive && unplugged && leased ? &leased->adapterId : nullptr, leased ? leased->id : 0);
        return false;
    }

    void VirtualDisplayManager::UnplugAll()
    {
        std::lock_guard<std::mutex> topologyLock(m_TopologyMutex);
        if (m_HostDisplayLease) EndHostDisplayBehaviorLocked(m_HostDisplayLease->slotId);
        std::vector<uint32_t> slots;
        {
            std::lock_guard<std::mutex> lock(m_Mutex);
            for (const auto& slot : m_ActiveSlots) slots.push_back(slot.first);
        }
        for (uint32_t slotId : slots) UnplugDisplayLocked(slotId, true);
    }
}
