#define WIN32_NO_STATUS
#include <windows.h>
#undef WIN32_NO_STATUS
#include <ntstatus.h>
#include <bugcodes.h>
#include <wudfwdm.h>
#include <wdf.h>
#include <iddcx.h>
#include <avrt.h>
#include <d3d10.h>
#include <dxgi1_5.h>
#include <d3d11_4.h>
#include <wrl.h>

#include <algorithm>
#include <atomic>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include "OsmiumVddShared.h"
#include "../osmium-engine/include/VideoStreamLimits.h"

using Microsoft::WRL::ComPtr;

namespace
{
    constexpr uint32_t kMinWidth = 320;
    constexpr uint32_t kMaxWidth = osmium::video::kMaxStreamWidth;
    constexpr uint32_t kMinHeight = 320;
    constexpr uint32_t kMaxHeight = osmium::video::kMaxStreamHeight;
    constexpr uint32_t kMinRefreshHz = 30;
    constexpr uint32_t kMaxRefreshHz = osmium::video::kMaxStreamFps;
    constexpr uint32_t kDefaultLeaseMs = 20000;
    constexpr uint32_t kMinLeaseMs = 5000;
    constexpr uint32_t kMaxLeaseMs = 120000;

    struct Direct3DDevice
    {
        LUID AdapterLuid{};
        ComPtr<IDXGIFactory5> Factory;
        ComPtr<IDXGIAdapter1> Adapter;
        ComPtr<ID3D11Device> Device;
        ComPtr<ID3D11DeviceContext> Context;
        bool IsWarp = false;

        explicit Direct3DDevice(LUID luid) : AdapterLuid(luid) {}

        ~Direct3DDevice()
        {
            if (Context)
            {
                Context->ClearState();
                Context->Flush();
            }
        }

        HRESULT Init()
        {
            HRESULT hr = CreateDXGIFactory2(0, IID_PPV_ARGS(&Factory));
            if (FAILED(hr))
            {
                return hr;
            }

            hr = Factory->EnumAdapterByLuid(AdapterLuid, IID_PPV_ARGS(&Adapter));
            if (FAILED(hr))
            {
                hr = Factory->EnumAdapters1(0, &Adapter);
                if (FAILED(hr))
                {
                    return hr;
                }
            }

            const D3D_FEATURE_LEVEL featureLevels[] = {
                D3D_FEATURE_LEVEL_11_1,
                D3D_FEATURE_LEVEL_11_0,
                D3D_FEATURE_LEVEL_10_1,
                D3D_FEATURE_LEVEL_10_0
            };

            hr = D3D11CreateDevice(
                Adapter.Get(),
                D3D_DRIVER_TYPE_UNKNOWN,
                nullptr,
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                featureLevels,
                ARRAYSIZE(featureLevels),
                D3D11_SDK_VERSION,
                &Device,
                nullptr,
                &Context);
            if (FAILED(hr))
            {
                IsWarp = true;
                hr = D3D11CreateDevice(
                    nullptr,
                    D3D_DRIVER_TYPE_WARP,
                    nullptr,
                    D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                    featureLevels,
                    ARRAYSIZE(featureLevels),
                    D3D11_SDK_VERSION,
                    &Device,
                    nullptr,
                    &Context);
            }
            else
            {
                ComPtr<ID3D10Multithread> multithread;
                if (SUCCEEDED(Device.As(&multithread)) && multithread)
                {
                    multithread->SetMultithreadProtected(TRUE);
                }
            }
            return hr;
        }
    };

    struct Direct3DDeviceCache
    {
        struct Entry
        {
            LUID adapterLuid{};
            std::shared_ptr<Direct3DDevice> device;
        };

        std::mutex mutex;
        std::vector<Entry> entries;

        static bool LuidsEqual(const LUID& a, const LUID& b)
        {
            return a.LowPart == b.LowPart && a.HighPart == b.HighPart;
        }

        std::shared_ptr<Direct3DDevice> GetOrCreateDirect3DDevice(LUID renderAdapterLuid)
        {
            std::lock_guard<std::mutex> lock(mutex);
            for (auto it = entries.begin(); it != entries.end();)
            {
                if (!LuidsEqual(it->adapterLuid, renderAdapterLuid))
                {
                    ++it;
                    continue;
                }
                const auto& cached = it->device;
                if (cached && cached->Device && !cached->IsWarp &&
                    cached->Device->GetDeviceRemovedReason() == S_OK)
                {
                    return cached;
                }
                it = entries.erase(it);
            }

            auto device = std::make_shared<Direct3DDevice>(renderAdapterLuid);
            if (FAILED(device->Init()))
            {
                return nullptr;
            }
            if (!device->IsWarp)
            {
                entries.push_back({renderAdapterLuid, device});
            }
            return device;
        }

        void InvalidateDirect3DDevice(const std::shared_ptr<Direct3DDevice>& failedDevice)
        {
            if (!failedDevice) return;
            std::lock_guard<std::mutex> lock(mutex);
            entries.erase(std::remove_if(entries.begin(), entries.end(),
                [&](const Entry& entry) { return entry.device == failedDevice; }), entries.end());
        }

        void Clear()
        {
            std::vector<Entry> removed;
            {
                std::lock_guard<std::mutex> lock(mutex);
                removed.swap(entries);
            }
        }
    };

    class SwapChainProcessor
    {
    public:
        SwapChainProcessor(IDDCX_SWAPCHAIN hSwapChain, std::shared_ptr<Direct3DDevice> device, HANDLE hNewFrameEvent,
                           std::shared_ptr<Direct3DDeviceCache> deviceCache)
            : m_hSwapChain(hSwapChain)
            , m_Device(std::move(device))
            , m_DeviceCache(std::move(deviceCache))
            , m_hAvailableBufferEvent(hNewFrameEvent)
        {
            m_hTerminateEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            m_Thread = std::thread(&SwapChainProcessor::Run, this);
        }

