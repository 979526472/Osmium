#include "X11Desktop.h"
#include "X11Clipboard.h"

#include <X11/Xlib-xcb.h>
#include <X11/extensions/XTest.h>
#include <X11/extensions/Xfixes.h>
#include <X11/extensions/Xrandr.h>
#include <X11/keysym.h>
#include <xcb/xcb.h>
#include <xcb/shm.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <string>
#include <string_view>
#include <sys/ipc.h>
#include <sys/shm.h>

namespace osmium::linux_desktop {

bool IsWaylandSession() {
    const char* type = std::getenv("XDG_SESSION_TYPE");
    if (type && std::string_view(type) == "x11") return false;
    return (type && std::string_view(type) == "wayland") || std::getenv("WAYLAND_DISPLAY");
}

namespace {
constexpr unsigned mouseButtons[] = {1, 2, 3, 8, 9};

KeySym WindowsKey(uint16_t vk, bool extended) {
    if (vk >= 'A' && vk <= 'Z') return XK_a + vk - 'A';
    if (vk >= '0' && vk <= '9') return XK_0 + vk - '0';
    if (vk >= 0x60 && vk <= 0x69) return XK_KP_0 + vk - 0x60;
    if (vk >= 0x70 && vk <= 0x87) return XK_F1 + vk - 0x70;
    switch (vk) {
    case 0x08: return XK_BackSpace;
    case 0x09: return XK_Tab;
    case 0x0d: return extended ? XK_KP_Enter : XK_Return;
    case 0x10: case 0xa0: return XK_Shift_L;
    case 0xa1: return XK_Shift_R;
    case 0x11: return extended ? XK_Control_R : XK_Control_L;
    case 0xa2: return XK_Control_L;
    case 0xa3: return XK_Control_R;
    case 0x12: return extended ? XK_Alt_R : XK_Alt_L;
    case 0xa4: return XK_Alt_L;
    case 0xa5: return XK_Alt_R;
    case 0x13: return XK_Pause;
    case 0x14: return XK_Caps_Lock;
    case 0x1b: return XK_Escape;
    case 0x20: return XK_space;
    case 0x21: return XK_Page_Up;
    case 0x22: return XK_Page_Down;
    case 0x23: return XK_End;
    case 0x24: return XK_Home;
    case 0x25: return XK_Left;
    case 0x26: return XK_Up;
    case 0x27: return XK_Right;
    case 0x28: return XK_Down;
    case 0x2c: return XK_Print;
    case 0x2d: return XK_Insert;
    case 0x2e: return XK_Delete;
    case 0x5b: return XK_Super_L;
    case 0x5c: return XK_Super_R;
    case 0x5d: return XK_Menu;
    case 0x6a: return XK_KP_Multiply;
    case 0x6b: return XK_KP_Add;
    case 0x6d: return XK_KP_Subtract;
    case 0x6e: return XK_KP_Decimal;
    case 0x6f: return XK_KP_Divide;
    case 0x90: return XK_Num_Lock;
    case 0x91: return XK_Scroll_Lock;
    case 0xba: return XK_semicolon;
    case 0xbb: return XK_equal;
    case 0xbc: return XK_comma;
    case 0xbd: return XK_minus;
    case 0xbe: return XK_period;
    case 0xbf: return XK_slash;
    case 0xc0: return XK_grave;
    case 0xdb: return XK_bracketleft;
    case 0xdc: return XK_backslash;
    case 0xdd: return XK_bracketright;
    case 0xde: return XK_apostrophe;
    case 0xe2: return XK_less;
    default: return NoSymbol;
    }
}

AVPixelFormat PixelFormat(const Visual& visual, int bits, bool littleEndian) {
    if (visual.red_mask == 0xff0000 && visual.green_mask == 0xff00 && visual.blue_mask == 0xff) {
        if (bits == 32) return littleEndian ? AV_PIX_FMT_BGR0 : AV_PIX_FMT_0RGB;
        if (bits == 24) return littleEndian ? AV_PIX_FMT_BGR24 : AV_PIX_FMT_RGB24;
    }
    if (visual.red_mask == 0xf800 && visual.green_mask == 0x7e0 && visual.blue_mask == 0x1f && bits == 16)
        return littleEndian ? AV_PIX_FMT_RGB565LE : AV_PIX_FMT_RGB565BE;
    return AV_PIX_FMT_NONE;
}

void DrawCursor(DesktopFrame& frame, const DisplayInfo& screen, const XFixesCursorImage& cursor) {
    if (frame.format != AV_PIX_FMT_BGR0) return;
    const int x = cursor.x - cursor.xhot - screen.x;
    const int y = cursor.y - cursor.yhot - screen.y;
    for (int row = std::max(0, -y); row < std::min<int>(cursor.height, screen.height - y); ++row) {
        for (int col = std::max(0, -x); col < std::min<int>(cursor.width, screen.width - x); ++col) {
            const auto argb = cursor.pixels[row * cursor.width + col];
            const auto inverseAlpha = 255 - ((argb >> 24) & 255);
            auto* pixel = frame.pixels.data() + (y + row) * frame.stride + (x + col) * 4;
            for (int channel = 0; channel < 3; ++channel) {
                const auto source = (argb >> (channel * 8)) & 255;
                pixel[channel] = std::min<unsigned long>(255, source + pixel[channel] * inverseAlpha / 255);
            }
        }
    }
}
} // namespace

struct X11Desktop::Connection {
    ~Connection() {
        ReleaseShm();
        if (display) XCloseDisplay(display);
    }

