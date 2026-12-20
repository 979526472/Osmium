#pragma once

#include "OsmiumCommon.h"
#include <d3d11.h>
#include <memory>

namespace osmium
{
    class HostMonitorCapture
    {
    public:
        HostMonitorCapture();
        ~HostMonitorCapture();
        HRESULT Start(ID3D11Device* device, const RECT& bounds, const std::wstring& deviceName, bool hdr);
        HRESULT Acquire(IDXGIResource** resource);
        bool Active() const { return m_State != nullptr; }
        void Stop();

    private:
        struct State;
        std::unique_ptr<State> m_State;
    };
}