        ~SwapChainProcessor()
        {
            if (m_hTerminateEvent)
            {
                SetEvent(m_hTerminateEvent);
            }
            if (m_Thread.joinable())
            {
                m_Thread.join();
            }
            if (m_hTerminateEvent)
            {
                CloseHandle(m_hTerminateEvent);
                m_hTerminateEvent = nullptr;
            }
            if (m_hSwapChain)
            {
                WdfObjectDelete(m_hSwapChain);
                m_hSwapChain = nullptr;
            }
        }

    private:
        void Run()
        {
            DWORD avTask = 0;
            HANDLE avHandle = AvSetMmThreadCharacteristicsW(L"Distribution", &avTask);

            RunCore();

            if (avHandle)
            {
                AvRevertMmThreadCharacteristics(avHandle);
            }
        }

        void InvalidateIfRemoved()
        {
            if (m_Device && m_Device->Device && m_DeviceCache &&
                m_Device->Device->GetDeviceRemovedReason() != S_OK)
            {
                m_DeviceCache->InvalidateDirect3DDevice(m_Device);
            }
        }

        void RunCore()
        {
            if (!m_Device || !m_Device->Device)
            {
                return;
            }
            if (m_Device->Device->GetDeviceRemovedReason() != S_OK)
            {
                InvalidateIfRemoved();
                return;
            }

            ComPtr<IDXGIDevice> dxgiDevice;
            if (FAILED(m_Device->Device.As(&dxgiDevice)))
            {
                return;
            }

            IDARG_IN_SWAPCHAINSETDEVICE setDevice{};
            setDevice.pDevice = dxgiDevice.Get();
            if (FAILED(IddCxSwapChainSetDevice(m_hSwapChain, &setDevice)))
            {
                if (m_DeviceCache)
                {
                    m_DeviceCache->InvalidateDirect3DDevice(m_Device);
                }
                return;
            }

            HANDLE waitHandles[2] = {m_hAvailableBufferEvent, m_hTerminateEvent};

            for (;;)
            {
                IDARG_OUT_RELEASEANDACQUIREBUFFER buffer{};
                HRESULT hr = IddCxSwapChainReleaseAndAcquireBuffer(m_hSwapChain, &buffer);

                if (hr == E_PENDING)
                {
                    DWORD waitResult = WaitForMultipleObjects(2, waitHandles, FALSE, 100);
                    if (waitResult == WAIT_OBJECT_0)
                    {
                        continue;
                    }
                    if (waitResult == WAIT_TIMEOUT)
                    {
                        continue;
                    }
                    break;
                }
                else if (SUCCEEDED(hr))
                {
                    if (buffer.MetaData.pSurface)
                    {
                        buffer.MetaData.pSurface->Release();
                        buffer.MetaData.pSurface = nullptr;
                    }
                    hr = IddCxSwapChainFinishedProcessingFrame(m_hSwapChain);
                    if (FAILED(hr))
                    {
                        InvalidateIfRemoved();
                        break;
                    }
                }
                else
                {
                    InvalidateIfRemoved();
                    break;
                }
            }
            InvalidateIfRemoved();
        }

        IDDCX_SWAPCHAIN m_hSwapChain = nullptr;
        std::shared_ptr<Direct3DDevice> m_Device;
        std::shared_ptr<Direct3DDeviceCache> m_DeviceCache;
        HANDLE m_hAvailableBufferEvent = nullptr;
        HANDLE m_hTerminateEvent = nullptr;
        std::thread m_Thread;
    };

    struct MonitorModeSpec
    {
        uint32_t width = 1920;
        uint32_t height = 1080;
        uint32_t refreshHz = 60;
        uint32_t physicalWidthMm = 220;
        uint32_t physicalHeightMm = 138;
    };

    void FillVideoSignalInfo(
        DISPLAYCONFIG_VIDEO_SIGNAL_INFO& info,
        uint32_t width,
        uint32_t height,
        uint32_t refreshHz,
        uint32_t vsyncDivider)
    {
        RtlZeroMemory(&info, sizeof(info));
        info.pixelRate = static_cast<UINT64>(width) * static_cast<UINT64>(height) * static_cast<UINT64>(refreshHz);
        info.hSyncFreq.Numerator = refreshHz * height;
        info.hSyncFreq.Denominator = 1;
        info.vSyncFreq.Numerator = refreshHz;
        info.vSyncFreq.Denominator = 1;
        info.activeSize.cx = width;
        info.activeSize.cy = height;
        info.totalSize.cx = width;
        info.totalSize.cy = height;
        info.AdditionalSignalInfo.videoStandard = 255;
        info.AdditionalSignalInfo.vSyncFreqDivider = vsyncDivider;
        info.scanLineOrdering = DISPLAYCONFIG_SCANLINE_ORDERING_PROGRESSIVE;
    }

    IDDCX_MONITOR_MODE CreateMonitorMode(uint32_t width, uint32_t height, uint32_t refreshHz, IDDCX_MONITOR_MODE_ORIGIN origin)
    {
        IDDCX_MONITOR_MODE mode{};
        mode.Size = sizeof(mode);
        mode.Origin = origin;
        FillVideoSignalInfo(mode.MonitorVideoSignalInfo, width, height, refreshHz, 0);
        return mode;
    }

    IDDCX_TARGET_MODE CreateTargetMode(uint32_t width, uint32_t height, uint32_t refreshHz)
    {
        IDDCX_TARGET_MODE mode{};
        mode.Size = sizeof(mode);
        FillVideoSignalInfo(mode.TargetVideoSignalInfo.targetVideoSignalInfo, width, height, refreshHz, 1);
        mode.RequiredBandwidth = static_cast<UINT64>(width) * static_cast<UINT64>(height) * static_cast<UINT64>(refreshHz);
        return mode;
    }

    enum class SlotState : uint8_t
    {
        Empty = 0,
        Plugging = 1,
        Plugged = 2,
        Unplugging = 3
    };

