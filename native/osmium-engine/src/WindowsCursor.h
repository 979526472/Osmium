#pragma once

#include "OsmiumCommon.h"
#include "OsmiumProtocol.h"

#include <compressapi.h>
#include <optional>
#include <span>
#include <vector>

namespace osmium
{
    class OsmiumTransport;
    struct CapturedCursorShape;

    namespace cursor
    {
        struct Image
        {
            uint16_t shapeId = proto::kCursorShapeArrow;
            uint16_t width = 0;
            uint16_t height = 0;
            uint16_t hotX = 0;
            uint16_t hotY = 0;
            bool hasColor = false;
            std::vector<uint8_t> pixels;

            bool operator==(const Image&) const = default;
        };

        class ImageSender
        {
        public:
            ImageSender() = default;
            ~ImageSender();
            ImageSender(const ImageSender&) = delete;
            ImageSender& operator=(const ImageSender&) = delete;

            void Deactivate();
            void Update(OsmiumTransport& transport, uint64_t now, HCURSOR cursor,
                        const CapturedCursorShape& capture, uint16_t shapeId, uint64_t receivedRevision);

        private:
            void SetImage(Image image);
            void Send(OsmiumTransport& transport, uint64_t now);

            COMPRESSOR_HANDLE m_Compressor = nullptr;
            Image m_Image;
            std::vector<uint8_t> m_Compressed;
            HCURSOR m_Cursor = nullptr;
            uint64_t m_SourceGeneration = 0;
            uint64_t m_LastCapture = 0;
            uint64_t m_Revision = 0;
            uint64_t m_NextSend = 0;
            uint32_t m_RetryMs = 60;
            uint16_t m_NextChunk = 0;
        };

        class ImageReceiver
        {
        public:
            ImageReceiver() = default;
            ~ImageReceiver();
            ImageReceiver(const ImageReceiver&) = delete;
            ImageReceiver& operator=(const ImageReceiver&) = delete;

            uint64_t GetReceivedRevision() const { return m_ReceivedRevision; }
            std::optional<Image> Receive(std::span<const uint8_t> packet);

        private:
            DECOMPRESSOR_HANDLE m_Decompressor = nullptr;
            uint64_t m_ReceivedRevision = 0;
            proto::HostCursorImageHeader m_Current{};
            std::vector<uint8_t> m_Encoded;
            std::vector<uint8_t> m_HasChunk;
            size_t m_ChunksLeft = 0;
        };
    }
}
