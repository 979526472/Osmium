#include "OsmiumTransport.h"
#include "WindowsCursor.h"
#include "HostCapture.h"

#include <algorithm>
#include <array>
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

        std::optional<Image> CaptureGdiCursor(HCURSOR cursor, uint16_t shapeId)
        {
            CursorBitmaps source;
            if (!source.dc || !GetIconInfo(cursor, &source.icon) || !source.icon.hbmMask) return std::nullopt;
            const bool hasColor = source.icon.hbmColor != nullptr;
            BITMAP mask{};
            DIBSECTION color{};
            const int colorObjectSize = hasColor ? GetObjectW(source.icon.hbmColor, sizeof(color), &color) : 0;
            if (GetObjectW(source.icon.hbmMask, sizeof(mask), &mask) != static_cast<int>(sizeof(mask)) ||
                (hasColor && colorObjectSize < static_cast<int>(sizeof(BITMAP))))
                return std::nullopt;

            const int width = mask.bmWidth;
            const int height = hasColor ? color.dsBm.bmHeight : mask.bmHeight / 2;
            if (width <= 0 || height <= 0 || !ValidDimensions(width, height, source.icon.xHotspot, source.icon.yHotspot) ||
                (hasColor && color.dsBm.bmWidth != width) || mask.bmHeight != height * (hasColor ? 1 : 2))
                return std::nullopt;

            const size_t stride = MaskStride(width);
            const int maskRows = mask.bmHeight;
            Image image{shapeId, static_cast<uint16_t>(width), static_cast<uint16_t>(height),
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
                const int colorRowBytes = width * 4;
                const auto* sourceBits = static_cast<const uint8_t*>(color.dsBm.bmBits);
                if (colorObjectSize == static_cast<int>(sizeof(DIBSECTION)) && sourceBits &&
                    color.dsBmih.biCompression == BI_RGB && color.dsBmih.biBitCount == 32 &&
                    color.dsBm.bmWidthBytes >= colorRowBytes)
                {
                    for (int row = 0; row < height; ++row)
                    {
                        const int sourceRow = color.dsBmih.biHeight < 0 ? row : height - 1 - row;
                        std::memcpy(output + row * colorRowBytes, sourceBits + sourceRow * color.dsBm.bmWidthBytes,
                                    colorRowBytes);
                    }
                    return image;
                }

                BITMAPINFO colorInfo{};
                auto& colorHeader = colorInfo.bmiHeader;
                colorHeader.biSize = sizeof(colorHeader);
                colorHeader.biWidth = width;
                colorHeader.biHeight = -height;
                colorHeader.biPlanes = 1;
                colorHeader.biBitCount = 32;
                if (GetDIBits(source.dc, source.icon.hbmColor, 0, height, output, &colorInfo, DIB_RGB_COLORS) != height)
                    return std::nullopt;
            }
            return image;
        }

        std::optional<Image> CaptureDxgiCursor(const CapturedCursorShape& source, uint16_t shapeId)
        {
            if (source.pixels.empty()) return std::nullopt;
            const auto& info = source.info;
            const bool mono = info.Type == DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MONOCHROME;
            const bool maskedColor = info.Type == DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MASKED_COLOR;
            if (!mono && !maskedColor && info.Type != DXGI_OUTDUPL_POINTER_SHAPE_TYPE_COLOR) return std::nullopt;
            const size_t width = info.Width;
            const size_t height = mono ? info.Height / 2U : info.Height;
            if (!ValidDimensions(width, height, info.HotSpot.x, info.HotSpot.y)) return std::nullopt;

            const size_t stride = MaskStride(width);
            const size_t rowBytes = mono ? (width + 7U) / 8U : width * 4U;
            const size_t rows = mono ? height * 2U : height;
            if (info.Pitch < rowBytes || info.Pitch > source.pixels.size() / rows) return std::nullopt;

            Image image{shapeId, static_cast<uint16_t>(width), static_cast<uint16_t>(height),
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
                    if (maskedColor)
                    {
                        pixel[3] = 0;
                    }
                    else if (alpha != 255)
                    {
                        for (size_t channel = 0; channel < 3U; ++channel)
                            pixel[channel] = static_cast<uint8_t>((pixel[channel] * alpha + 127U) / 255U);
                    }
                }
            }
            return image;
        }

        size_t ChunkCount(size_t bytes)
        {
            return bytes == 0 ? 1 : (bytes - 1U) / proto::kCursorImageChunkBytes + 1U;
        }

        bool HasTranslucentEdges(const Image& image)
        {
            if (!image.hasColor) return false;
            const size_t colorOffset = MaskStride(image.width) * image.height;
            for (size_t alpha = colorOffset + 3; alpha < image.pixels.size(); alpha += 4)
            {
                if (image.pixels[alpha] > 0 && image.pixels[alpha] < 255) return true;
            }
            return false;
        }

        bool HasFinerCursorImage(const Image& candidate, const Image& current)
        {
            const size_t candidateArea = static_cast<size_t>(candidate.width) * candidate.height;
            const size_t currentArea = static_cast<size_t>(current.width) * current.height;
            return candidateArea > currentArea ||
                (candidateArea == currentArea && HasTranslucentEdges(candidate) && !HasTranslucentEdges(current));
        }

        bool SameCursorHotspot(const Image& a, const Image& b)
        {
            const auto matches = [](int lhs, int lhsSize, int rhs, int rhsSize)
            {
                return std::abs(lhs * rhsSize - rhs * lhsSize) <= (std::max)(lhsSize, rhsSize);
            };
            return matches(a.hotX, a.width, b.hotX, b.width) && matches(a.hotY, a.height, b.hotY, b.height);
        }

        Image CaptureCursorImage(HCURSOR cursor, const CapturedCursorShape& capture, uint16_t shapeId)
        {
            if (!cursor) return Image{proto::kCursorShapeHidden};
            const HCURSOR standard = shapeId == proto::kCursorShapeReverseArrow
                ? nullptr : LoadCursorW(nullptr, MAKEINTRESOURCEW(shapeId));
            if (cursor == standard) return Image{shapeId};

            auto image = CaptureDxgiCursor(capture, shapeId);
            auto source = CaptureGdiCursor(cursor, shapeId);
            if (!source && !image) return Image{shapeId};
            const auto reference = standard ? CaptureGdiCursor(standard, shapeId) : std::nullopt;
            if (source && (!image || !SameCursorHotspot(*source, *image) ||
                HasFinerCursorImage(*source, *image) || (image == reference && source != reference)))
                image = std::move(source);
            if (image == reference) return Image{shapeId};
            return std::move(*image);
        }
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
    }

    void ImageSender::Update(OsmiumTransport& transport, uint64_t now, HCURSOR cursor,
                             const CapturedCursorShape& capture, uint16_t shapeId, uint64_t receivedRevision)
    {
        if (m_LastCapture == 0 || cursor != m_Cursor || shapeId != m_Image.shapeId ||
            (m_NextChunk == 0 && (capture.generation != m_SourceGeneration || now - m_LastCapture >= 500)))
        {
            SetImage(CaptureCursorImage(cursor, capture, shapeId));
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
            m_NextSend = now + 400;
        }
    }

    ImageReceiver::~ImageReceiver()
    {
        if (m_Decompressor) CloseDecompressor(m_Decompressor);
    }

    std::optional<Image> ImageReceiver::Receive(std::span<const uint8_t> packet)
    {
        proto::HostCursorImageHeader header{};
        if (packet.size() < sizeof(header)) return std::nullopt;
        std::memcpy(&header, packet.data(), sizeof(header));
        if (header.revision <= m_ReceivedRevision || header.revision < m_Current.revision ||
            (header.hdr.flags & ~(proto::kCursorImageHasColor | proto::kCursorImageCompressed)) != 0)
            return std::nullopt;

        const bool hasColor = (header.hdr.flags & proto::kCursorImageHasColor) != 0;
        const bool compressed = (header.hdr.flags & proto::kCursorImageCompressed) != 0;
        const size_t encodedBytes = header.encodedBytes;
        size_t rawBytes = 0;
        if (encodedBytes == 0)
        {
            if (header.hdr.flags || header.width || header.height || header.hotX || header.hotY) return std::nullopt;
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

        m_ReceivedRevision = header.revision;
        Image image{header.shapeId, header.width, header.height, header.hotX, header.hotY, hasColor};
        if (compressed)
        {
            if (!m_Decompressor) CreateDecompressor(COMPRESS_ALGORITHM_XPRESS_HUFF, nullptr, &m_Decompressor);
            image.pixels.resize(rawBytes);
            SIZE_T decoded = 0;
            if (!m_Decompressor || !Decompress(m_Decompressor, m_Encoded.data(), m_Encoded.size(), image.pixels.data(),
                                              image.pixels.size(), &decoded) || decoded != rawBytes)
                return Image{header.shapeId};
        }
        else
            image.pixels.swap(m_Encoded);
        return image;
    }
}