    struct MonitorSlot
    {
        SlotState state = SlotState::Empty;
        IDDCX_MONITOR monitor = nullptr;
        LUID osAdapterLuid{};
        UINT osTargetId = 0;
        MonitorModeSpec spec{};
        uint64_t leaseExpiryTick = 0;
        uint32_t generation = 0;
    };

    struct MonitorContext
    {
        uint32_t slotId = 0;
        MonitorModeSpec spec{};
        std::mutex swapChainMutex;
        std::shared_ptr<Direct3DDeviceCache> deviceCache;
        std::unique_ptr<SwapChainProcessor> swapChainProcessor;

        void AssignSwapChain(IDDCX_SWAPCHAIN swapChain, LUID renderAdapterLuid, HANDLE hNewFrameEvent)
        {
            std::lock_guard<std::mutex> lock(swapChainMutex);
            swapChainProcessor.reset();

            auto device = deviceCache ? deviceCache->GetOrCreateDirect3DDevice(renderAdapterLuid) : nullptr;
            if (!device || !device->Device)
            {
                WdfObjectDelete(swapChain);
                return;
            }
            swapChainProcessor = std::make_unique<SwapChainProcessor>(
                swapChain, std::move(device), hNewFrameEvent, deviceCache);
        }

        void UnassignSwapChain()
        {
            std::lock_guard<std::mutex> lock(swapChainMutex);
            swapChainProcessor.reset();
        }
    };

    struct MonitorContextWrapper
    {
        MonitorContext* pContext = nullptr;

        void Cleanup()
        {
            delete pContext;
            pContext = nullptr;
        }
    };

    struct DeviceContext
    {
        WDFDEVICE wdfDevice = nullptr;
        IDDCX_ADAPTER adapter = nullptr;
        std::atomic<bool> adapterReady{false};
        std::atomic<bool> shuttingDown{false};

        std::mutex slotMutex;
        MonitorSlot slots[OSMIUM_VDD_MAX_MONITORS]{};
        std::shared_ptr<Direct3DDeviceCache> direct3DDeviceCache = std::make_shared<Direct3DDeviceCache>();

        ~DeviceContext()
        {
            ClearDirect3DDeviceCache();
        }

        std::shared_ptr<Direct3DDevice> GetOrCreateDirect3DDevice(LUID renderAdapterLuid)
        {
            return direct3DDeviceCache ? direct3DDeviceCache->GetOrCreateDirect3DDevice(renderAdapterLuid) : nullptr;
        }

        void InvalidateDirect3DDevice(const std::shared_ptr<Direct3DDevice>& failedDevice)
        {
            if (direct3DDeviceCache)
            {
                direct3DDeviceCache->InvalidateDirect3DDevice(failedDevice);
            }
        }

        void ClearDirect3DDeviceCache()
        {
            if (direct3DDeviceCache)
            {
                direct3DDeviceCache->Clear();
            }
        }

        HANDLE watchdogStopEvent = nullptr;
        std::thread watchdogThread;

        void StartWatchdog()
        {
            if (watchdogThread.joinable()) return;
            watchdogStopEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            watchdogThread = std::thread(&DeviceContext::WatchdogLoop, this);
        }

        void StopWatchdog()
        {
            if (watchdogStopEvent)
            {
                SetEvent(watchdogStopEvent);
            }
            if (watchdogThread.joinable())
            {
                watchdogThread.join();
            }
            if (watchdogStopEvent)
            {
                CloseHandle(watchdogStopEvent);
                watchdogStopEvent = nullptr;
            }
        }

        bool UnplugSlot(uint32_t slotId)
        {
            if (slotId >= OSMIUM_VDD_MAX_MONITORS) return false;
            IDDCX_MONITOR monToDepart = nullptr;
            {
                std::lock_guard<std::mutex> lock(slotMutex);
                auto& slot = slots[slotId];
                if (slot.state != SlotState::Plugged || !slot.monitor)
                {
                    return false;
                }
                slot.state = SlotState::Unplugging;
                monToDepart = slot.monitor;
                slot.monitor = nullptr;
            }

            IddCxMonitorDeparture(monToDepart);

            {
                std::lock_guard<std::mutex> lock(slotMutex);
                auto& slot = slots[slotId];
                slot.state = SlotState::Empty;
                slot.osAdapterLuid = {};
                slot.osTargetId = 0;
                slot.leaseExpiryTick = 0;
            }
            return true;
        }

        void UnplugAll()
        {
            for (uint32_t i = 0; i < OSMIUM_VDD_MAX_MONITORS; ++i)
            {
                UnplugSlot(i);
            }
        }

        void WatchdogLoop()
        {
            while (watchdogStopEvent && WaitForSingleObject(watchdogStopEvent, 2000) == WAIT_TIMEOUT)
            {
                const uint64_t now = GetTickCount64();
                std::vector<uint32_t> expiredSlots;
                {
                    std::lock_guard<std::mutex> lock(slotMutex);
                    for (uint32_t i = 0; i < OSMIUM_VDD_MAX_MONITORS; ++i)
                    {
                        const auto& slot = slots[i];
                        if (slot.state == SlotState::Plugged &&
                            slot.leaseExpiryTick != 0 &&
                            now >= slot.leaseExpiryTick)
                        {
                            expiredSlots.push_back(i);
                        }
                    }
                }
                for (uint32_t slotId : expiredSlots)
                {
                    UnplugSlot(slotId);
                }
            }
        }
    };

    struct DeviceContextWrapper
    {
        DeviceContext* pContext = nullptr;

        void Cleanup()
        {
            if (pContext)
            {
                pContext->shuttingDown.store(true);
                pContext->StopWatchdog();
                pContext->UnplugAll();
                pContext->ClearDirect3DDeviceCache();
                delete pContext;
                pContext = nullptr;
            }
        }
    };

    struct AdapterContextWrapper
    {
        DeviceContext* pDeviceContext = nullptr;
    };
}

