#pragma once

#include "OsmiumProtocol.h"

#include <cstdint>
#include <map>
#include <optional>

namespace osmium::keyboard
{
    inline constexpr uint16_t kInvalidKey = static_cast<uint16_t>(proto::kKeyboardKeyCount);

    inline constexpr bool IsNumericKeypadScan(uint16_t scan)
    {
        return (scan >= 0x47 && scan <= 0x49) || (scan >= 0x4b && scan <= 0x4d) ||
            (scan >= 0x4f && scan <= 0x53);
    }

    inline constexpr uint16_t KeyIndex(uint16_t scan, uint16_t vk)
    {
        if (vk == 0 || vk >= 255) return kInvalidKey;
        const auto prefix = scan >> 8;
        const auto code = scan & 0xff;
        if (!code) return static_cast<uint16_t>(768 + vk);
        if (!prefix) return static_cast<uint16_t>(code);
        if (prefix == 0xe0) return static_cast<uint16_t>(256 + code);
        if (prefix == 0xe1) return static_cast<uint16_t>(512 + code);
        return kInvalidKey;
    }

    inline constexpr bool IsValid(const proto::InputKeyboardKeyPayload& key)
    {
        return key.generation && key.ordinal && KeyIndex(key.scanCode, key.virtualKey) != kInvalidKey &&
            (key.mapping == proto::KeyboardMapping::Physical || key.mapping == proto::KeyboardMapping::Layout) &&
            (key.edge == proto::KeyboardEdge::Down || key.edge == proto::KeyboardEdge::Up ||
                key.edge == proto::KeyboardEdge::Repeat);
    }

    inline bool IsHeld(const uint8_t* bits, uint16_t key)
    {
        return bits && (bits[key >> 3] & (1U << (key & 7))) != 0;
    }

    inline void SetHeld(uint8_t* bits, uint16_t key, bool held)
    {
        const auto mask = static_cast<uint8_t>(1U << (key & 7));
        if (held) bits[key >> 3] |= mask;
        else bits[key >> 3] &= static_cast<uint8_t>(~mask);
    }

    class ReceiveOrder
    {
    public:
        bool Advance(uint32_t generation)
        {
            if (generation <= m_Generation) return false;
            m_Generation = generation;
            m_Delivered = 0;
            m_GapSince = 0;
            m_Future.clear();
            m_Snapshot.reset();
            return true;
        }

        bool Push(const proto::InputKeyboardKeyPayload& key)
        {
            if (!IsValid(key) || key.generation != m_Generation || key.ordinal <= m_Delivered ||
                key.ordinal - m_Delivered > kOrderWindow) return false;
            return m_Future.try_emplace(key.ordinal, key).second;
        }

        bool Push(const proto::InputKeyboardStatePayload& state)
        {
            if (!state.generation || state.generation != m_Generation || state.ordinal < m_Delivered ||
                (m_Snapshot && state.ordinal < m_Snapshot->ordinal)) return false;
            m_Snapshot = state;
            return true;
        }

        void DiscardPending()
        {
            if (!m_Future.empty() && m_Future.rbegin()->first > m_Delivered) m_Delivered = m_Future.rbegin()->first;
            if (m_Snapshot && m_Snapshot->ordinal > m_Delivered) m_Delivered = m_Snapshot->ordinal;
            m_Future.clear();
            m_Snapshot.reset();
            m_GapSince = 0;
        }

        template<class ApplyKey, class ApplyState>
        void Drain(uint64_t nowMs, ApplyKey applyKey, ApplyState applyState)
        {
            while (!m_Future.empty() || m_Snapshot)
            {
                if (m_Snapshot && m_Snapshot->ordinal <= m_Delivered)
                {
                    applyState(*m_Snapshot);
                    m_Snapshot.reset();
                    continue;
                }

                auto next = m_Future.begin();
                if (next != m_Future.end() && next->first == m_Delivered + 1)
                {
                    m_Delivered = next->first;
                    applyKey(next->second);
                    m_Future.erase(next);
                    m_GapSince = 0;
                    continue;
                }

                if (!m_GapSince) m_GapSince = nowMs;
                if (nowMs - m_GapSince < kReorderWaitMs) return;
                m_Delivered = m_Snapshot && (next == m_Future.end() || m_Snapshot->ordinal < next->first)
                    ? m_Snapshot->ordinal : next->first - 1;
            }
            m_GapSince = 0;
        }

    private:
        static constexpr uint32_t kOrderWindow = 256;
        static constexpr uint64_t kReorderWaitMs = 48;
        uint32_t m_Generation = 0;
        uint32_t m_Delivered = 0;
        uint64_t m_GapSince = 0;
        std::map<uint32_t, proto::InputKeyboardKeyPayload> m_Future;
        std::optional<proto::InputKeyboardStatePayload> m_Snapshot;
    };
}
