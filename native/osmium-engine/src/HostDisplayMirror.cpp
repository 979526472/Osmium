#include "HostDisplayMirror.h"
#include "HostCapture.h"
#include "VirtualDisplayManager.h"
#include <cstring>
#include <future>

namespace osmium
{
    using Microsoft::WRL::ComPtr;

    namespace
    {
        constexpr wchar_t PreviewClass[] = L"OsmiumPhysicalPreview";
        constexpr UINT PreviewUpdate = WM_APP + 1;
        constexpr UINT PreviewStop = WM_APP + 2;

        bool MatchesScreen(const std::wstring& name, const RECT& bounds)
        {
            DEVMODEW mode{};
            mode.dmSize = sizeof(mode);
            return EnumDisplaySettingsExW(name.c_str(), ENUM_CURRENT_SETTINGS, &mode, 0) &&
                mode.dmPosition.x == bounds.left && mode.dmPosition.y == bounds.top &&
                mode.dmPelsWidth == static_cast<DWORD>(bounds.right - bounds.left) &&
                mode.dmPelsHeight == static_cast<DWORD>(bounds.bottom - bounds.top);
        }
    }

    HostDisplayMirror::HostDisplayMirror(HostCapture& capture, const std::atomic<bool>& privacy,
                                         const std::atomic<bool>& stopping)
        : m_Capture(capture), m_Privacy(privacy), m_Stopping(stopping)
    {
    }

    HostDisplayMirror::~HostDisplayMirror()
    {
        if (m_Display)
        {
            CloseWindow();
            VirtualDisplayManager::Instance().EndHostDisplayBehavior(m_Display->slotId);
        }
    }

    bool HostDisplayMirror::TakePendingChange()
    {
        if (!m_ChangeMs || NowMillis() < m_ChangeMs) return false;
        m_ChangeMs = 0;
        return true;
    }

    bool HostDisplayMirror::Configure(const OsmiumHostConfig& config, int width, int height, int fps,
                                      int& index, std::wstring& name)
    {
        m_ChangeMs = 0;
        if (m_Failed || m_Stopping || m_Privacy || HostSystemAgent::IsSessionLocked() ||
            HostSystemAgent::IsInputDesktopSecure()) return false;
        if (m_Display && !Selected(index)) return false;
        if (m_Output.empty())
        {
            std::vector<std::wstring> names;
            const auto screens = HostCapture::EnumerateDisplays(&names);
            const auto it = std::find_if(screens.begin(), screens.end(), [&](const auto& screen)
            {
                return index < 0 ? screen.isPrimary != 0 : screen.index == index;
            });
            if (it == screens.end()) return false;
            m_Original = *it;
            m_Output = names[it - screens.begin()];
            m_OutputId = VirtualDisplayManager::PhysicalOutputId(m_Output);
        }
        if (m_OutputId.empty() || (!m_Display && index >= 0 && index != m_Original.index)) return false;
        if (width == 0 && height == 0)
        {
            width = m_Original.width;
            height = m_Original.height;
        }
        const bool valid = width >= 320 && height >= 320 && width <= 4096 && height <= 4096 &&
            width % 2 == 0 && height % 2 == 0 && width * height <= 3840 * 2160 &&
            fps >= 10 && fps <= 240 && int64_t(width) * height * fps <= 3840LL * 2160 * 144;
        if (!valid) return false;
        if (config.maxWidth > 0 && config.maxHeight > 0)
        {
            if (std::max(width, height) > std::max(config.maxWidth, config.maxHeight) ||
                std::min(width, height) > std::min(config.maxWidth, config.maxHeight)) return false;
        }
        else if ((config.maxWidth > 0 && width > config.maxWidth) ||
                 (config.maxHeight > 0 && height > config.maxHeight)) return false;

        const bool needed = width > m_Original.width || height > m_Original.height || fps > m_Original.refreshRate;
        const int refresh = std::max(30, fps);
        if (!m_Display && !needed) return false;
        if (m_Display && needed && width == m_Display->width && height == m_Display->height &&
            refresh <= m_Display->refreshRate) return false;
        if (m_LastChangeMs && NowMillis() < m_LastChangeMs + 2500)
        {
            m_ChangeMs = m_LastChangeMs + 2500;
            return false;
        }
        if (VirtualDisplayManager::PhysicalOutputId(m_Output) != m_OutputId) return false;
        if (m_Display)
        {
            m_Capture.Shutdown();
            Restore(index, name);
            m_LastChangeMs = NowMillis();
        }
        if (!needed || m_Stopping || m_Failed) return true;

        auto& manager = VirtualDisplayManager::Instance();
        OsmiumVirtualDisplayInfo display{};
        if (!manager.IsDriverReady() || !m_Recovery.Start() || m_Stopping ||
            !manager.BeginHostDisplayBehavior(HostDisplayBehavior::Primary, width, height, refresh, display, &m_Recovery))
        {
            m_Recovery.Stop();
            OSM_LOG_WARN("Mirror unavailable, keeping the physical display");
            m_Failed = true;
            return true;
        }
        m_Display = display;
        m_Source.assign(display.deviceName, display.deviceName + std::strlen(display.deviceName));
        DEVMODEW sink{};
        sink.dmSize = sizeof(sink);
        if (EnumDisplaySettingsExW(m_Output.c_str(), ENUM_CURRENT_SETTINGS, &sink, 0))
        {
            m_OutputRect = {sink.dmPosition.x, sink.dmPosition.y,
                            sink.dmPosition.x + static_cast<LONG>(sink.dmPelsWidth),
                            sink.dmPosition.y + static_cast<LONG>(sink.dmPelsHeight)};
        }
        if (m_Stopping || m_Privacy || m_Output == m_Source || display.width != width || display.height != height ||
            display.refreshRate != refresh || HostSystemAgent::IsSessionLocked() || HostSystemAgent::IsInputDesktopSecure() ||
            !m_Recovery.Alive() || !CheckLayout() || !OpenWindow())
        {
            OSM_LOG_WARN("Mirror verification failed, rolling back");
            m_Failed = true;
            Restore(index, name);
            return true;
        }
        name = m_Source;
        index = display.displayIndex;
        m_LastChangeMs = NowMillis();
        m_ShowByMs = m_LastChangeMs + 6000;
        m_Capture.SetMirror(this);
        OSM_LOG_INFO("Mirror active: %dx%d@%d -> %dx%d@%d", width, height, refresh,
                     m_Original.width, m_Original.height, m_Original.refreshRate);
        return true;
    }

