#include "OsmiumTransport.h"
#include "WindowsCursor.h"
#include "HostCapture.h"

#include <algorithm>
#include <array>
#include <cstdlib>
#include <cstring>
#include <utility>

namespace osmium::cursor
{
    namespace
    {
        constexpr size_t MaskStride(size_t width)
        {
            return ((width + 31U) / 32U) * 4U;
        }

        constexpr size_t ImageBytes(size_t width, size_t height, bool hasColor)
        {
            return height * (hasColor ? MaskStride(width) + width * 4U : MaskStride(width) * 2U);
        }

        bool ValidDimensions(size_t width, size_t height, size_t hotX, size_t hotY)
        {
            return width <= proto::kMaxCursorImageSide && height <= proto::kMaxCursorImageSide &&
                hotX < width && hotY < height;
        }

        struct CursorBitmaps
        {
            HDC dc = GetDC(nullptr);
            ICONINFO icon{};

            ~CursorBitmaps()
            {
                if (icon.hbmMask) DeleteObject(icon.hbmMask);
                if (icon.hbmColor) DeleteObject(icon.hbmColor);
                if (dc) ReleaseDC(nullptr, dc);
            }
        };

        struct MaskBitmapInfo
        {
            BITMAPINFOHEADER header{};
            RGBQUAD colors[2]{};
        };

        std::optional<Image> CaptureGdiCursor(HCURSOR cursor)
        {
            CursorBitmaps source;
            if (!source.dc || !GetIconInfo(cursor, &source.icon) || !source.icon.hbmMask) return std::nullopt;
            const bool hasColor = source.icon.hbmColor != nullptr;
            BITMAP mask{};
            BITMAP color{};
            if (GetObjectW(source.icon.hbmMask, sizeof(mask), &mask) != sizeof(mask) ||
                (hasColor && GetObjectW(source.icon.hbmColor, sizeof(color), &color) != sizeof(color)))
                return std::nullopt;

            const int width = mask.bmWidth;
            const int height = hasColor ? color.bmHeight : mask.bmHeight / 2;
            if (width <= 0 || height <= 0 || !ValidDimensions(width, height, source.icon.xHotspot, source.icon.yHotspot) ||
                (hasColor && color.bmWidth != width) || mask.bmHeight != height * (hasColor ? 1 : 2))
                return std::nullopt;

            const size_t stride = MaskStride(width);
            const int maskRows = mask.bmHeight;
            Image image{proto::kCursorShapeArrow, static_cast<uint16_t>(width), static_cast<uint16_t>(height),
                        static_cast<uint16_t>(source.icon.xHotspot), static_cast<uint16_t>(source.icon.yHotspot), hasColor};
            image.pixels.resize(ImageBytes(width, height, hasColor));
            MaskBitmapInfo maskInfo{};
            auto& header = maskInfo.header;
            header.biSize = sizeof(header);
            header.biWidth = width;
            header.biHeight = -maskRows;
            header.biPlanes = 1;
            header.biBitCount = 1;
            maskInfo.colors[1] = {255, 255, 255, 0};
            if (GetDIBits(source.dc, source.icon.hbmMask, 0, maskRows, image.pixels.data(),
                         reinterpret_cast<BITMAPINFO*>(&maskInfo), DIB_RGB_COLORS) != maskRows)
                return std::nullopt;

            if (hasColor)
            {
                auto* output = image.pixels.data() + stride * height;
                // Ask GDI for top-down, straight BGRA, including the alpha channel.
                // GetObject does not reliably retain the original DIB orientation.
                BITMAPV5HEADER format{};
                format.bV5Size = sizeof(format);
                format.bV5Width = width;
                format.bV5Height = -height;
                format.bV5Planes = 1;
                format.bV5BitCount = 32;
                format.bV5Compression = BI_BITFIELDS;
                format.bV5RedMask = 0x00ff0000;
                format.bV5GreenMask = 0x0000ff00;
                format.bV5BlueMask = 0x000000ff;
                format.bV5AlphaMask = 0xff000000;
                if (GetDIBits(source.dc, source.icon.hbmColor, 0, height, output,
                              reinterpret_cast<BITMAPINFO*>(&format), DIB_RGB_COLORS) != height)
                    return std::nullopt;
                // Legacy colour cursors carry AND/XOR data, not an alpha plane.
                if (color.bmBitsPixel < 32)
                    for (int i = 3; i < width * height * 4; i += 4) output[i] = 0;
            }
            return image;
        }

