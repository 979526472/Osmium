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
        constexpr bool UsesLocalCursor(int32_t mode)
        {
            return mode == static_cast<int32_t>(proto::MouseModeId::HostMouse) ||
                   mode == static_cast<int32_t>(proto::MouseModeId::SmartMode);
        }

        constexpr uint8_t ModeFlag(int32_t mode)
        {
            return mode == static_cast<int32_t>(proto::MouseModeId::SmartMode) ? proto::kCursorImageSmartMode : 0;
        }

        inline constexpr uint16_t kStdCursorIds[] = {
            proto::kCursorShapeArrow, // 32512 IDC_ARROW
            32513,                    // IDC_IBEAM
            32514,                    // IDC_WAIT
            32515,                    // IDC_CROSS
            32516,                    // IDC_UPARROW
            32642,                    // IDC_SIZENWSE
            32643,                    // IDC_SIZENESW
            32644,                    // IDC_SIZEWE
            32645,                    // IDC_SIZENS
            32646,                    // IDC_SIZEALL
            32648,                    // IDC_NO
            32649,                    // IDC_HAND
            32650,                    // IDC_APPSTARTING
            32651,                    // IDC_HELP
            proto::kCursorShapePin,   // 32671 IDC_PIN
            proto::kCursorShapePerson // 32672 IDC_PERSON
        };

        std::optional<uint16_t> SystemShapeId(HCURSOR handle);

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
                        const CapturedCursorShape& capture, uint64_t receivedRevision, int32_t mode);

        private:
            void SetImage(Image image);
            void Send(OsmiumTransport& transport, uint64_t now);

            COMPRESSOR_HANDLE m_Compressor = nullptr;
            Image m_Image;
            std::vector<uint8_t> m_Compressed;
            HCURSOR m_Cursor = nullptr;
            int32_t m_Mode = -1;
            uint64_t m_SourceGeneration = 0;
            uint64_t m_LastCapture = 0;
            uint64_t m_LastLog = 0;
            bool m_RefreshGdi = false;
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
            bool HasImageFor(int32_t mode) const { return m_ReceivedMode == mode; }
            std::optional<Image> Receive(std::span<const uint8_t> packet, int32_t mode);

        private:
            DECOMPRESSOR_HANDLE m_Decompressor = nullptr;
            uint64_t m_ReceivedRevision = 0;
            int32_t m_ReceivedMode = -1;
            proto::HostCursorImageHeader m_Current{};
            std::vector<uint8_t> m_Encoded;
            std::vector<uint8_t> m_HasChunk;
            size_t m_ChunksLeft = 0;
        };
    }
}