    void HostDisplayMirror::Restore(int& index, std::wstring& name)
    {
        m_ChangeMs = 0;
        if (!m_Display) return;
        CloseWindow();
        if (!VirtualDisplayManager::Instance().EndHostDisplayBehavior(m_Display->slotId))
        {
            OSM_LOG_WARN("Mirror topology restoration was incomplete");
            m_Failed = true;
        }
        m_Recovery.Stop();
        m_Display.reset();
        m_Source.clear();
        name.clear();
        index = -1;
        std::vector<std::wstring> names;
        const auto screens = HostCapture::EnumerateDisplays(&names);
        const auto output = std::find(names.begin(), names.end(), m_Output);
        if (output != names.end())
        {
            index = screens[output - names.begin()].index;
            m_Original.index = index;
        }
    }

    bool HostDisplayMirror::CheckLayout() const
    {
        const RECT source{0, 0, m_Display->width, m_Display->height};
        RECT intersection{};
        return !IsRectEmpty(&m_OutputRect) && !IntersectRect(&intersection, &source, &m_OutputRect) &&
            MatchesScreen(m_Source, source) && MatchesScreen(m_Output, m_OutputRect) &&
            VirtualDisplayManager::PhysicalOutputId(m_Output) == m_OutputId;
    }

    LRESULT CALLBACK HostDisplayMirror::WindowProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
    {
        auto* self = reinterpret_cast<HostDisplayMirror*>(GetWindowLongPtrW(window, GWLP_USERDATA));
        if (message == WM_NCCREATE)
        {
            self = static_cast<HostDisplayMirror*>(reinterpret_cast<CREATESTRUCTW*>(lParam)->lpCreateParams);
            SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        }
        if (!self) return DefWindowProcW(window, message, wParam, lParam);
        switch (message)
        {
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;
        case WM_CLOSE:
        case WM_LBUTTONDOWN:
        case WM_RBUTTONDOWN:
            self->m_Failed = true;
            ShowWindow(window, SW_HIDE);
            return 0;
        case WM_DISPLAYCHANGE:
            if (!self->CheckLayout())
            {
                self->m_Failed = true;
                ShowWindow(window, SW_HIDE);
            }
            return 0;
        case WM_TIMER:
        case PreviewUpdate:
        {
            if (self->m_Closing)
            {
                DestroyWindow(window);
                return 0;
            }
            if (message == WM_TIMER && !self->m_Recovery.Alive()) self->m_Failed = true;
            const bool visible = self->m_Show && !self->m_Failed && !self->m_Suspended &&
                !self->m_Stopping && !self->m_Privacy;
            if (visible != (IsWindowVisible(window) != FALSE))
                ShowWindow(window, visible ? SW_SHOWNOACTIVATE : SW_HIDE);
            return 0;
        }
        case PreviewStop:
            DestroyWindow(window);
            return 0;
        case WM_DESTROY:
            if (!self->m_Closing) self->m_Failed = true;
            PostQuitMessage(0);
            return 0;
        }
        return DefWindowProcW(window, message, wParam, lParam);
    }

