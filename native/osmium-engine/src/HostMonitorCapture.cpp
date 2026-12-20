#include "HostMonitorCapture.h"
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <atomic>

namespace osmium
{
    namespace capture = winrt::Windows::Graphics::Capture;
    using SurfaceAccess = ::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess;

    struct HostMonitorCapture::State
    {
        capture::GraphicsCaptureItem item{nullptr};
        capture::Direct3D11CaptureFramePool pool{nullptr};
        capture::GraphicsCaptureSession session{nullptr};
        capture::Direct3D11CaptureFrame frame{nullptr};
        winrt::Windows::Graphics::SizeInt32 size{};
        std::shared_ptr<std::atomic<bool>> closed = std::make_shared<std::atomic<bool>>(false);
        uint64_t lastFrameMs = 0;

        ~State()
        {
            try { if (frame) frame.Close(); } catch (...) {}
            try { if (session) session.Close(); } catch (...) {}
            try { if (pool) pool.Close(); } catch (...) {}
        }
    };

    HostMonitorCapture::HostMonitorCapture() = default;
    HostMonitorCapture::~HostMonitorCapture() = default;

    void HostMonitorCapture::Stop()
    {
        m_State.reset();
    }

    HRESULT HostMonitorCapture::Start(ID3D11Device* device, const RECT& bounds, const std::wstring& deviceName, bool hdr)
    {
        Stop();
        if (!device || !IsWindowsBuildAtLeast(19041)) return E_NOTIMPL;
        const auto monitor = MonitorFromRect(&bounds, MONITOR_DEFAULTTONULL);
        MONITORINFOEXW info{};
        info.cbSize = sizeof(info);
        if (!monitor || !GetMonitorInfoW(monitor, &info) || _wcsicmp(info.szDevice, deviceName.c_str()) ||
            !EqualRect(&info.rcMonitor, &bounds)) return DXGI_ERROR_NOT_FOUND;
        try
        {
            if (!capture::GraphicsCaptureSession::IsSupported()) return E_NOTIMPL;
            auto state = std::make_unique<State>();
            auto interop = winrt::get_activation_factory<capture::GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
            winrt::check_hresult(interop->CreateForMonitor(monitor, winrt::guid_of<capture::GraphicsCaptureItem>(),
                                                         winrt::put_abi(state->item)));
            state->size = state->item.Size();
            if (state->size.Width != bounds.right - bounds.left ||
                state->size.Height != bounds.bottom - bounds.top) return DXGI_ERROR_UNSUPPORTED;
            winrt::com_ptr<IDXGIDevice> dxgi;
            winrt::check_hresult(device->QueryInterface(IID_PPV_ARGS(dxgi.put())));
            winrt::com_ptr<IInspectable> wrapped;
            winrt::check_hresult(CreateDirect3D11DeviceFromDXGIDevice(dxgi.get(), wrapped.put()));
            auto graphics = wrapped.as<winrt::Windows::Graphics::DirectX::Direct3D11::IDirect3DDevice>();
            using Format = winrt::Windows::Graphics::DirectX::DirectXPixelFormat;
            const auto format = hdr ? Format::R16G16B16A16Float : Format::B8G8R8A8UIntNormalized;
            state->pool = capture::Direct3D11CaptureFramePool::CreateFreeThreaded(graphics, format, 2, state->size);
            state->session = state->pool.CreateCaptureSession(state->item);
            state->session.IsCursorCaptureEnabled(false);
            state->item.Closed([closed = state->closed](auto&&, auto&&) { closed->store(true); });
            state->session.StartCapture();
            state->lastFrameMs = NowMillis();
            m_State = std::move(state);
            return S_OK;
        }
        catch (...) { return winrt::to_hresult(); }
    }

    HRESULT HostMonitorCapture::Acquire(IDXGIResource** resource)
    {
        auto* state = m_State.get();
        if (!state || state->closed->load()) return DXGI_ERROR_ACCESS_LOST;
        try
        {
            if (state->frame)
            {
                state->frame.Close();
                state->frame = nullptr;
            }
            for (int i = 0; i < 2; ++i)
            {
                auto next = state->pool.TryGetNextFrame();
                if (!next) break;
                if (state->frame) state->frame.Close();
                state->frame = std::move(next);
            }
            if (!state->frame)
                return NowMillis() - state->lastFrameMs >= 2000 ? DXGI_ERROR_WAIT_TIMEOUT : S_FALSE;
            const auto size = state->frame.ContentSize();
            if (size.Width != state->size.Width || size.Height != state->size.Height)
                return DXGI_ERROR_ACCESS_LOST;
            auto access = state->frame.Surface().as<SurfaceAccess>();
            state->lastFrameMs = NowMillis();
            return access->GetInterface(IID_PPV_ARGS(resource));
        }
        catch (...) { return winrt::to_hresult(); }
    }
}
