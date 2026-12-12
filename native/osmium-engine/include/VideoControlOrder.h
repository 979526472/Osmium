#pragma once

#include "OsmiumProtocol.h"

namespace osmium::video
{
    // One per host receive loop. Retransmissions get new wire numbers but keep
    // the original action number. Input can wrap that number between switches.
    class VideoControlOrder
    {
    public:
        int64_t Observe(const proto::AppPacketHeader& header)
        {
            const auto type = static_cast<proto::AppPacketType>(header.type);
            if (!(header.flags & proto::kAppFlagHasActionSeq) || !header.reserved ||
                type == proto::AppPacketType::Ping || type == proto::AppPacketType::Pong ||
                type == proto::AppPacketType::AudioPing || type == proto::AppPacketType::AudioPong)
                return 0;

            // Leave room for actions arriving before the first observed number.
            const auto position = latest_ == 0 ? 65536LL + header.reserved :
                latest_ + static_cast<int16_t>(header.reserved - static_cast<uint16_t>(latest_));
            if (position > latest_) latest_ = position;
            return position;
        }

        bool AcceptDisplay(int64_t position) { return Advance(position, display_); }

        void Apply(int64_t position, const proto::ControlVideoParamsPayload& update,
                   proto::AuthRequestPayload& request)
        {
            // A later bitrate-only request must not discard an earlier size change.
            if (update.targetWidth >= 0 && Advance(position, width_)) request.desiredWidth = update.targetWidth;
            if (update.targetHeight >= 0 && Advance(position, height_)) request.desiredHeight = update.targetHeight;
            if (update.fps > 0 && Advance(position, fps_)) request.desiredFps = update.fps;
            if (update.bitrateKbps > 0 && Advance(position, bitrate_)) request.desiredBitrateKbps = update.bitrateKbps;
            if (Advance(position, hdr_)) request.enableHdr = update.enableHdr != 0;
        }

    private:
        static bool Advance(int64_t position, int64_t& last)
        {
            if (!position) return true; // Legacy peer, no ordering information.
            if (position <= last) return false;
            last = position;
            return true;
        }

        int64_t latest_ = 0, display_ = 0;
        int64_t width_ = 0, height_ = 0, fps_ = 0, bitrate_ = 0, hdr_ = 0;
    };
}
