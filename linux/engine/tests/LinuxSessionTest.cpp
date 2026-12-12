#include "LinuxFrameSink.h"
#include "OsmiumMobileApi.h"
#include "OsmiumProtocol.h"

#include <X11/Xlib.h>
#include <X11/keysym.h>

#include <array>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <memory>
#include <thread>
#include <utility>
#include <vector>

extern "C" {
int32_t OsmiumLinux_StartHostConfigured(void*, const uint8_t*, int32_t, int32_t,
    void**, const int32_t*, const char*);
int32_t OsmiumLinux_HostStatus(void*);
void OsmiumLinux_StopHost(void*);
}

using namespace std::chrono_literals;
using namespace osmium::mobile;

namespace {
using Transport = std::unique_ptr<void, decltype(&OsmiumMobile_DestroyTransport)>;
namespace proto = osmium::proto;
using Type = proto::AppPacketType;
constexpr std::array<uint8_t, 16> token{1};
constexpr std::array<uint8_t, 32> key{2};
constexpr std::array<uint8_t, 32> tag{3};
constexpr size_t packetHeaderSize = sizeof(proto::AppPacketHeader);

Transport OpenTransport(bool host) {
    void* handle = nullptr;
    char candidates[64]{};
    if (!OsmiumMobile_CreateTransport(nullptr, 0, &handle, candidates, sizeof(candidates)))
        return {nullptr, OsmiumMobile_DestroyTransport};
    Transport transport(handle, OsmiumMobile_DestroyTransport);
    if (host) OsmiumMobile_SetTransportHostRole(handle);
    if (!OsmiumMobile_SetTransportKey(handle, key.data()) ||
        !OsmiumMobile_EnableRelay(handle, token.data(), "test")) transport.reset();
    return transport;
}

int ReadRelayPacket(void* from, auto& batch) {
    int droppable = 0;
    const int len = OsmiumMobile_PollRelayOutgoing(from, batch.data() + 2, batch.size() - 2, &droppable);
    if (len <= 0) return 0;
    batch[0] = static_cast<uint8_t>(len);
    batch[1] = static_cast<uint8_t>(len >> 8);
    return len + 2;
}

void Forward(void* from, void* to) {
    std::array<uint8_t, 32768> batch{};
    for (int i = 0; i < 64; ++i) {
        const int len = ReadRelayPacket(from, batch);
        if (len <= 0) break;
        OsmiumMobile_PushRelayBatch(to, batch.data(), len);
    }
}

bool WaitFor(const auto& condition) {
    const auto expires = std::chrono::steady_clock::now() + 5s;
    do {
        if (condition()) return true;
        std::this_thread::sleep_for(10ms);
    } while (std::chrono::steady_clock::now() < expires);
    return false;
}

bool Check(bool ok, const char* description) {
    std::fprintf(ok ? stdout : stderr, "%s %s\n", ok ? "PASS" : "FAIL", description);
    return ok;
}

bool SendPacket(void* transport, Type type, const auto& packet) {
    const auto* body = reinterpret_cast<const uint8_t*>(&packet) + packetHeaderSize;
    return OsmiumMobile_TransportSendPacket(transport, static_cast<uint8_t>(type), body,
        sizeof(packet) - packetHeaderSize) == 1;
}

bool SendMouseMove(void* client, bool absolute, float x, float y) {
    proto::InputMouseMovePayload move{};
    move.isAbsolute = absolute;
    move.xOrDeltaX = x;
    move.yOrDeltaY = y;
    return SendPacket(client, Type::InputMouseMove, move);
}

bool CheckPingDuringCaptureStall(Display* display, void* client) {
    // Xvfb stops servicing the capture connection while this connection holds the server grab.
    XGrabServer(display);
    XSync(display, False);
    bool sent = true;
    for (int i = 0; i < 32; ++i) {
        sent &= SendMouseMove(client, true, static_cast<float>(i) / 32, 0.25f);
        std::this_thread::sleep_for(8ms);
    }
    proto::PingPongPayload ping{};
    ping.timestampUs = 1234567;
    const auto start = std::chrono::steady_clock::now();
    sent &= SendPacket(client, Type::Ping, ping);
    bool replied = false;
    while (sent && !replied && std::chrono::steady_clock::now() - start < 600ms) {
        uint8_t type = 0;
        int32_t size = 0;
        proto::PingPongPayload pong{};
        auto* body = reinterpret_cast<uint8_t*>(&pong) + packetHeaderSize;
        replied = OsmiumMobile_TransportReceivePacket(client, &type, body,
                      sizeof(pong) - packetHeaderSize, 20, &size) == 1 &&
                  type == static_cast<uint8_t>(Type::Pong) && size == sizeof(pong) - packetHeaderSize &&
                  pong.timestampUs == ping.timestampUs;
    }
    const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now() - start);
    XUngrabServer(display);
    XSync(display, False);
    std::printf("Ping with X11 capture paused and mouse input active: %lld ms\n",
        static_cast<long long>(elapsed.count()));
    return Check(replied, "mouse traffic and stalled X11 capture do not delay the ping response");
}