WDF_DECLARE_CONTEXT_TYPE_WITH_NAME(DeviceContextWrapper, OsmiumVddGetDeviceContext)
WDF_DECLARE_CONTEXT_TYPE_WITH_NAME(AdapterContextWrapper, OsmiumVddGetAdapterContext)
WDF_DECLARE_CONTEXT_TYPE_WITH_NAME(MonitorContextWrapper, OsmiumVddGetMonitorContext)

namespace
{
    EVT_WDF_DRIVER_DEVICE_ADD OsmiumVddDeviceAdd;
    EVT_WDF_DEVICE_D0_ENTRY OsmiumVddDeviceD0Entry;
    EVT_WDF_DEVICE_D0_EXIT OsmiumVddDeviceD0Exit;
    EVT_WDF_OBJECT_CONTEXT_CLEANUP OsmiumVddDeviceContextCleanup;
    EVT_WDF_OBJECT_CONTEXT_CLEANUP OsmiumVddMonitorContextCleanup;

    EVT_IDD_CX_DEVICE_IO_CONTROL OsmiumVddDeviceIoControl;
    EVT_IDD_CX_PARSE_MONITOR_DESCRIPTION OsmiumVddParseMonitorDescription;
    EVT_IDD_CX_ADAPTER_INIT_FINISHED OsmiumVddAdapterInitFinished;
    EVT_IDD_CX_ADAPTER_COMMIT_MODES OsmiumVddAdapterCommitModes;
    EVT_IDD_CX_MONITOR_GET_DEFAULT_DESCRIPTION_MODES OsmiumVddMonitorGetDefaultDescriptionModes;
    EVT_IDD_CX_MONITOR_QUERY_TARGET_MODES OsmiumVddMonitorQueryTargetModes;
    EVT_IDD_CX_MONITOR_ASSIGN_SWAPCHAIN OsmiumVddMonitorAssignSwapChain;
    EVT_IDD_CX_MONITOR_UNASSIGN_SWAPCHAIN OsmiumVddMonitorUnassignSwapChain;
    EVT_IDD_CX_MONITOR_GET_PHYSICAL_SIZE OsmiumVddMonitorGetPhysicalSize;

    VOID OsmiumVddDeviceContextCleanup(_In_ WDFOBJECT Object)
    {
        auto* wrapper = OsmiumVddGetDeviceContext(Object);
        if (wrapper)
        {
            wrapper->Cleanup();
        }
    }

    VOID OsmiumVddMonitorContextCleanup(_In_ WDFOBJECT Object)
    {
        auto* wrapper = OsmiumVddGetMonitorContext(Object);
        if (wrapper)
        {
            wrapper->Cleanup();
        }
    }