        std::optional<Image> CaptureDxgiCursor(const CapturedCursorShape& source)
        {
            if (source.pixels.empty()) return std::nullopt;
            const auto& info = source.info;
            const bool mono = info.Type == DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MONOCHROME;
            const bool maskedColor = info.Type == DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MASKED_COLOR;
            if (!mono && !maskedColor && info.Type != DXGI_OUTDUPL_POINTER_SHAPE_TYPE_COLOR) return std::nullopt;
            if (mono && (info.Height & 1U)) return std::nullopt;
            const size_t width = info.Width;
            const size_t height = mono ? info.Height / 2U : info.Height;
            if (!ValidDimensions(width, height, info.HotSpot.x, info.HotSpot.y)) return std::nullopt;

            const size_t stride = MaskStride(width);
            const size_t rowBytes = mono ? (width + 7U) / 8U : width * 4U;
            const size_t rows = mono ? height * 2U : height;
            if (info.Pitch < rowBytes || info.Pitch > source.pixels.size() / rows) return std::nullopt;

            Image image{proto::kCursorShapeArrow, static_cast<uint16_t>(width), static_cast<uint16_t>(height),
                        static_cast<uint16_t>(info.HotSpot.x), static_cast<uint16_t>(info.HotSpot.y), !mono};
            image.pixels.resize(ImageBytes(width, height, !mono));
            if (mono)
            {
                for (size_t row = 0; row < rows; ++row)
                    std::memcpy(image.pixels.data() + row * stride, source.pixels.data() + row * info.Pitch, rowBytes);
                return image;
            }

            for (size_t row = 0; row < height; ++row)
            {
                auto* maskRow = image.pixels.data() + row * stride;
                auto* colorRow = image.pixels.data() + stride * height + row * rowBytes;
                const auto* sourceRow = source.pixels.data() + row * info.Pitch;
                std::memcpy(colorRow, sourceRow, rowBytes);
                for (size_t x = 0; x < width; ++x)
                {
                    auto* pixel = colorRow + x * 4U;
                    const uint8_t alpha = pixel[3];
                    if ((maskedColor && alpha != 0) || (!maskedColor && alpha == 0))
                        maskRow[x / 8U] |= static_cast<uint8_t>(0x80U >> (x & 7U));
                    // In MASKED_COLOR the high byte selects XOR, not opacity.
                    if (maskedColor) pixel[3] = 0;
                }
            }
            return image;
        }