std::pair<int, int> PointerPosition(Display* display) {
    Window root{}, child{};
    int x{}, y{}, localX{}, localY{};
    unsigned mask{};
    XQueryPointer(display, DefaultRootWindow(display), &root, &child, &x, &y, &localX, &localY, &mask);
    return {x, y};
}

bool AppendRelayPacket(void* from, std::vector<uint8_t>& batch) {
    std::array<uint8_t, 256> packet{};
    const int len = ReadRelayPacket(from, packet);
    batch.insert(batch.end(), packet.begin(), packet.begin() + len);
    return len > 0;
}

bool CheckMouseCoalescing(Display* display, void* client, void* server) {
    const int screen = DefaultScreen(display);
    const int right = DisplayWidth(display, screen) - 1;
    const int bottom = DisplayHeight(display, screen) - 1;
    std::vector<uint8_t> anchor;
    if (!SendMouseMove(client, true, 0.5f, 0.125f) || !AppendRelayPacket(client, anchor)) return false;
    OsmiumMobile_PushRelayBatch(server, anchor.data(), anchor.size());
    // Earlier moves issued during the server grab may still be reaching Xvfb.
    if (!Check(WaitFor([&] { return PointerPosition(display) == std::pair{right / 2, bottom / 8}; }),
               "pointer settled before the coalescing test")) return false;
    XSelectInput(display, DefaultRootWindow(display), PointerMotionMask | ButtonPressMask);
    XSync(display, False);

    // Hold one old sample for late delivery, and omit the next sample entirely.
    std::vector<uint8_t> delayed, discarded, burst;
    if (!SendMouseMove(client, true, 0.05f, 0.05f) || !AppendRelayPacket(client, delayed) ||
        !SendMouseMove(client, true, 0.1f, 0.1f) || !AppendRelayPacket(client, discarded)) return false;
    for (int i = 0; i < 32; ++i) {
        const float position = 0.25f + static_cast<float>(i) / 64;
        if (!SendMouseMove(client, true, position, position) || !AppendRelayPacket(client, burst)) return false;
    }
    if (!SendMouseMove(client, true, 0.75f, 0.75f) || !AppendRelayPacket(client, burst)) return false;
    const auto burstSentAt = std::chrono::steady_clock::now();
    OsmiumMobile_PushRelayBatch(server, burst.data(), burst.size());

    const std::pair<int, int> target{right * 3 / 4, bottom * 3 / 4};
    if (!Check(WaitFor([&] { return PointerPosition(display) == target; }),
               "mouse reaches the newest position with a lost sample")) return false;
    XEvent event{};
    int motionEvents = 0;
    while (XCheckTypedEvent(display, MotionNotify, &event)) ++motionEvents;
    // Allow for the first immediate move and the final move observed by the polling client.
    const auto maxMotionEvents = (std::chrono::steady_clock::now() - burstSentAt) / 16ms + 2;
    std::printf("%d X11 motion events from 33 absolute mouse samples\n", motionEvents);
    if (!Check(motionEvents > 0 && motionEvents <= maxMotionEvents && motionEvents < 33,
               "queued absolute positions are coalesced at the configured rate")) return false;

    // The old packet must not move the pointer back. Both newer relative deltas precede the click.
    proto::InputMouseButtonPayload button{};
    button.button = 1;
    button.isDown = 1;
    if (!SendMouseMove(client, false, 8, 4) || !AppendRelayPacket(client, delayed) ||
        !SendMouseMove(client, false, -3, 2) || !AppendRelayPacket(client, delayed) ||
        !SendPacket(client, Type::InputMouseButton, button) || !AppendRelayPacket(client, delayed)) return false;
    button.isDown = 0;
    if (!SendPacket(client, Type::InputMouseButton, button) || !AppendRelayPacket(client, delayed)) return false;
    OsmiumMobile_PushRelayBatch(server, delayed.data(), delayed.size());
    return Check(WaitFor([&] { return XCheckTypedEvent(display, ButtonPress, &event); }) &&
        event.xbutton.x_root == target.first + 5 && event.xbutton.y_root == target.second + 6,
        "a late absolute position is ignored and relative movement is applied before the click");
}

bool KeyIsDown(Display* display) {
    char keys[32]{};
    XQueryKeymap(display, keys);
    const auto code = XKeysymToKeycode(display, XK_a);
    return (keys[code / 8] & (1 << (code % 8))) != 0;
}