    void ReleaseShm() {
        if (shmAttached) {
            const auto cookie = xcb_shm_detach_checked(xcb, shmSeg);
            std::free(xcb_request_check(xcb, cookie));
            shmAttached = false;
        }
        if (shmAddr) {
            shmdt(shmAddr);
            shmAddr = nullptr;
        }
        shmSize = 0;
        shmWidth = 0;
        shmHeight = 0;
    }

    bool EnsureShm(int width, int height) {
        if (shmAttached && shmWidth == width && shmHeight == height) return true;
        ReleaseShm();
        const int pad = padding;
        const int stride = ((width * bits + pad - 1) / pad) * (pad / 8);
        const size_t size = static_cast<size_t>(stride) * height;
        const int shmid = shmget(IPC_PRIVATE, size, IPC_CREAT | 0600);
        if (shmid < 0) return false;
        void* addr = shmat(shmid, nullptr, 0);
        if (addr == reinterpret_cast<void*>(-1)) {
            shmctl(shmid, IPC_RMID, nullptr);
            return false;
        }
        const auto seg = xcb_generate_id(xcb);
        xcb_generic_error_t* error = xcb_request_check(xcb, xcb_shm_attach_checked(xcb, seg, shmid, 0));
        if (error) {
            std::free(error);
            shmdt(addr);
            shmctl(shmid, IPC_RMID, nullptr);
            return false;
        }
        // The server keeps the segment alive until it detaches; removing the
        // name now means the kernel frees it once both sides are done.
        shmctl(shmid, IPC_RMID, nullptr);
        shmAddr = static_cast<char*>(addr);
        shmSize = size;
        shmSeg = seg;
        shmAttached = true;
        shmWidth = width;
        shmHeight = height;
        return true;
    }