        // Desktop duplication can return a magnified copy of the cursor. Only
        // use the original handle's bitmap if it describes the current frame.
        // In particular, an animated HCURSOR may still point at its first frame.
        bool MatchesSource(const Image& frame, const Image& source, bool premultiplied)
        {
            if (frame.hasColor != source.hasColor || source.width > frame.width || source.height > frame.height)
                return false;

            const auto aligned = [](int a, int b, int sizeA, int sizeB)
            {
                // An enlarged hotspot can land anywhere inside its source cell.
                return a * sizeB / sizeA == b;
            };
            if (!aligned(frame.hotX, source.hotX, frame.width, source.width) ||
                !aligned(frame.hotY, source.hotY, frame.height, source.height))
                return false;

            const auto stride = MaskStride(frame.width);
            const auto sourceStride = MaskStride(source.width);
            const auto plane = stride * frame.height;
            const auto sourcePlane = sourceStride * source.height;
            bool hasOpacity = false;
            for (size_t y = 0; y < frame.height; ++y)
            for (size_t x = 0; x < frame.width; ++x)
            {
                const size_t sx = (2 * x + 1) * source.width / (2 * frame.width);
                const size_t sy = (2 * y + 1) * source.height / (2 * frame.height);
                if (!frame.hasColor)
                {
                    for (size_t p = 0; p < 2; ++p)
                    {
                        const auto a = frame.pixels[p * plane + y * stride + x / 8];
                        const auto b = source.pixels[p * sourcePlane + sy * sourceStride + sx / 8];
                        if (((a >> (7 - x % 8)) & 1) != ((b >> (7 - sx % 8)) & 1)) return false;
                    }
                    continue;
                }

                const auto* a = frame.pixels.data() + plane + (y * frame.width + x) * 4;
                const auto* b = source.pixels.data() + sourcePlane + (sy * source.width + sx) * 4;
                if (a[3] != b[3]) return false;
                if (a[3] == 0) continue;
                hasOpacity = true;
                for (int c = 0; c < 3; ++c)
                {
                    const int expected = premultiplied ? (b[c] * b[3] + 127) / 255 : b[c];
                    if (std::abs(expected - a[c]) > (premultiplied && b[3] != 255 ? 1 : 0)) return false;
                }
            }
            return !frame.hasColor || hasOpacity;
        }

        bool IsPremultiplied(const Image& frame)
        {
            // DXGI hardware colour pointers can be premultiplied. A component
            // above alpha proves that this provider delivered straight BGRA.
            const auto plane = MaskStride(frame.width) * frame.height;
            bool partial = false;
            for (size_t i = plane; i < frame.pixels.size(); i += 4)
            {
                const auto* p = frame.pixels.data() + i;
                if (p[3] == 0 || p[3] == 255) continue;
                if (std::max({p[0], p[1], p[2]}) > p[3]) return false;
                partial = true;
            }
            return partial;
        }

        void RestoreStraightAlpha(Image& frame)
        {
            const auto plane = MaskStride(frame.width) * frame.height;
            for (size_t i = plane; i < frame.pixels.size(); i += 4)
            {
                auto* p = frame.pixels.data() + i;
                if (p[3] == 0 || p[3] == 255) continue;
                for (int c = 0; c < 3; ++c)
                    p[c] = static_cast<uint8_t>((p[c] * 255 + p[3] / 2) / p[3]);
            }
        }

        size_t ChunkCount(size_t bytes)
        {
            return bytes == 0 ? 1 : (bytes - 1U) / proto::kCursorImageChunkBytes + 1U;
        }
    }

    std::optional<uint16_t> SystemShapeId(HCURSOR handle)
    {
        if (!handle) return proto::kCursorShapeHidden;
        for (const uint16_t id : kStdCursorIds)
            if (handle == LoadCursorW(nullptr, MAKEINTRESOURCEW(id))) return id;
        return std::nullopt;
    }

    ImageSender::~ImageSender()
    {
        if (m_Compressor) CloseCompressor(m_Compressor);
    }

    void ImageSender::Deactivate()
    {
        m_LastCapture = 0;
    }

    void ImageSender::SetImage(Image image)
    {
        if (m_LastCapture != 0 && image == m_Image) return;
        m_Image = std::move(image);
        m_Compressed.clear();
        if (m_Image.pixels.size() > 64)
        {
            if (!m_Compressor) CreateCompressor(COMPRESS_ALGORITHM_XPRESS_HUFF, nullptr, &m_Compressor);
            if (m_Compressor)
            {
                m_Compressed.resize(m_Image.pixels.size() - 1U);
                SIZE_T compressed = 0;
                if (Compress(m_Compressor, m_Image.pixels.data(), m_Image.pixels.size(), m_Compressed.data(),
                             m_Compressed.size(), &compressed))
                    m_Compressed.resize(compressed);
                else
                    m_Compressed.clear();
            }
        }
        ++m_Revision;
        m_NextChunk = 0;
        m_NextSend = 0;
        m_RetryMs = 60;
    }

