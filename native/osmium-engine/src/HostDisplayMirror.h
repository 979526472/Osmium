#pragma once

#include "OsmiumCommon.h"
#include "DisplayRecovery.h"
#include <d3d11.h>
#include <dxgi1_3.h>
#include <wrl/client.h>
#include <atomic>
#include <optional>
#include <thread>

namespace osmium
{
    class HostCapture;

    class HostDisplayMirror
    {
    public:
        static constexpr int HighRefreshFps = 120;

        HostDisplayMirror(HostCapture& capture, const std::atomic<bool>& privacy, const std::atomic<bool>& stopping);
        ~HostDisplayMirror();
        bool Configure(const OsmiumHostConfig& config, int width, int height, int fps,
                       int& index, std::wstring& name);
        void Restore(int& index, std::wstring& name);
        bool UpdateVisibility(bool restricted);
        void SetStreamRate(int fps);
        bool Active() const { return m_Display.has_value(); }
        bool Failed() const { return m_Failed.load(); }
        bool Expired() const
        {
            return !m_Restricted && !m_Show && !m_Privacy && NowMillis() > m_ShowByMs;
        }
        bool TakePendingChange();
        bool Selected(int index) const { return m_Display && m_Display->displayIndex == index; }
        const std::wstring& Source() const { return m_Source; }
        void Present(ID3D11DeviceContext* context, ID3D11Texture2D* texture, const std::wstring& name,
                     uint64_t revision, uint64_t deadlineUs = 0);

    private:
        bool OpenWindow();
        void CloseWindow();
        bool CheckLayout() const;
        bool CreateSurface(ID3D11DeviceContext* context, const D3D11_TEXTURE2D_DESC& desc);
        void ReleaseSurface();
        static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam);

        HostCapture& m_Capture;
        const std::atomic<bool>& m_Privacy;
        const std::atomic<bool>& m_Stopping;
        std::optional<OsmiumVirtualDisplayInfo> m_Display;
        DisplayRecovery m_Recovery;
        std::wstring m_Source;
        std::wstring m_Output;
        std::wstring m_OutputId;
        OsmiumDisplayInfo m_Original{};
        RECT m_OutputRect{};
        uint64_t m_LastChangeMs = 0;
        uint64_t m_ChangeMs = 0;
        uint64_t m_ShowByMs = 0;
        bool m_Restricted = false;
        std::thread m_Thread;
        HWND m_Window = nullptr;
        HWND m_Content = nullptr;
        std::atomic<bool> m_Failed{false};
        std::atomic<bool> m_Suspended{false};
        std::atomic<bool> m_Closing{false};
        std::atomic<bool> m_Show{false};
        Microsoft::WRL::ComPtr<IDXGISwapChain2> m_Surface;
        Microsoft::WRL::ComPtr<ID3D11Texture2D> m_BackBuffer;
        Microsoft::WRL::ComPtr<ID3D11DeviceContext> m_Context;
        HANDLE m_Ready = nullptr;
        uint64_t m_NextPresentUs = 0;
        uint64_t m_LastRevision = 0;
        uint64_t m_PresentIntervalUs = 1000000ULL / 60;
        uint64_t m_LastPresentUs = 0;
        uint64_t m_SubmitEstimateUs = 0;
        uint64_t m_LastProgressUs = 0;
        uint64_t m_Presents = 0;
        uint64_t m_Busy = 0;
        uint64_t m_PresentUs = 0;
    };
}