    Display* display = nullptr;
    xcb_connection_t* xcb = nullptr;
    Window root = 0;
    int rootWidth = 0;
    int rootHeight = 0;
    int screen = 0;
    int bits = 0;
    int padding = 0;
    AVPixelFormat format = AV_PIX_FMT_NONE;
    bool test = false;
    bool fixes = false;
    bool monitors = false;
    bool shm = false;
    xcb_shm_seg_t shmSeg = 0;
    char* shmAddr = nullptr;
    size_t shmSize = 0;
    int shmWidth = 0;
    int shmHeight = 0;
    bool shmAttached = false;
};

X11Desktop::X11Desktop() = default;
X11Desktop::~X11Desktop() { ReleaseInput(); }

bool X11Desktop::Open() {
    if (IsWaylandSession()) return false;
    auto conn = std::make_unique<Connection>();
    conn->display = XOpenDisplay(nullptr);
    if (!conn->display) return false;
    auto* display = conn->display;
    conn->xcb = XGetXCBConnection(display);
    if (!conn->xcb || xcb_connection_has_error(conn->xcb)) return false;
    conn->screen = DefaultScreen(display);
    conn->root = RootWindow(display, conn->screen);
    XWindowAttributes attributes{};
    if (!XGetWindowAttributes(display, conn->root, &attributes)) return false;
    conn->rootWidth = attributes.width;
    conn->rootHeight = attributes.height;
    const auto* visual = DefaultVisual(display, conn->screen);
    const int depth = DefaultDepth(display, conn->screen);
    int count = 0;
    auto* formats = XListPixmapFormats(display, &count);
    for (int i = 0; i < count; ++i) {
        if (formats[i].depth != depth) continue;
        conn->bits = formats[i].bits_per_pixel;
        conn->padding = formats[i].scanline_pad;
        break;
    }
    XFree(formats);
    conn->format = PixelFormat(*visual, conn->bits, ImageByteOrder(display) == LSBFirst);
    if (conn->format == AV_PIX_FMT_NONE || !conn->padding) return false;
    int event = 0, error = 0, major = 0, minor = 0;
    conn->test = XTestQueryExtension(display, &event, &error, &major, &minor);
    conn->fixes = XFixesQueryExtension(display, &event, &error);
    conn->monitors = XRRQueryVersion(display, &major, &minor) && (major > 1 || (major == 1 && minor >= 5));
    const auto* shm = xcb_get_extension_data(conn->xcb, &xcb_shm_id);
    conn->shm = shm && shm->present;
    x_ = std::move(conn);
    return true;
}

bool X11Desktop::AllowsInput() const { return x_ && x_->test; }

std::vector<DisplayInfo> X11Desktop::Displays() {
    if (!x_) return {};
    auto* display = x_->display;
    XWindowAttributes root{};
    if (!XGetWindowAttributes(display, x_->root, &root)) return {};
    std::vector<DisplayInfo> result;
    if (x_->monitors) {
        int count = 0;
        auto* list = XRRGetMonitors(display, x_->root, True, &count);
        for (int i = 0; i < count; ++i) {
            const auto& monitor = list[i];
            const int x = std::max(0, monitor.x);
            const int y = std::max(0, monitor.y);
            const int width = std::min(root.width, monitor.x + monitor.width) - x;
            const int height = std::min(root.height, monitor.y + monitor.height) - y;
            if (width < 2 || height < 2) continue;
            auto* name = XGetAtomName(display, monitor.name);
            result.push_back({x, y, width, height, monitor.primary != 0, name ? name : ""});
            XFree(name);
        }
        if (list) XRRFreeMonitors(list);
    }
    if (result.empty() && root.width >= 2 && root.height >= 2)
        result.push_back({0, 0, root.width, root.height, true, {}});
    std::stable_sort(result.begin(), result.end(), [](const auto& a, const auto& b) {
        if (a.primary != b.primary) return a.primary;
        return a.x != b.x ? a.x < b.x : a.y < b.y;
    });
    return result;
}

bool X11Desktop::Capture(const DisplayInfo& screen, bool withCursor, DesktopFrame& frame) {
    if (!x_ || screen.width > 16384 || screen.height > 16384 ||
        static_cast<int64_t>(screen.width) * screen.height > 32 * 1024 * 1024) return false;
    frame.format = x_->format;
    const int pad = x_->padding;
    frame.stride = ((screen.width * x_->bits + pad - 1) / pad) * (pad / 8);
    const auto bytes = frame.stride * screen.height;
    bool captured = false;
    const bool insideRoot = screen.x >= 0 && screen.y >= 0 &&
        screen.x + screen.width <= x_->rootWidth && screen.y + screen.height <= x_->rootHeight;
    if (x_->shm && insideRoot && x_->EnsureShm(screen.width, screen.height)) {
        const auto cookie = xcb_shm_get_image(x_->xcb, x_->root,
            static_cast<int16_t>(screen.x), static_cast<int16_t>(screen.y),
            static_cast<uint16_t>(screen.width), static_cast<uint16_t>(screen.height),
            UINT32_MAX, XCB_IMAGE_FORMAT_Z_PIXMAP, x_->shmSeg, 0);
        xcb_generic_error_t* error = nullptr;
        const std::unique_ptr<xcb_shm_get_image_reply_t, decltype(&std::free)> reply(
            xcb_shm_get_image_reply(x_->xcb, cookie, &error), std::free);
        std::free(error);
        if (reply && reply->size >= static_cast<uint32_t>(bytes)) {
            frame.pixels.resize(bytes + 64);
            std::memcpy(frame.pixels.data(), x_->shmAddr, bytes);
            captured = true;
        }
    }
    if (!captured) {
        const auto cookie = xcb_get_image(x_->xcb, XCB_IMAGE_FORMAT_Z_PIXMAP, x_->root,
            screen.x, screen.y, screen.width, screen.height, UINT32_MAX);
        xcb_generic_error_t* error = nullptr;
        const std::unique_ptr<xcb_get_image_reply_t, decltype(&std::free)> reply(
            xcb_get_image_reply(x_->xcb, cookie, &error), std::free);
        std::free(error);
        if (!reply) return false;
        if (xcb_get_image_data_length(reply.get()) < bytes) return false;
        const auto* pixels = xcb_get_image_data(reply.get());
        frame.pixels.assign(pixels, pixels + bytes);
        frame.pixels.resize(bytes + 64);
    }
    if (withCursor && x_->fixes) {
        auto* cursor = XFixesGetCursorImage(x_->display);
        if (cursor) DrawCursor(frame, screen, *cursor);
        XFree(cursor);
    }
    return true;
}

void X11Desktop::Move(const DisplayInfo& screen, bool absolute, double x, double y) {
    if (!AllowsInput() || !std::isfinite(x) || !std::isfinite(y)) return;
    if (absolute) {
        x = screen.x + std::clamp(x, 0.0, 1.0) * (screen.width - 1);
        y = screen.y + std::clamp(y, 0.0, 1.0) * (screen.height - 1);
    } else {
        int rootX = screen.x, rootY = screen.y, localX = 0, localY = 0;
        Window root{}, child{};
        unsigned mask = 0;
        XQueryPointer(x_->display, x_->root, &root, &child, &rootX, &rootY, &localX, &localY, &mask);
        x += rootX;
        y += rootY;
    }
    const int targetX = std::clamp(x, static_cast<double>(screen.x), screen.x + screen.width - 1.0);
    const int targetY = std::clamp(y, static_cast<double>(screen.y), screen.y + screen.height - 1.0);
    XTestFakeMotionEvent(x_->display, x_->screen, targetX, targetY, CurrentTime);
    XFlush(x_->display);
}

void X11Desktop::Key(uint16_t vk, bool down, bool extended) {
    if (!AllowsInput() || vk >= keys_.size()) return;
    if (down && !keys_[vk]) keys_[vk] = XKeysymToKeycode(x_->display, WindowsKey(vk, extended));
    if (!keys_[vk]) return;
    XTestFakeKeyEvent(x_->display, keys_[vk], down, CurrentTime);
    XFlush(x_->display);
    if (!down) keys_[vk] = 0;
}

void X11Desktop::Text(const std::string& utf8) {
    if (!AllowsInput() || utf8.empty()) return;
    std::vector<uint32_t> codePoints;
    if (!DecodeUtf8(utf8, codePoints)) return;
    bool allMapped = true;
    for (uint32_t codePoint : codePoints) {
        if (!codePoint) { allMapped = false; break; }
        if (codePoint > 0xFFFF) { allMapped = false; break; }
        if (!XKeysymToKeycode(x_->display, static_cast<KeySym>(codePoint))) {
            allMapped = false;
            break;
        }
    }
    if (!allMapped) {
        // Characters without a keycode (CJK) go through the clipboard.
        if (!CopyTextToX11Clipboard(utf8)) return;
        Key(0x11, true);   // Ctrl
        Key(0x56, true);   // V
        Key(0x56, false);
        Key(0x11, false);
        return;
    }
    for (uint32_t codePoint : codePoints) {
        const KeySym symbol = static_cast<KeySym>(codePoint);
        const KeyCode code = XKeysymToKeycode(x_->display, symbol);
        if (!code) continue;
        bool needsShift = false;
        int levels = 0;
        KeySym* symbols = XGetKeyboardMapping(x_->display, code, 1, &levels);
        if (symbols) {
            if (levels > 1) needsShift = symbols[1] == symbol && symbols[0] != symbol;
            XFree(symbols);
        }
        const KeyCode shift = needsShift ? XKeysymToKeycode(x_->display, XK_Shift_L) : 0;
        if (shift) XTestFakeKeyEvent(x_->display, shift, True, CurrentTime);
        XTestFakeKeyEvent(x_->display, code, True, CurrentTime);
        XTestFakeKeyEvent(x_->display, code, False, CurrentTime);
        if (shift) XTestFakeKeyEvent(x_->display, shift, False, CurrentTime);
    }
    XFlush(x_->display);
}

void X11Desktop::Button(unsigned index, bool down) {
    if (!AllowsInput() || index >= buttons_.size() || buttons_[index] == down) return;
    buttons_[index] = down;
    XTestFakeButtonEvent(x_->display, mouseButtons[index], down, CurrentTime);
    XFlush(x_->display);
}

void X11Desktop::Scroll(int deltaX, int deltaY) {
    if (!AllowsInput()) return;
    auto send = [this](int delta, unsigned positive, unsigned negative) {
        if (!delta) return;
        const auto button = delta > 0 ? positive : negative;
        const int steps = std::clamp(std::abs(delta) / 120, 1, 10);
        for (int i = 0; i < steps; ++i) {
            XTestFakeButtonEvent(x_->display, button, True, CurrentTime);
            XTestFakeButtonEvent(x_->display, button, False, CurrentTime);
        }
    };
    send(deltaY, 4, 5);
    send(deltaX, 7, 6);
    XFlush(x_->display);
}

void X11Desktop::SyncInput(const uint8_t (&keys)[32], uint8_t mouseButtons) {
    for (uint16_t vk = 0; vk < keys_.size(); ++vk)
        if (keys_[vk] && !(keys[vk / 8] & (1u << (vk % 8)))) Key(vk, false);
    for (unsigned i = 0; i < buttons_.size(); ++i)
        if (buttons_[i] && !(mouseButtons & (1u << i))) Button(i, false);
}

void X11Desktop::ReleaseInput() {
    const uint8_t keys[32]{};
    SyncInput(keys, 0);
}

int X11Permissions() {
    X11Desktop desktop;
    return desktop.Open() ? 1 | (desktop.AllowsInput() ? 2 : 0) : 0;
}

std::vector<DisplayInfo> X11Displays() {
    X11Desktop desktop;
    return desktop.Open() ? desktop.Displays() : std::vector<DisplayInfo>{};
}

namespace {
class X11HostDesktop final : public HostDesktop {
public:
    bool Open(bool input) {
        return capture_.Open() && (!input || (input_.Open() && input_.AllowsInput()));
    }
    bool Available() const override { return true; }
    std::vector<DisplayInfo> Displays() override { return capture_.Displays(); }
    bool Capture(const DisplayInfo& display, bool cursor, DesktopFrame& frame) override {
        return capture_.Capture(display, cursor, frame);
    }
    void Move(const DisplayInfo& display, bool absolute, double x, double y) override {
        input_.Move(display, absolute, x, y);
    }
    void Key(uint16_t vk, uint16_t, bool down, bool extended) override { input_.Key(vk, down, extended); }
    void Text(const std::string& utf8) override { input_.Text(utf8); }
    void Button(unsigned index, bool down) override { input_.Button(index, down); }
    void Scroll(int x, int y) override { input_.Scroll(x, y); }
    void SyncInput(const uint8_t (&keys)[32], uint8_t buttons) override { input_.SyncInput(keys, buttons); }
    void ReleaseInput() override { input_.ReleaseInput(); }

private:
    X11Desktop capture_;
    X11Desktop input_;
};
} // namespace

std::unique_ptr<HostDesktop> OpenX11HostDesktop(bool input) {
    auto desktop = std::make_unique<X11HostDesktop>();
    if (!desktop->Open(input)) return nullptr;
    return desktop;
}

#ifndef OSMIUM_WAYLAND_HOST
std::unique_ptr<HostDesktop> OpenWaylandHostDesktop(bool) { return nullptr; }
int WaylandPermissions() { return 0; }
std::vector<DisplayInfo> WaylandDisplays() { return {}; }
void RequestWaylandPermissions(bool, bool, std::function<void(const char*)> reply) { reply("unsupported"); }
void ReleaseWaylandPermissions() {}
void SetWaylandPermissionChangedCallback(std::function<void()>) {}
#endif
} // namespace osmium::linux_desktop
