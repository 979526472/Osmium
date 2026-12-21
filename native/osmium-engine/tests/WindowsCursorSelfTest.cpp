// Build with WindowsCursor.cpp, user32.lib, gdi32.lib and cabinet.lib.
#include "HostCapture.h"
#include "OsmiumTransport.h"
#include "WindowsCursor.h"

#include <array>
#include <cstdio>
#include <cstdlib>

using namespace osmium;

namespace
{
    std::vector<std::vector<uint8_t>> packets;

    void Check(bool ok, int line)
    {
        if (ok) return;
        std::fprintf(stderr, "Cursor check failed on line %d\n", line);
        std::exit(1);
    }
}

#define CHECK(condition) Check((condition), __LINE__)

// Loop back the application packets without starting a network session.
OsmiumTransport::OsmiumTransport(bool ipv6) : m_EnableIPv6Direct(ipv6) {}
OsmiumTransport::~OsmiumTransport() = default;
bool OsmiumTransport::SendEncrypted(proto::AppPacketType type, const void* data, size_t size)
{
    CHECK(type == proto::AppPacketType::HostCursorImage);
    const auto* bytes = static_cast<const uint8_t*>(data);
    packets.emplace_back(bytes, bytes + size);
    packets.back()[0] = static_cast<uint8_t>(type);
    return true;
}

