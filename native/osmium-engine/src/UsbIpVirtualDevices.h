#pragma once

#include "OsmiumCommon.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_set>
#include <vector>

namespace osmium
{
    struct VirtualMouseReport
    {
        uint8_t buttons = 0;
        int16_t dx = 0;
        int16_t dy = 0;
        int8_t wheel = 0;
        int8_t hwheel = 0;
    };

    struct VirtualGamepadReport
    {
        uint16_t buttonsMask = 0;
        uint8_t leftTrigger = 0;
        uint8_t rightTrigger = 0;
        int16_t leftThumbX = 0;
        int16_t leftThumbY = 0;
        int16_t rightThumbX = 0;
        int16_t rightThumbY = 0;
    };

    inline bool DecodeXusbRumbleReport(const uint8_t* data, size_t size, uint16_t& motors)
    {
        if (size != 8 || data[0] != 0 || data[1] != 8) return false;
        motors = static_cast<uint16_t>(data[3] | (data[4] << 8));
        return true;
    }

    // Wire InputGamepadPayload follows SDL axis polarity (negative Y = up);
    // Xbox 360 XUSB 20-byte interrupt-IN reports use XInput polarity (positive Y = up).
    inline void PackXusbInputReport(const VirtualGamepadReport& rpt, uint8_t out[20])
    {
        auto negateAxis = [](int16_t v) -> int16_t
        {
            return v == INT16_MIN ? INT16_MAX : static_cast<int16_t>(-v);
        };
        auto putLe16 = [](uint8_t* dst, int16_t v)
        {
            const auto u = static_cast<uint16_t>(v);
            dst[0] = static_cast<uint8_t>(u & 0xFFU);
            dst[1] = static_cast<uint8_t>((u >> 8) & 0xFFU);
        };
        memset(out, 0, 20);
        out[0] = 0x00;
        out[1] = 0x14;
        out[2] = static_cast<uint8_t>(rpt.buttonsMask & 0xFFU);
        out[3] = static_cast<uint8_t>((rpt.buttonsMask >> 8) & 0xFFU);
        out[4] = rpt.leftTrigger;
        out[5] = rpt.rightTrigger;
        putLe16(out + 6, rpt.leftThumbX);
        putLe16(out + 8, negateAxis(rpt.leftThumbY));
        putLe16(out + 10, rpt.rightThumbX);
        putLe16(out + 12, negateAxis(rpt.rightThumbY));
    }

    class UsbIpVirtualDevices
    {
    public:
        UsbIpVirtualDevices() = default;
        ~UsbIpVirtualDevices();

        UsbIpVirtualDevices(const UsbIpVirtualDevices&) = delete;
        UsbIpVirtualDevices& operator=(const UsbIpVirtualDevices&) = delete;

        static bool IsDriverAvailable();
        static bool EnsureDriverInstalled();
        static bool UninstallDriver();

        bool StartServer();
        void StopAll();

        bool StartVirtualInput(bool includeMouse);
        void StopVirtualInput();
        bool HasActiveHidConsumer() const { return m_MouseActive.load() && m_MouseHidReady.load(); }
        void PushMouseDelta(int16_t dx, int16_t dy);
        void PushMouseButton(uint8_t buttonMaskBit, bool isDown);
        void PushMouseWheel(int8_t wheel, int8_t hwheel);

        bool HasActiveKeyboardConsumer() const { return m_KeyboardActive.load() && m_KeyboardHidReady.load(); }
        bool PushKeyboardKey(uint8_t usage, bool isDown);

        bool SetVirtualMicEnabled(bool enabled);
        bool IsVirtualMicActive() const { return m_MicActive.load(); }
        void PushMicPcm48kStereo(const int16_t* samples, size_t frameCount);

        bool SetVirtualSpeakerEnabled(bool enabled);
        bool IsVirtualSpeakerActive() const { return m_SpeakerActive.load(); }
        size_t PopSpeakerPcm48kStereo(int16_t* outSamples, size_t maxFrames);
        bool IsHostPlaybackRoutedToVirtualSpeaker() const { return m_DefaultRenderSwitched.load(); }
        bool LastSpeakerRouteFailed() const { return m_LastSpeakerRouteFailed.load(); }

        static constexpr size_t kMaxVirtualGamepads = 4;
        bool SubmitGamepadState(uint8_t controllerIndex, bool connected, const VirtualGamepadReport& rpt);
        void SetVirtualGamepadEnabled(uint8_t controllerIndex, bool enabled);
        void ResetAllVirtualGamepads();
        uint16_t GetGamepadRumble(size_t slot) const { return m_GamepadRumble[slot].load(); }

    private:
        struct PendingMouseSubmit;
        class VirtualDeviceBase;
        class HidInputDevice;
        class XusbGamepadDevice;
        class Uac1AudioBase;
        class UacMicDevice;
        class UacSpeakerDevice;

        void AcceptLoop();
        void HandleClientSocket(SOCKET clientSock);

        bool AttachBusId(const char* busId, bool lowLatency, int& outPort, bool allowDriverInstall = true);
        void DetachPort(int& ioPort);
        void StopVirtualInputLocked();
        void DetachAllOsmiumPorts();

        bool SwitchDefaultPlaybackToVirtualSpeaker();
        void RestoreDefaultPlaybackDevice();
        static std::wstring FindVirtualAudioEndpointId(const wchar_t* friendlyMatch, bool isCapture);
        static bool SetDefaultAudioEndpoint(const std::wstring& deviceId);

        std::atomic<bool> m_ServerRunning{false};
        std::mutex m_ServerMutex;
        SOCKET m_ListenSock = INVALID_SOCKET;
        uint16_t m_ListenPort = 0;
        std::thread m_AcceptThread;

        std::mutex m_ConnThreadsMutex;
        std::vector<std::thread> m_ConnThreads;
        std::unordered_set<SOCKET> m_ConnSockets;

        std::mutex m_DeviceMutex;
        HidInputDevice* m_MouseDev = nullptr;
        HidInputDevice* m_KeyboardDev = nullptr;
        UacMicDevice* m_MicDev = nullptr;
        UacSpeakerDevice* m_SpeakerDev = nullptr;
        XusbGamepadDevice* m_GamepadDevs[kMaxVirtualGamepads]{};

        int m_MousePort = 0;
        int m_KeyboardPort = 0;
        int m_MicPort = 0;
        int m_SpeakerPort = 0;
        int m_GamepadPorts[kMaxVirtualGamepads]{};

        std::atomic<bool> m_MouseActive{false};
        std::atomic<bool> m_MouseHidReady{false};
        std::atomic<bool> m_KeyboardActive{false};
        std::atomic<bool> m_KeyboardHidReady{false};
        std::mutex m_InputAttachMutex;
        std::atomic<bool> m_MicActive{false};
        std::atomic<bool> m_SpeakerActive{false};
        std::atomic<bool> m_GamepadActive[kMaxVirtualGamepads]{};
        std::atomic<uint16_t> m_GamepadRumble[kMaxVirtualGamepads]{};
        uint8_t m_MouseButtons = 0;

        std::mutex m_GamepadAttachMutex;
        uint64_t m_GamepadRetryAfterMs[kMaxVirtualGamepads]{};
        bool m_GamepadLoggedUnavailable = false;

        std::mutex m_AudioPolicyMutex;
        std::wstring m_OriginalDefaultRenderId;
        std::atomic<bool> m_DefaultRenderSwitched{false};
        std::atomic<bool> m_LastSpeakerRouteFailed{false};
    };
}