    bool HostDisplayMirror::OpenWindow()
    {
        m_Suspended = false;
        m_Restricted = false;
        m_Closing = false;
        m_Show = false;
        std::promise<bool> startup;
        auto ready = startup.get_future();
        try
        {
            m_Thread = std::thread([this, start = std::move(startup)]() mutable
            {
                SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
                WNDCLASSW wc{};
                wc.lpfnWndProc = WindowProc;
                wc.hInstance = GetModuleHandleW(nullptr);
                wc.lpszClassName = PreviewClass;
                wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
                wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
                if (!RegisterClassW(&wc))
                {
                    start.set_value(false);
                    return;
                }
                const int width = m_OutputRect.right - m_OutputRect.left;
                const int height = m_OutputRect.bottom - m_OutputRect.top;
                const double scale = std::min(double(width) / m_Display->width, double(height) / m_Display->height);
                const int w = static_cast<int>(m_Display->width * scale + 0.5);
                const int h = static_cast<int>(m_Display->height * scale + 0.5);
                m_Window = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
                    PreviewClass, L"Osmium", WS_POPUP | WS_CLIPCHILDREN, m_OutputRect.left, m_OutputRect.top,
                    width, height, nullptr, nullptr, wc.hInstance, this);
                if (m_Window)
                    m_Content = CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_VISIBLE | WS_DISABLED,
                        (width - w) / 2, (height - h) / 2, w, h, m_Window, nullptr, wc.hInstance, nullptr);
                DWORD affinity = 0;
                const bool ok = m_Content && SetWindowDisplayAffinity(m_Window, WDA_EXCLUDEFROMCAPTURE) &&
                    GetWindowDisplayAffinity(m_Window, &affinity) && affinity == WDA_EXCLUDEFROMCAPTURE &&
                    SetTimer(m_Window, 1, 100, nullptr);
                start.set_value(ok);
                if (ok)
                {
                    MSG message{};
                    while (GetMessageW(&message, nullptr, 0, 0) > 0) DispatchMessageW(&message);
                }
                if (m_Window && IsWindow(m_Window)) DestroyWindow(m_Window);
                UnregisterClassW(PreviewClass, wc.hInstance);
            });
            return ready.get();
        }
        catch (const std::exception&)
        {
            return false;
        }
    }

    void HostDisplayMirror::CloseWindow()
    {
        m_Capture.SetMirror(nullptr);
        ReleaseSurface();
        if (m_Thread.joinable())
        {
            m_Closing = true;
            if (m_Window) PostMessageW(m_Window, PreviewStop, 0, 0);
            m_Thread.join();
        }
        m_Window = nullptr;
        m_Content = nullptr;
        OSM_LOG_INFO("Mirror stopped: presented=%llu busy=%llu submit=%.3fms", m_Presents, m_Busy,
                     m_Presents ? m_PresentUs / (1000.0 * m_Presents) : 0.0);
        m_Presents = m_Busy = m_PresentUs = 0;
    }

    void HostDisplayMirror::SetStreamRate(int fps)
    {
        const int previewLimit = fps >= HighRefreshFps ? 30 : 60;
        m_PresentIntervalUs = 1000000ULL / std::clamp(m_Original.refreshRate, 30, previewLimit);
    }

    bool HostDisplayMirror::UpdateVisibility(bool restricted)
    {
        if (m_Restricted && !restricted) m_ShowByMs = NowMillis() + 6000;
        m_Restricted = restricted;
        const bool suspended = restricted || !m_Capture.HasDesktopDuplication();
        if (m_Window && m_Suspended.load(std::memory_order_relaxed) != suspended)
        {
            m_Suspended.store(suspended, std::memory_order_release);
            m_Show = false;
            m_ShowByMs = NowMillis() + 6000;
            m_LastRevision = 0;
            m_LastProgressUs = 0;
            PostMessageW(m_Window, PreviewUpdate, 0, 0);
        }
        return !suspended && !m_Failed;
    }

    void HostDisplayMirror::ReleaseSurface()
    {
        m_BackBuffer.Reset();
        if (m_Ready) CloseHandle(m_Ready);
        m_Ready = nullptr;
        m_Surface.Reset();
        m_Context.Reset();
        m_NextPresentUs = 0;
        m_LastPresentUs = 0;
        m_SubmitEstimateUs = 0;
        m_LastRevision = 0;
        m_LastProgressUs = 0;
    }

    bool HostDisplayMirror::CreateSurface(ID3D11DeviceContext* context, const D3D11_TEXTURE2D_DESC& desc)
    {
        ReleaseSurface();
        ComPtr<ID3D11Device> device;
        context->GetDevice(&device);
        ComPtr<IDXGIDevice> dxgi;
        ComPtr<IDXGIAdapter> adapter;
        ComPtr<IDXGIFactory2> factory;
        if (FAILED(device.As(&dxgi)) || FAILED(dxgi->GetAdapter(&adapter)) ||
            FAILED(adapter->GetParent(IID_PPV_ARGS(&factory)))) return false;
        DXGI_SWAP_CHAIN_DESC1 swap{};
        swap.Width = desc.Width;
        swap.Height = desc.Height;
        swap.Format = desc.Format;
        swap.BufferCount = 2;
        swap.SampleDesc.Count = 1;
        swap.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        swap.Scaling = DXGI_SCALING_STRETCH;
        swap.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
        swap.Flags = DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT;
        ComPtr<IDXGISwapChain1> surface;
        const HRESULT result = factory->CreateSwapChainForHwnd(device.Get(), m_Content, &swap, nullptr, nullptr, &surface);
        if (FAILED(result) || FAILED(surface.As(&m_Surface)) ||
            FAILED(m_Surface->SetMaximumFrameLatency(1)) ||
            FAILED(m_Surface->GetBuffer(0, IID_PPV_ARGS(&m_BackBuffer)))) return false;
        m_Context = context;
        m_Ready = m_Surface->GetFrameLatencyWaitableObject();
        return m_Ready != nullptr;
    }

    void HostDisplayMirror::Present(ID3D11DeviceContext* context, ID3D11Texture2D* texture,
                                    const std::wstring& name, uint64_t revision, uint64_t deadlineUs)
    {
        if (m_Suspended || m_Failed || m_Stopping || m_Privacy || name != m_Source ||
            (revision != 0 && revision == m_LastRevision && context == m_Context.Get())) return;
        const auto now = NowMicros();
        if (now < m_NextPresentUs) return;
        if (deadlineUs && now + m_SubmitEstimateUs + 200 >= deadlineUs &&
            now - m_LastPresentUs < 30000 && m_Show) return;
        D3D11_TEXTURE2D_DESC desc{};
        texture->GetDesc(&desc);
        if (desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM ||
            desc.Width != static_cast<UINT>(m_Display->width) || desc.Height != static_cast<UINT>(m_Display->height) ||
            (m_Context.Get() != context && !CreateSurface(context, desc)))
        {
            m_Failed = true;
            return;
        }
        if (!m_LastProgressUs) m_LastProgressUs = now;
        const DWORD ready = WaitForSingleObject(m_Ready, 0);
        if (ready != WAIT_OBJECT_0)
        {
            if (ready == WAIT_FAILED || now - m_LastProgressUs > 2000000) m_Failed = true;
            ++m_Busy;
            return;
        }
        const auto submitStart = NowMicros();
        context->CopyResource(m_BackBuffer.Get(), texture);
        const HRESULT result = m_Surface->Present(0, DXGI_PRESENT_DO_NOT_WAIT);
        if (result == DXGI_ERROR_WAS_STILL_DRAWING)
        {
            if (now - m_LastProgressUs > 2000000) m_Failed = true;
            ++m_Busy;
            return;
        }
        if (FAILED(result))
        {
            OSM_LOG_WARN("Mirror present failed: 0x%08x", result);
            m_Failed = true;
            return;
        }
        if (!m_Show.load(std::memory_order_relaxed))
        {
            m_Show.store(true, std::memory_order_release);
            PostMessageW(m_Window, PreviewUpdate, 0, 0);
        }
        m_LastRevision = revision;
        m_LastProgressUs = 0;
        const auto cost = NowMicros() - submitStart;
        m_SubmitEstimateUs = (m_SubmitEstimateUs * 15 + std::min<uint64_t>(cost, 5000)) / 16;
        const auto interval = std::clamp<uint64_t>(m_SubmitEstimateUs * 50, m_PresentIntervalUs, 33333);
        m_NextPresentUs = std::max(now + interval / 2, m_NextPresentUs + interval);
        m_LastPresentUs = now;
        ++m_Presents;
        m_PresentUs += cost;
    }
}