int main()
{
    static_assert(cursor::UsesLocalCursor(0) && !cursor::UsesLocalCursor(1) && cursor::UsesLocalCursor(2));
    OsmiumTransport transport;
    cursor::ImageSender sender;
    cursor::ImageReceiver receiver;
    CHECK(cursor::SystemShapeId(nullptr) == proto::kCursorShapeHidden);

    // A private cross with no standard shape ID must not turn into the fallback arrow.
    std::array<uint8_t, 128> mask{}, invert{};
    mask.fill(0xff);
    for (int i = 0; i < 32; ++i) mask[i * 4 + 2] = 0x7f;
    std::fill_n(mask.begin() + 64, 4, 0);
    HCURSOR cross = CreateCursor(nullptr, 16, 16, 32, 32, mask.data(), invert.data());
    CHECK(cross != nullptr && !cursor::SystemShapeId(cross));
    sender.Update(transport, 1, cross, {}, 0, 0);
    CHECK(packets.size() == 1 && !(packets.front()[1] & proto::kCursorImageSmartMode));
    CHECK(!receiver.Receive(packets.front(), 1));
    CHECK(!receiver.Receive(packets.front(), 2));
    auto original = receiver.Receive(packets.front(), 0);
    CHECK(original && original->width == 32 && original->height == 32 && !original->hasColor);
    CHECK(original->hotX == 16 && original->hotY == 16 && original->pixels.size() == 256);
    CHECK(std::equal(mask.begin(), mask.end(), original->pixels.begin()));
    CHECK(receiver.HasImageFor(0) && !receiver.HasImageFor(2));

    packets.clear();
    sender.Update(transport, 10, cross, {}, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1 && !receiver.Receive(packets.front(), 0));
    CHECK(receiver.Receive(packets.front(), 2) == original);
    CHECK(!receiver.Receive(packets.front(), 2));
    CHECK(receiver.HasImageFor(2) && !receiver.HasImageFor(0));

    // DXGI can change the actual bitmap without changing either the handle or ID.
    packets.clear();
    std::array<uint8_t, 256> planes{};
    std::copy(mask.begin(), mask.end(), planes.begin());
    planes[128] = 0x80;
    CapturedCursorShape shape{{DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MONOCHROME, 32, 64, 4, {16, 16}}, planes, 1};
    sender.Update(transport, 20, cross, shape, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto changed = receiver.Receive(packets.front(), 2);
    CHECK(changed && changed->pixels.size() == 256 && changed->pixels[128] == 0x80);
    packets.clear();
    sender.Update(transport, 100, cross, shape, receiver.GetReceivedRevision(), 2);
    CHECK(packets.empty());

    // Receive multiple color chunks out of order with a duplicate.
    std::vector<uint8_t> color(32 * 32 * 4);
    uint32_t value = 7;
    for (size_t i = 0; i < color.size(); ++i)
    {
        value = value * 1664525U + 1013904223U;
        color[i] = i % 4 == 3 ? 255 : static_cast<uint8_t>(value >> 24);
    }
    shape = {{DXGI_OUTDUPL_POINTER_SHAPE_TYPE_COLOR, 32, 32, 128, {8, 12}}, color, 2};
    sender.Update(transport, 110, cross, shape, receiver.GetReceivedRevision(), 2);
    sender.Update(transport, 120, cross, shape, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() >= 2);
    CHECK(!receiver.Receive(packets.back(), 2));
    for (size_t i = packets.size(); i > 1; --i) CHECK(!receiver.Receive(packets[i - 1], 2));
    auto rgb = receiver.Receive(packets.front(), 2);
    CHECK(rgb && rgb->hasColor && rgb->hotX == 8 && rgb->hotY == 12);
    CHECK(rgb->pixels.size() == color.size() + 128);
    CHECK(std::equal(color.begin(), color.end(), rgb->pixels.begin() + 128));
    // Row padding, partial alpha, and colour XOR are distinct wire formats.
    packets.clear();
    std::array<uint8_t, 24> rows{32, 96, 224, 128, 0, 0, 0, 0, 111, 222, 0, 0,
                                 80, 64, 12, 255, 0, 0, 0, 0, 111, 222, 0, 0};
    shape = {{DXGI_OUTDUPL_POINTER_SHAPE_TYPE_COLOR, 2, 2, 12, {0, 1}}, rows, 3};
    sender.Update(transport, 121, cross, shape, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto alpha = receiver.Receive(packets.front(), 2);
    CHECK(alpha && alpha->pixels.size() == 24 && alpha->pixels[0] == 0x40);
    CHECK(std::equal(rows.begin(), rows.begin() + 8, alpha->pixels.begin() + 8));
    CHECK(std::equal(rows.begin() + 12, rows.begin() + 20, alpha->pixels.begin() + 16));
    packets.clear();
    shape.info.Type = DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MASKED_COLOR;
    shape.generation++;
    rows[3] = 0;
    sender.Update(transport, 122, cross, shape, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto masked = receiver.Receive(packets.front(), 2);
    CHECK(masked && !masked->pixels[0] && masked->pixels[4] == 0x80);
    CHECK(masked->pixels[16] == 80 && !masked->pixels[19]);
    // A doubled hardware cursor must not enlarge either AND or XOR on the wire.
    packets.clear();
    std::array<uint8_t, 1024> doubled{};
    for (int y = 0; y < 64; ++y)
    for (int x = 0; x < 64; ++x)
        if (mask[(y / 2) * 4 + x / 16] & (0x80 >> ((x / 2) % 8)))
            doubled[y * 8 + x / 8] |= (0x80 >> (x % 8));
    shape = {{DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MONOCHROME, 64, 128, 8, {32, 32}}, doubled, 5};
    sender.Update(transport, 123, cross, shape, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto restoredCross = receiver.Receive(packets.front(), 2);
    CHECK(restoredCross == original);
    DestroyCursor(cross);

    // A real Win32 private cursor must retain its straight RGB, alpha, top row and hotspot.
    BITMAPINFO dib{};
    dib.bmiHeader = {sizeof(BITMAPINFOHEADER), 32, -32, 1, 32, BI_RGB};
    DWORD* bits = nullptr;
    HBITMAP bitmap = CreateDIBSection(nullptr, &dib, DIB_RGB_COLORS, reinterpret_cast<void**>(&bits), nullptr, 0);
    CHECK(bitmap && bits);
    std::fill_n(bits, 1024, 0);
    bits[1] = 0x80e06020;
    bits[1023] = 0xff123456;
    mask.fill(0xff);
    mask[0] = 0xbf;
    mask[127] = 0xfe;
    ICONINFO info{FALSE, 1, 0, CreateBitmap(32, 32, 1, 1, mask.data()), bitmap};
    auto custom = reinterpret_cast<HCURSOR>(CreateIconIndirect(&info));
    CHECK(custom != nullptr);
    DeleteObject(info.hbmMask);
    DeleteObject(bitmap);
    packets.clear();
    sender.Update(transport, 124, custom, {}, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto gdi = receiver.Receive(packets.front(), 2);
    CHECK(gdi && gdi->hasColor && gdi->width == 32 && gdi->hotX == 1 && !gdi->hotY);
    CHECK(gdi->pixels[132] == 32 && gdi->pixels[133] == 96 && gdi->pixels[134] == 224 && gdi->pixels[135] == 128);
    CHECK(gdi->pixels.back() == 255 && gdi->pixels[gdi->pixels.size() - 4] == 0x56);
    // DWM can double the backing pixels and premultiply the live frame.
    std::vector<uint32_t> enlarged(64 * 64);
    for (int i : {0, 1, 64, 65})
    {
        enlarged[2 + i] = 0x80703010;
        enlarged[62 * 64 + 62 + i] = 0xff123456;
    }
    shape = {{DXGI_OUTDUPL_POINTER_SHAPE_TYPE_COLOR, 64, 64, 256, {2, 0}},
             {reinterpret_cast<const uint8_t*>(enlarged.data()), enlarged.size() * 4}, 6};
    packets.clear();
    sender.Deactivate();
    sender.Update(transport, 125, custom, shape, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto restoredColor = receiver.Receive(packets.front(), 2);
    CHECK(restoredColor == gdi);

    // A changed frame with the same handle must win over a stale GDI image.
    packets.clear();
    enlarged[2] = 0x80402010;
    ++shape.generation;
    sender.Update(transport, 126, custom, shape, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto animated = receiver.Receive(packets.front(), 2);
    CHECK(animated && animated->width == 64 && animated->hotX == 2);
    CHECK(animated->pixels[520] == 32 && animated->pixels[521] == 64 &&
          animated->pixels[522] == 128 && animated->pixels[523] == 128);
    std::puts("Source recovery for doubled masks and BGRA, animation and premultiplied edges passed");
    DestroyCursor(custom);
    std::puts("DXGI colour and XOR, GDI straight BGRA and hotspot round trips passed");

    packets.clear();
    sender.Update(transport, 130, nullptr, {}, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto hidden = receiver.Receive(packets.front(), 2);
    CHECK(hidden && hidden->shapeId == proto::kCursorShapeHidden && hidden->pixels.empty());
    packets.clear();
    sender.Update(transport, 140, LoadCursorW(nullptr, IDC_SIZEWE), {}, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    auto resize = receiver.Receive(packets.front(), 2);
    CHECK(resize && resize->shapeId == 32644 && resize->pixels.empty());

    // A lost change is retried until acknowledged. A later mode switch must
    // send a new revision even if the displayed bitmap is identical.
    packets.clear();
    const auto hand = LoadCursorW(nullptr, IDC_HAND);
    sender.Update(transport, 150, hand, {}, receiver.GetReceivedRevision(), 2);
    sender.Update(transport, 209, hand, {}, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 1);
    sender.Update(transport, 210, hand, {}, receiver.GetReceivedRevision(), 2);
    CHECK(packets.size() == 2 && packets.front() == packets.back());
    CHECK(receiver.Receive(packets.back(), 2).has_value());
    packets.clear();
    sender.Update(transport, 350, hand, {}, receiver.GetReceivedRevision(), 2);
    CHECK(packets.empty());
    sender.Update(transport, 360, hand, {}, receiver.GetReceivedRevision(), 0);
    CHECK(packets.size() == 1 && receiver.Receive(packets.front(), 0));
    std::puts("Windows cursor self-test passed");
}
