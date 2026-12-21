#pragma once

#include "OsmiumProtocol.h"
#include <cmath>
#include <optional>

namespace osmium::mouse
{
    // Only absolute coordinates supersede older moves. Relative deltas are
    // additive, and action sequence numbers belong to reliable button edges.
    inline void StampPosition(proto::InputMouseMovePayload& move, uint16_t sequence)
    {
        move.motionFlags |= proto::kMouseMotionFlagPositionSeq;
        move.hdr.reserved = sequence;
    }

    class MotionOrder
    {
    public:
        bool Accept(const proto::InputMouseMovePayload& move)
        {
            if (!std::isfinite(move.xOrDeltaX) || !std::isfinite(move.yOrDeltaY)) return false;
            if (move.motionEpoch != 0 && move.motionEpoch != m_Epoch)
            {
                if (m_Epoch && static_cast<uint16_t>(move.motionEpoch - m_Epoch) > 0x7fff) return false;
                m_Epoch = move.motionEpoch;
                m_HasPosition = false;
            }
            if (move.motionFlags & proto::kMouseMotionFlagModeChange) return false;
            if (!move.isAbsolute || !(move.motionFlags & proto::kMouseMotionFlagPositionSeq)) return true;

            const uint16_t distance = static_cast<uint16_t>(move.hdr.reserved - m_Position);
            if (m_HasPosition && (!distance || distance > 0x7fff)) return false;
            m_Position = move.hdr.reserved;
            m_HasPosition = true;
            return true;
        }

    private:
        uint16_t m_Epoch = 0;
        uint16_t m_Position = 0;
        bool m_HasPosition = false;
    };

    // A burst consists solely of packets already available on the socket.
    // Never wait for a second sample or merge across an input edge.
    class MotionBurst
    {
    public:
        template<class Apply>
        void Push(const proto::InputMouseMovePayload& move, Apply&& apply)
        {
            if (!move.isAbsolute || (move.motionFlags & proto::kMouseMotionFlagModeChange) ||
                !(move.motionFlags & proto::kMouseMotionFlagPositionSeq) ||
                (m_Pending && m_Pending->motionEpoch != move.motionEpoch))
                Flush(apply);

            if (!m_Order.Accept(move)) return;
            if (move.isAbsolute && (move.motionFlags & proto::kMouseMotionFlagPositionSeq))
                m_Pending = move;
            else
                apply(move);
        }

        template<class Apply>
        void Flush(Apply&& apply)
        {
            if (!m_Pending) return;
            apply(*m_Pending);
            m_Pending.reset();
        }

    private:
        MotionOrder m_Order;
        std::optional<proto::InputMouseMovePayload> m_Pending;
    };
}