    void ImageSender::Update(OsmiumTransport& transport, uint64_t now, HCURSOR cursor,
                             const CapturedCursorShape& capture, uint64_t receivedRevision, int32_t mode)
    {
        if (mode != m_Mode)
        {
            Deactivate();
            m_Mode = mode;
        }
        // DXGI generations identify complete frames, including animated cursors.
        // Only the GDI fallback needs a periodic refresh for a reused HCURSOR.
        if (m_LastCapture == 0 || cursor != m_Cursor ||
            (m_NextChunk == 0 && (capture.generation != m_SourceGeneration ||
                                  (m_RefreshGdi && now - m_LastCapture >= 120))))
        {
            m_RefreshGdi = false;
            if (auto id = SystemShapeId(cursor))
                SetImage(Image{*id});
            else
            {
                auto bitmap = CaptureDxgiCursor(capture);
                const char* path = "dxgi";
                if (!bitmap)
                {
                    path = "gdi";
                    m_RefreshGdi = true;
                    bitmap = CaptureGdiCursor(cursor);
                }
                else if (capture.info.Type != DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MASKED_COLOR)
                {
                    const bool premultiplied = bitmap->hasColor && IsPremultiplied(*bitmap);
                    auto source = CaptureGdiCursor(cursor);
                    if (source && (MatchesSource(*bitmap, *source, premultiplied) ||
                                   (premultiplied && MatchesSource(*bitmap, *source, false))))
                    {
                        path = "original";
                        bitmap = std::move(source);
                    }
                    else if (premultiplied)
                    {
                        // Preserve the live frame when no corresponding source exists.
                        RestoreStraightAlpha(*bitmap);
                        path = "dxgi-unpremultiply";
                    }
                }
                if (bitmap && (m_LastLog == 0 || now - m_LastLog >= 1000) &&
                    (m_LastCapture == 0 || *bitmap != m_Image))
                {
                    OSM_LOG_INFO("Host cursor bitmap mode=%d source=%s type=%u raw=%ux%u size=%ux%u hot=%u,%u",
                                 mode, path, capture.info.Type, capture.info.Width,
                                 capture.info.Type == DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MONOCHROME
                                     ? capture.info.Height / 2 : capture.info.Height,
                                 bitmap->width, bitmap->height, bitmap->hotX, bitmap->hotY);
                    m_LastLog = now;
                }
                SetImage(bitmap ? std::move(*bitmap) : Image{});
            }
            m_LastCapture = now;
            m_Cursor = cursor;
            m_SourceGeneration = capture.generation;
        }
        if (receivedRevision != m_Revision && now >= m_NextSend)
            Send(transport, now);
    }

    void ImageSender::Send(OsmiumTransport& transport, uint64_t now)
    {
        const auto& encoded = m_Compressed.empty() ? m_Image.pixels : m_Compressed;
        const size_t chunks = ChunkCount(encoded.size());
        proto::HostCursorImageHeader header{};
        header.hdr.flags = ModeFlag(m_Mode);
        if (m_Image.hasColor) header.hdr.flags |= proto::kCursorImageHasColor;
        if (!m_Compressed.empty()) header.hdr.flags |= proto::kCursorImageCompressed;
        header.revision = m_Revision;
        header.encodedBytes = static_cast<uint32_t>(encoded.size());
        header.shapeId = m_Image.shapeId;
        header.width = m_Image.width;
        header.height = m_Image.height;
        header.hotX = m_Image.hotX;
        header.hotY = m_Image.hotY;

        std::array<uint8_t, sizeof(header) + proto::kCursorImageChunkBytes> packet;
        for (unsigned sent = 0; sent < 4 && m_NextChunk < chunks; ++sent, ++m_NextChunk)
        {
            header.chunkIndex = m_NextChunk;
            const size_t offset = m_NextChunk * proto::kCursorImageChunkBytes;
            const size_t length = (std::min)(encoded.size() - offset, proto::kCursorImageChunkBytes);
            std::memcpy(packet.data(), &header, sizeof(header));
            if (length) std::memcpy(packet.data() + sizeof(header), encoded.data() + offset, length);
            if (!transport.SendEncrypted(proto::AppPacketType::HostCursorImage, packet.data(), sizeof(header) + length))
                break;
        }
        if (m_NextChunk == chunks)
        {
            m_NextChunk = 0;
            m_NextSend = now + m_RetryMs;
            m_RetryMs = (std::min)(m_RetryMs * 2U, 400U);
        }
    }