bool RunSession(Display* display, bool viewOnly, bool validCode, int codec,
                int displayIndex = 0, const char* monitor = nullptr) {
    const auto server = OpenTransport(true);
    const auto client = OpenTransport(false);
    if (!Check(server && client, "relay transports")) return false;
    const auto forwardPackets = [&](std::stop_token stopped) {
        while (!stopped.stop_requested()) {
            Forward(server.get(), client.get());
            Forward(client.get(), server.get());
            std::this_thread::sleep_for(1ms);
        }
    };
    std::jthread bridge(forwardPackets);
    const int32_t limits[8] = {displayIndex};
    void* hostPtr = nullptr;
    int32_t started = 0;
    std::thread accept([&] {
        started = OsmiumLinux_StartHostConfigured(server.get(), tag.data(),
            4 | (viewOnly ? 1 : 0), 10000, &hostPtr, limits, monitor);
    });
    OsmiumMobileClientConfig config{};
    config.desiredWidth = 640;
    config.desiredHeight = 480;
    config.desiredFps = 30;
    config.desiredBitrateKbps = 1000;
    config.codecPreference = codec;
    const std::array<uint8_t, 32> wrongTag{4};
    char error[128]{};
    const int32_t authenticated = OsmiumMobile_AuthenticateClient(client.get(),
        validCode ? tag.data() : wrongTag.data(), &config, 10000, error, sizeof(error));
    accept.join();
    std::unique_ptr<void, decltype(&OsmiumLinux_StopHost)> host(hostPtr, OsmiumLinux_StopHost);
    if (!validCode) return Check(authenticated != 1 && started == -1 && !host, "incorrect access code rejected");
    if (!Check(authenticated == 1 && started == 1 && host, "authenticated Linux host")) {
        std::fprintf(stderr, "Client result=%d host result=%d error=%s\n", authenticated, started, error);
        return false;
    }
    if (!viewOnly) {
        if (!Check(WaitFor([&] { return OsmiumLinux_HostStatus(host.get()) == 1; }), "Linux video started") ||
            !CheckPingDuringCaptureStall(display, client.get())) return false;
        bridge.request_stop();
        bridge.join();
        if (!CheckMouseCoalescing(display, client.get(), server.get())) return false;
        bridge = std::jthread(forwardPackets);
        if (!SendPacket(client.get(), Type::VideoIdrRequest, proto::AppPacketHeader{})) return false;
    }

    std::atomic<int> rendered{0};
    const auto sink = RegisterLinuxFrameSink([](void* data) {
        static_cast<std::atomic<int>*>(data)->fetch_add(1);
    }, &rendered);
    void* sessionPtr = nullptr;
    const auto startResult = OsmiumMobile_StartSession(client.get(), sink, &config, &sessionPtr);
    std::unique_ptr<void, decltype(&OsmiumMobile_StopSession)> session(sessionPtr, OsmiumMobile_StopSession);
    const bool gotFrame = startResult == 1 && WaitFor([&] { return rendered.load() > 0; });
    const auto frame = CopyLinuxPixelFrame(sink);
    UnregisterLinuxFrameSink(sink);
    if (!Check(gotFrame && frame && frame->width == 640 && frame->height == 480,
            "captured X11 screen and decoded RGBA frame")) return false;
    const auto offset = (frame->height / 4 * frame->width + frame->width / 4) * 4;
    if (!Check(frame->rgba[offset] > 140 && frame->rgba[offset + 1] < 100 &&
               frame->rgba[offset + 2] < 100, "captured screen color")) return false;

    OsmiumMobileStats stats{};
    OsmiumMobile_GetStats(session.get(), &stats);
    if (!Check(stats.codecId == static_cast<uint32_t>(codec), "requested encoder and decoder negotiated")) return false;

    auto root = DefaultRootWindow(display);
    XWarpPointer(display, None, root, 0, 0, 0, 0, 1, 1);
    XSync(display, False);
    OsmiumMobile_SendMouseMove(session.get(), 1, 0.75f, 0.75f);
    OsmiumMobile_SendKey(session.get(), 'A', 0x1e, 1, 0);
    const auto moved = [&] {
        const auto [x, y] = PointerPosition(display);
        return x > 100 && y > 100;
    };
    bool inputPassed;
    if (viewOnly) {
        std::this_thread::sleep_for(300ms);
        inputPassed = Check(!moved() && !KeyIsDown(display), "view-only session leaves local input alone");
    } else {
        inputPassed = Check(WaitFor([&] { return moved() && KeyIsDown(display); }), "remote X11 keyboard and mouse");
    }
    host.reset();
    return Check(!KeyIsDown(display), "held remote key released at disconnect") && inputPassed;
}
} // namespace

int main() {
    if (!XInitThreads()) return 1;
    std::unique_ptr<Display, decltype(&XCloseDisplay)> display(XOpenDisplay(nullptr), XCloseDisplay);
    if (!Check(display != nullptr, "isolated X11 display")) return 1;
    auto* connection = display.get();
    const auto root = DefaultRootWindow(connection);
    XSetWindowBackground(connection, root, 0xd02010);
    XClearWindow(connection, root);
    XSync(connection, False);
    return RunSession(connection, false, false, 1) &&
           RunSession(connection, true, true, 1, 999) &&
           RunSession(connection, true, true, 1, -1, "missing-monitor") &&
           RunSession(connection, false, true, 1) &&
           RunSession(connection, true, true, 2) ? 0 : 1;
}