    NTSTATUS OsmiumVddDeviceAdd(_In_ WDFDRIVER Driver, _Inout_ PWDFDEVICE_INIT DeviceInit)
    {
        UNREFERENCED_PARAMETER(Driver);

        WDF_PNPPOWER_EVENT_CALLBACKS pnpCallbacks;
        WDF_PNPPOWER_EVENT_CALLBACKS_INIT(&pnpCallbacks);
        pnpCallbacks.EvtDeviceD0Entry = OsmiumVddDeviceD0Entry;
        pnpCallbacks.EvtDeviceD0Exit = OsmiumVddDeviceD0Exit;
        WdfDeviceInitSetPnpPowerEventCallbacks(DeviceInit, &pnpCallbacks);

        IDD_CX_CLIENT_CONFIG iddConfig;
        IDD_CX_CLIENT_CONFIG_INIT(&iddConfig);
        iddConfig.EvtIddCxDeviceIoControl = OsmiumVddDeviceIoControl;
        iddConfig.EvtIddCxParseMonitorDescription = OsmiumVddParseMonitorDescription;
        iddConfig.EvtIddCxAdapterInitFinished = OsmiumVddAdapterInitFinished;
        iddConfig.EvtIddCxAdapterCommitModes = OsmiumVddAdapterCommitModes;
        iddConfig.EvtIddCxMonitorGetDefaultDescriptionModes = OsmiumVddMonitorGetDefaultDescriptionModes;
        iddConfig.EvtIddCxMonitorQueryTargetModes = OsmiumVddMonitorQueryTargetModes;
        iddConfig.EvtIddCxMonitorAssignSwapChain = OsmiumVddMonitorAssignSwapChain;
        iddConfig.EvtIddCxMonitorUnassignSwapChain = OsmiumVddMonitorUnassignSwapChain;
        iddConfig.EvtIddCxMonitorGetPhysicalSize = OsmiumVddMonitorGetPhysicalSize;

        NTSTATUS status = IddCxDeviceInitConfig(DeviceInit, &iddConfig);
        if (!NT_SUCCESS(status))
        {
            return status;
        }

        WDF_OBJECT_ATTRIBUTES attr;
        WDF_OBJECT_ATTRIBUTES_INIT_CONTEXT_TYPE(&attr, DeviceContextWrapper);
        attr.EvtCleanupCallback = OsmiumVddDeviceContextCleanup;

        WDFDEVICE device = nullptr;
        status = WdfDeviceCreate(&DeviceInit, &attr, &device);
        if (!NT_SUCCESS(status))
        {
            return status;
        }

        status = IddCxDeviceInitialize(device);
        if (!NT_SUCCESS(status))
        {
            return status;
        }

        auto* wrapper = OsmiumVddGetDeviceContext(device);
        wrapper->pContext = new DeviceContext();
        wrapper->pContext->wdfDevice = device;

        status = WdfDeviceCreateDeviceInterface(device, &GUID_DEVINTERFACE_OSMIUM_VDD, nullptr);
        if (!NT_SUCCESS(status))
        {
            return status;
        }

        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddDeviceD0Entry(_In_ WDFDEVICE Device, _In_ WDF_POWER_DEVICE_STATE PreviousState)
    {
        UNREFERENCED_PARAMETER(PreviousState);

        auto* wrapper = OsmiumVddGetDeviceContext(Device);
        if (!wrapper || !wrapper->pContext)
        {
            return STATUS_INVALID_DEVICE_STATE;
        }

        auto* devCtx = wrapper->pContext;
        if (devCtx->adapter)
        {
            return STATUS_SUCCESS;
        }

        IDDCX_ENDPOINT_VERSION hwVer{};
        hwVer.Size = sizeof(hwVer);
        hwVer.MajorVer = 1;
        hwVer.MinorVer = 3;
        hwVer.Build = 0;

        IDDCX_ENDPOINT_VERSION fwVer{};
        fwVer.Size = sizeof(fwVer);
        fwVer.MajorVer = 1;
        fwVer.MinorVer = 3;
        fwVer.Build = 0;

        IDDCX_ADAPTER_CAPS adapterCaps{};
        adapterCaps.Size = sizeof(adapterCaps);
        adapterCaps.Flags = IDDCX_ADAPTER_FLAGS_NONE;
        adapterCaps.MaxDisplayPipelineRate =
            static_cast<UINT64>(kMaxWidth) * static_cast<UINT64>(kMaxHeight) *
            static_cast<UINT64>(kMaxRefreshHz) * static_cast<UINT64>(OSMIUM_VDD_MAX_MONITORS);
        adapterCaps.MaxMonitorsSupported = OSMIUM_VDD_MAX_MONITORS;
        adapterCaps.StaticDesktopReencodeFrameCount = 0;
        adapterCaps.EndPointDiagnostics.Size = sizeof(adapterCaps.EndPointDiagnostics);
        adapterCaps.EndPointDiagnostics.TransmissionType = IDDCX_TRANSMISSION_TYPE_WIRELESS_WIFI_OTHER;
        adapterCaps.EndPointDiagnostics.pEndPointFriendlyName = L"Osmium Wireless Display";
        adapterCaps.EndPointDiagnostics.pEndPointModelName = L"Osmium Virtual Extended Display";
        adapterCaps.EndPointDiagnostics.pEndPointManufacturerName = L"Osmium";
        adapterCaps.EndPointDiagnostics.pHardwareVersion = &hwVer;
        adapterCaps.EndPointDiagnostics.pFirmwareVersion = &fwVer;
        adapterCaps.EndPointDiagnostics.GammaSupport = IDDCX_FEATURE_IMPLEMENTATION_NONE;

        WDF_OBJECT_ATTRIBUTES adapterAttr;
        WDF_OBJECT_ATTRIBUTES_INIT_CONTEXT_TYPE(&adapterAttr, AdapterContextWrapper);

        IDARG_IN_ADAPTER_INIT adapterInit{};
        adapterInit.WdfDevice = Device;
        adapterInit.pCaps = &adapterCaps;
        adapterInit.ObjectAttributes = &adapterAttr;

        IDARG_OUT_ADAPTER_INIT adapterInitOut{};
        NTSTATUS status = IddCxAdapterInitAsync(&adapterInit, &adapterInitOut);
        if (!NT_SUCCESS(status))
        {
            return status;
        }

        devCtx->adapter = adapterInitOut.AdapterObject;
        auto* adapterWrapper = OsmiumVddGetAdapterContext(adapterInitOut.AdapterObject);
        adapterWrapper->pDeviceContext = devCtx;
        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddDeviceD0Exit(_In_ WDFDEVICE Device, _In_ WDF_POWER_DEVICE_STATE TargetState)
    {
        UNREFERENCED_PARAMETER(TargetState);

        auto* wrapper = OsmiumVddGetDeviceContext(Device);
        if (wrapper && wrapper->pContext)
        {
            wrapper->pContext->StopWatchdog();
            wrapper->pContext->UnplugAll();
            wrapper->pContext->ClearDirect3DDeviceCache();
        }
        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddAdapterInitFinished(
        _In_ IDDCX_ADAPTER AdapterObject,
        _In_ const IDARG_IN_ADAPTER_INIT_FINISHED* pInArgs)
    {
        auto* adapterWrapper = OsmiumVddGetAdapterContext(AdapterObject);
        if (adapterWrapper && adapterWrapper->pDeviceContext && NT_SUCCESS(pInArgs->AdapterInitStatus))
        {
            adapterWrapper->pDeviceContext->adapterReady.store(true);
            adapterWrapper->pDeviceContext->StartWatchdog();
        }
        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddAdapterCommitModes(
        _In_ IDDCX_ADAPTER AdapterObject,
        _In_ const IDARG_IN_COMMITMODES* pInArgs)
    {
        UNREFERENCED_PARAMETER(AdapterObject);
        UNREFERENCED_PARAMETER(pInArgs);
        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddParseMonitorDescription(
        _In_ const IDARG_IN_PARSEMONITORDESCRIPTION* pInArgs,
        _Out_ IDARG_OUT_PARSEMONITORDESCRIPTION* pOutArgs)
    {
        pOutArgs->MonitorModeBufferOutputCount = 1;
        pOutArgs->PreferredMonitorModeIdx = 0;
        if (pInArgs->MonitorModeBufferInputCount == 0 || !pInArgs->pMonitorModes)
        {
            return STATUS_SUCCESS;
        }
        pInArgs->pMonitorModes[0] = CreateMonitorMode(
            1920,
            1080,
            60,
            IDDCX_MONITOR_MODE_ORIGIN_MONITORDESCRIPTOR);
        return STATUS_SUCCESS;
    }

    std::vector<std::pair<uint32_t, uint32_t>> BuildRefreshList(uint32_t requestedHz)
    {
        std::vector<std::pair<uint32_t, uint32_t>> list;
        list.emplace_back(requestedHz, 0);
        if (requestedHz != 60)
        {
            list.emplace_back(60, 1);
        }
        return list;
    }

    NTSTATUS OsmiumVddMonitorGetDefaultDescriptionModes(
        _In_ IDDCX_MONITOR MonitorObject,
        _In_ const IDARG_IN_GETDEFAULTDESCRIPTIONMODES* pInArgs,
        _Out_ IDARG_OUT_GETDEFAULTDESCRIPTIONMODES* pOutArgs)
    {
        auto* wrapper = OsmiumVddGetMonitorContext(MonitorObject);
        const MonitorModeSpec spec = (wrapper && wrapper->pContext) ? wrapper->pContext->spec : MonitorModeSpec{};
        const auto rates = BuildRefreshList(spec.refreshHz);

        pOutArgs->DefaultMonitorModeBufferOutputCount = static_cast<UINT>(rates.size());
        pOutArgs->PreferredMonitorModeIdx = 0;

        if (pInArgs->DefaultMonitorModeBufferInputCount == 0 || !pInArgs->pDefaultMonitorModes)
        {
            return STATUS_SUCCESS;
        }

        if (pInArgs->DefaultMonitorModeBufferInputCount < rates.size())
        {
            return STATUS_BUFFER_TOO_SMALL;
        }

        for (size_t i = 0; i < rates.size(); ++i)
        {
            pInArgs->pDefaultMonitorModes[i] = CreateMonitorMode(
                spec.width,
                spec.height,
                rates[i].first,
                IDDCX_MONITOR_MODE_ORIGIN_DRIVER);
        }
        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddMonitorQueryTargetModes(
        _In_ IDDCX_MONITOR MonitorObject,
        _In_ const IDARG_IN_QUERYTARGETMODES* pInArgs,
        _Out_ IDARG_OUT_QUERYTARGETMODES* pOutArgs)
    {
        auto* wrapper = OsmiumVddGetMonitorContext(MonitorObject);
        const MonitorModeSpec spec = (wrapper && wrapper->pContext) ? wrapper->pContext->spec : MonitorModeSpec{};
        const auto rates = BuildRefreshList(spec.refreshHz);

        pOutArgs->TargetModeBufferOutputCount = static_cast<UINT>(rates.size());

        if (pInArgs->TargetModeBufferInputCount == 0 || !pInArgs->pTargetModes)
        {
            return STATUS_SUCCESS;
        }

        if (pInArgs->TargetModeBufferInputCount < rates.size())
        {
            return STATUS_BUFFER_TOO_SMALL;
        }

        for (size_t i = 0; i < rates.size(); ++i)
        {
            pInArgs->pTargetModes[i] = CreateTargetMode(spec.width, spec.height, rates[i].first);
        }
        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddMonitorGetPhysicalSize(
        _In_ IDDCX_MONITOR MonitorObject,
        _Out_ IDARG_OUT_MONITORGETPHYSICALSIZE* pOutArgs)
    {
        auto* wrapper = OsmiumVddGetMonitorContext(MonitorObject);
        const MonitorModeSpec spec = (wrapper && wrapper->pContext) ? wrapper->pContext->spec : MonitorModeSpec{};
        pOutArgs->PhysicalWidth = std::clamp(spec.physicalWidthMm, 80U, 1500U);
        pOutArgs->PhysicalHeight = std::clamp(spec.physicalHeightMm, 50U, 1000U);
        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddMonitorAssignSwapChain(
        _In_ IDDCX_MONITOR MonitorObject,
        _In_ const IDARG_IN_SETSWAPCHAIN* pInArgs)
    {
        auto* wrapper = OsmiumVddGetMonitorContext(MonitorObject);
        if (!wrapper || !wrapper->pContext)
        {
            return STATUS_INVALID_PARAMETER;
        }

        wrapper->pContext->AssignSwapChain(
            pInArgs->hSwapChain,
            pInArgs->RenderAdapterLuid,
            pInArgs->hNextSurfaceAvailable);
        return STATUS_SUCCESS;
    }

    NTSTATUS OsmiumVddMonitorUnassignSwapChain(_In_ IDDCX_MONITOR MonitorObject)
    {
        auto* wrapper = OsmiumVddGetMonitorContext(MonitorObject);
        if (wrapper && wrapper->pContext)
        {
            wrapper->pContext->UnassignSwapChain();
        }
        return STATUS_SUCCESS;
    }

    uint32_t NormalizeEven(uint32_t value, uint32_t minVal, uint32_t maxVal)
    {
        uint32_t clamped = std::clamp(value, minVal, maxVal);
        clamped &= ~1U;
        if (clamped < minVal) clamped = minVal;
        return clamped;
    }

    NTSTATUS HandlePlugMonitor(
        DeviceContext* devCtx,
        const OsmiumVddPlugRequest& req,
        OsmiumVddPlugResponse& resp)
    {
        if (!devCtx->adapterReady.load() || !devCtx->adapter || devCtx->shuttingDown.load())
        {
            return STATUS_DEVICE_NOT_READY;
        }

        MonitorModeSpec spec{};
        spec.width = NormalizeEven(req.width, kMinWidth, kMaxWidth);
        spec.height = NormalizeEven(req.height, kMinHeight, kMaxHeight);
        spec.refreshHz = std::clamp(req.refreshHz ? req.refreshHz : 60U, kMinRefreshHz, kMaxRefreshHz);

        if (req.physicalWidthMm >= 60 && req.physicalWidthMm <= 1500 &&
            req.physicalHeightMm >= 40 && req.physicalHeightMm <= 1000)
        {
            spec.physicalWidthMm = req.physicalWidthMm;
            spec.physicalHeightMm = req.physicalHeightMm;
        }
        else
        {
            spec.physicalWidthMm = std::clamp((spec.width * 254U) / 1600U, 110U, 600U);
            spec.physicalHeightMm = std::clamp((spec.height * 254U) / 1600U, 70U, 400U);
        }

        const uint32_t leaseMs = req.leaseMs == 0
            ? kDefaultLeaseMs
            : std::clamp(req.leaseMs, kMinLeaseMs, kMaxLeaseMs);

        uint32_t slotId = OSMIUM_VDD_MAX_MONITORS;
        uint32_t generation = 0;
        {
            std::lock_guard<std::mutex> lock(devCtx->slotMutex);
            for (uint32_t i = 0; i < OSMIUM_VDD_MAX_MONITORS; ++i)
            {
                if (devCtx->slots[i].state == SlotState::Empty)
                {
                    devCtx->slots[i].state = SlotState::Plugging;
                    devCtx->slots[i].generation += 1;
                    slotId = i;
                    generation = devCtx->slots[i].generation;
                    break;
                }
            }
        }

        if (slotId >= OSMIUM_VDD_MAX_MONITORS)
        {
            return STATUS_INSUFFICIENT_RESOURCES;
        }

        auto rollbackSlot = [&]()
        {
            std::lock_guard<std::mutex> lock(devCtx->slotMutex);
            devCtx->slots[slotId].state = SlotState::Empty;
            devCtx->slots[slotId].monitor = nullptr;
            devCtx->slots[slotId].osAdapterLuid = {};
            devCtx->slots[slotId].osTargetId = 0;
            devCtx->slots[slotId].leaseExpiryTick = 0;
        };

        GUID containerId = {
            0x91A2B300U + slotId,
            static_cast<unsigned short>(0x4F20U + (generation & 0x0FFFU)),
            0x4C11U,
            {0x9E, 0x22, 0x4F, 0x53, 0x4D, 0x56, 0x44, static_cast<unsigned char>(slotId)}
        };

        IDDCX_MONITOR_INFO monitorInfo{};
        monitorInfo.Size = sizeof(monitorInfo);
        monitorInfo.MonitorType = DISPLAYCONFIG_OUTPUT_TECHNOLOGY_HDMI;
        monitorInfo.ConnectorIndex = slotId;
        monitorInfo.MonitorDescription.Size = sizeof(monitorInfo.MonitorDescription);
        monitorInfo.MonitorDescription.Type = IDDCX_MONITOR_DESCRIPTION_TYPE_EDID;
        monitorInfo.MonitorDescription.DataSize = 0;
        monitorInfo.MonitorDescription.pData = nullptr;
        monitorInfo.MonitorContainerId = containerId;

        WDF_OBJECT_ATTRIBUTES monAttr;
        WDF_OBJECT_ATTRIBUTES_INIT_CONTEXT_TYPE(&monAttr, MonitorContextWrapper);
        monAttr.EvtCleanupCallback = OsmiumVddMonitorContextCleanup;

        IDARG_IN_MONITORCREATE createIn{};
        createIn.ObjectAttributes = &monAttr;
        createIn.pMonitorInfo = &monitorInfo;

        IDARG_OUT_MONITORCREATE createOut{};
        NTSTATUS status = IddCxMonitorCreate(devCtx->adapter, &createIn, &createOut);
        if (!NT_SUCCESS(status))
        {
            rollbackSlot();
            return status;
        }

        auto* monWrapper = OsmiumVddGetMonitorContext(createOut.MonitorObject);
        monWrapper->pContext = new MonitorContext();
        monWrapper->pContext->slotId = slotId;
        monWrapper->pContext->spec = spec;
        monWrapper->pContext->deviceCache = devCtx->direct3DDeviceCache;

        IDARG_OUT_MONITORARRIVAL arrivalOut{};
        status = IddCxMonitorArrival(createOut.MonitorObject, &arrivalOut);
        if (!NT_SUCCESS(status))
        {
            WdfObjectDelete(createOut.MonitorObject);
            rollbackSlot();
            return status;
        }

        uint32_t activeCount = 0;
        {
            std::lock_guard<std::mutex> lock(devCtx->slotMutex);
            auto& slot = devCtx->slots[slotId];
            slot.state = SlotState::Plugged;
            slot.monitor = createOut.MonitorObject;
            slot.osAdapterLuid = arrivalOut.OsAdapterLuid;
            slot.osTargetId = arrivalOut.OsTargetId;
            slot.spec = spec;
            slot.leaseExpiryTick = GetTickCount64() + leaseMs;

            for (uint32_t i = 0; i < OSMIUM_VDD_MAX_MONITORS; ++i)
            {
                if (devCtx->slots[i].state == SlotState::Plugged)
                {
                    ++activeCount;
                }
            }
        }

        RtlZeroMemory(&resp, sizeof(resp));
        resp.structSize = sizeof(resp);
        resp.slotId = slotId;
        resp.adapterLuidLow = arrivalOut.OsAdapterLuid.LowPart;
        resp.adapterLuidHigh = arrivalOut.OsAdapterLuid.HighPart;
        resp.targetId = arrivalOut.OsTargetId;
        resp.activeCount = activeCount;
        return STATUS_SUCCESS;
    }

    VOID OsmiumVddDeviceIoControl(
        _In_ WDFDEVICE Device,
        _In_ WDFREQUEST Request,
        _In_ size_t OutputBufferLength,
        _In_ size_t InputBufferLength,
        _In_ ULONG IoControlCode)
    {
        UNREFERENCED_PARAMETER(OutputBufferLength);
        UNREFERENCED_PARAMETER(InputBufferLength);

        auto* wrapper = OsmiumVddGetDeviceContext(Device);
        if (!wrapper || !wrapper->pContext)
        {
            WdfRequestComplete(Request, STATUS_INVALID_DEVICE_STATE);
            return;
        }
        auto* devCtx = wrapper->pContext;

        switch (IoControlCode)
        {
        case IOCTL_OSMIUM_VDD_QUERY_STATUS:
        {
            OsmiumVddStatusResponse* outBuf = nullptr;
            size_t outLen = 0;
            NTSTATUS status = WdfRequestRetrieveOutputBuffer(
                Request, sizeof(OsmiumVddStatusResponse), reinterpret_cast<PVOID*>(&outBuf), &outLen);
            if (!NT_SUCCESS(status))
            {
                WdfRequestComplete(Request, status);
                return;
            }

            uint32_t mask = 0;
            uint32_t count = 0;
            {
                std::lock_guard<std::mutex> lock(devCtx->slotMutex);
                for (uint32_t i = 0; i < OSMIUM_VDD_MAX_MONITORS; ++i)
                {
                    if (devCtx->slots[i].state == SlotState::Plugged)
                    {
                        mask |= (1U << i);
                        ++count;
                    }
                }
            }

            RtlZeroMemory(outBuf, sizeof(*outBuf));
            outBuf->structSize = sizeof(*outBuf);
            outBuf->driverVersion = OSMIUM_VDD_DRIVER_VERSION;
            outBuf->adapterReady = devCtx->adapterReady.load() ? 1U : 0U;
            outBuf->maxMonitors = OSMIUM_VDD_MAX_MONITORS;
            outBuf->activeSlotMask = mask;
            outBuf->activeCount = count;
            WdfRequestCompleteWithInformation(Request, STATUS_SUCCESS, sizeof(*outBuf));
            return;
        }

        case IOCTL_OSMIUM_VDD_PLUG_MONITOR:
        {
            OsmiumVddPlugRequest* inBuf = nullptr;
            OsmiumVddPlugResponse* outBuf = nullptr;
            size_t inLen = 0, outLen = 0;
            NTSTATUS status = WdfRequestRetrieveInputBuffer(
                Request, sizeof(OsmiumVddPlugRequest), reinterpret_cast<PVOID*>(&inBuf), &inLen);
            if (!NT_SUCCESS(status))
            {
                WdfRequestComplete(Request, status);
                return;
            }
            status = WdfRequestRetrieveOutputBuffer(
                Request, sizeof(OsmiumVddPlugResponse), reinterpret_cast<PVOID*>(&outBuf), &outLen);
            if (!NT_SUCCESS(status))
            {
                WdfRequestComplete(Request, status);
                return;
            }

            OsmiumVddPlugResponse resp{};
            status = HandlePlugMonitor(devCtx, *inBuf, resp);
            if (NT_SUCCESS(status))
            {
                *outBuf = resp;
                WdfRequestCompleteWithInformation(Request, STATUS_SUCCESS, sizeof(*outBuf));
            }
            else
            {
                WdfRequestComplete(Request, status);
            }
            return;
        }

        case IOCTL_OSMIUM_VDD_UNPLUG_MONITOR:
        {
            OsmiumVddUnplugRequest* inBuf = nullptr;
            size_t inLen = 0;
            NTSTATUS status = WdfRequestRetrieveInputBuffer(
                Request, sizeof(OsmiumVddUnplugRequest), reinterpret_cast<PVOID*>(&inBuf), &inLen);
            if (!NT_SUCCESS(status))
            {
                WdfRequestComplete(Request, status);
                return;
            }

            if (inBuf->slotId >= OSMIUM_VDD_MAX_MONITORS)
            {
                WdfRequestComplete(Request, STATUS_INVALID_PARAMETER);
                return;
            }

            devCtx->UnplugSlot(inBuf->slotId);
            WdfRequestCompleteWithInformation(Request, STATUS_SUCCESS, 0);
            return;
        }

        case IOCTL_OSMIUM_VDD_UNPLUG_ALL:
        {
            devCtx->UnplugAll();
            WdfRequestCompleteWithInformation(Request, STATUS_SUCCESS, 0);
            return;
        }

        case IOCTL_OSMIUM_VDD_HEARTBEAT:
        {
            OsmiumVddHeartbeatRequest* inBuf = nullptr;
            size_t inLen = 0;
            NTSTATUS status = WdfRequestRetrieveInputBuffer(
                Request, sizeof(OsmiumVddHeartbeatRequest), reinterpret_cast<PVOID*>(&inBuf), &inLen);
            if (!NT_SUCCESS(status))
            {
                WdfRequestComplete(Request, status);
                return;
            }

            const uint32_t leaseMs = inBuf->leaseMs == 0
                ? kDefaultLeaseMs
                : std::clamp(inBuf->leaseMs, kMinLeaseMs, kMaxLeaseMs);
            const uint64_t nextExpiry = GetTickCount64() + leaseMs;
            {
                std::lock_guard<std::mutex> lock(devCtx->slotMutex);
                for (uint32_t i = 0; i < OSMIUM_VDD_MAX_MONITORS; ++i)
                {
                    if ((inBuf->slotMask == 0 || ((inBuf->slotMask & (1U << i)) != 0)) &&
                        devCtx->slots[i].state == SlotState::Plugged)
                    {
                        devCtx->slots[i].leaseExpiryTick = nextExpiry;
                    }
                }
            }
            WdfRequestCompleteWithInformation(Request, STATUS_SUCCESS, 0);
            return;
        }

        default:
            WdfRequestComplete(Request, STATUS_INVALID_DEVICE_REQUEST);
            return;
        }
    }
}

extern "C" BOOL WINAPI DllMain(_In_ HINSTANCE hInstance, _In_ DWORD dwReason, _In_opt_ LPVOID lpReserved)
{
    UNREFERENCED_PARAMETER(lpReserved);
    if (dwReason == DLL_PROCESS_ATTACH)
    {
        DisableThreadLibraryCalls(hInstance);
    }
    return TRUE;
}

extern "C" NTSTATUS DriverEntry(_In_ PDRIVER_OBJECT DriverObject, _In_ PUNICODE_STRING RegistryPath)
{
    WDF_DRIVER_CONFIG config;
    WDF_DRIVER_CONFIG_INIT(&config, OsmiumVddDeviceAdd);

    WDF_OBJECT_ATTRIBUTES attributes;
    WDF_OBJECT_ATTRIBUTES_INIT(&attributes);

    return WdfDriverCreate(DriverObject, RegistryPath, &attributes, &config, WDF_NO_HANDLE);
}