    ImageReceiver::~ImageReceiver()
    {
        if (m_Decompressor) CloseDecompressor(m_Decompressor);
    }

    std::optional<Image> ImageReceiver::Receive(std::span<const uint8_t> packet, int32_t mode)
    {
        proto::HostCursorImageHeader header{};
        if (packet.size() < sizeof(header)) return std::nullopt;
        std::memcpy(&header, packet.data(), sizeof(header));
        if (!UsesLocalCursor(mode) || header.revision <= m_ReceivedRevision || header.revision < m_Current.revision ||
            (header.hdr.flags & ~(proto::kCursorImageHasColor | proto::kCursorImageCompressed)) != ModeFlag(mode))
            return std::nullopt;

        const bool hasColor = (header.hdr.flags & proto::kCursorImageHasColor) != 0;
        const bool compressed = (header.hdr.flags & proto::kCursorImageCompressed) != 0;
        const size_t encodedBytes = header.encodedBytes;
        size_t rawBytes = 0;
        if (encodedBytes == 0)
        {
            if (hasColor || compressed || header.width || header.height || header.hotX || header.hotY) return std::nullopt;
        }
        else
        {
            if (!ValidDimensions(header.width, header.height, header.hotX, header.hotY)) return std::nullopt;
            rawBytes = ImageBytes(header.width, header.height, hasColor);
            if (compressed ? encodedBytes >= rawBytes : encodedBytes != rawBytes) return std::nullopt;
        }
        const size_t chunks = ChunkCount(encodedBytes);
        if (header.chunkIndex >= chunks) return std::nullopt;
        const size_t offset = header.chunkIndex * proto::kCursorImageChunkBytes;
        const auto data = packet.subspan(sizeof(header));
        if (data.size() != (std::min)(encodedBytes - offset, proto::kCursorImageChunkBytes)) return std::nullopt;

        if (header.revision != m_Current.revision)
        {
            m_Current = header;
            m_Encoded.resize(encodedBytes);
            m_HasChunk.assign(chunks, false);
            m_ChunksLeft = chunks;
        }
        else if (header.encodedBytes != m_Current.encodedBytes || header.shapeId != m_Current.shapeId ||
                 header.width != m_Current.width || header.height != m_Current.height ||
                 header.hotX != m_Current.hotX || header.hotY != m_Current.hotY ||
                 header.hdr.flags != m_Current.hdr.flags)
            return std::nullopt;

        if (m_HasChunk[header.chunkIndex]) return std::nullopt;
        if (!data.empty()) std::memcpy(m_Encoded.data() + offset, data.data(), data.size());
        m_HasChunk[header.chunkIndex] = true;
        if (--m_ChunksLeft != 0) return std::nullopt;

        Image image{header.shapeId, header.width, header.height, header.hotX, header.hotY, hasColor};
        if (compressed)
        {
            if (!m_Decompressor) CreateDecompressor(COMPRESS_ALGORITHM_XPRESS_HUFF, nullptr, &m_Decompressor);
            image.pixels.resize(rawBytes);
            SIZE_T decoded = 0;
            if (!m_Decompressor || !Decompress(m_Decompressor, m_Encoded.data(), m_Encoded.size(), image.pixels.data(),
                                              image.pixels.size(), &decoded) || decoded != rawBytes)
            {
                m_Current = {};
                return std::nullopt;
            }
        }
        else
            image.pixels.swap(m_Encoded);
        m_ReceivedRevision = header.revision;
        m_ReceivedMode = mode;
        return image;
    }
}
