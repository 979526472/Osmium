#pragma once

#include "OsmiumProtocol.h"

#include <array>
#include <atomic>
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <vector>

namespace osmium::relaypath
{
    constexpr uint64_t kProbeSpacingMs = 8;
    constexpr int kProbeTimeoutMs = 3200;
    constexpr uint16_t kSamplesPerWindow = 100;
    constexpr uint16_t kProbeSamples = 2 * kSamplesPerWindow;
    constexpr uint64_t kReadyHoldMs = 180;
    constexpr uint64_t kStandbyKeepaliveMs = 600;
    constexpr uint64_t kStandbyFreshMs = 3000;
    constexpr uint64_t kDirectStandbyKeepaliveMs = 900;
    constexpr uint64_t kIdleDirectKeepaliveMs = 1000;
    constexpr uint64_t kDirectUnreachableMs = 5500;
    constexpr uint64_t kDirectVideoLossMs = 10000;
    constexpr uint64_t kVideoRecoverySilenceMs = 2500;
    constexpr uint64_t kVideoRecoveryLossMs = 2000;
    constexpr uint64_t kVerifiedIpv4StandbyGraceMs = 750;
    constexpr unsigned kMaxRelayCycles = 6;

    inline bool DirectUnreachable(uint64_t now, uint64_t lastRx, uint64_t timeoutMs = kDirectUnreachableMs)
    {
        return lastRx != 0 && now >= lastRx && now - lastRx >= timeoutMs;
    }

    inline bool StandbyFresh(uint64_t now, uint64_t lastRx)
    {
        return lastRx != 0 && now >= lastRx && now - lastRx < kStandbyFreshMs;
    }

    inline bool HasFreshLossSample(uint64_t now, uint64_t lastSample, uint64_t receivedSamples,
                                   uint64_t minimumSamples = 24)
    {
        return lastSample != 0 && now >= lastSample && now - lastSample < 1800 && receivedSamples >= minimumSamples;
    }

    inline bool SevereDirectLoss(uint64_t now, uint64_t lastSample, uint32_t lossX100,
                                 uint64_t receivedSamples, bool ipv6, bool videoAssemblyStalled)
    {
        return lossX100 >= (ipv6 ? 1500U : 2500U) &&
            HasFreshLossSample(now, lastSample, receivedSamples, videoAssemblyStalled ? 6 : 24);
    }

    inline bool IdleDirectKeepaliveDue(uint64_t now, uint64_t lastSend, uint64_t lastAttempt)
    {
        const auto last = (std::max)(lastSend, lastAttempt);
        return last != 0 && now >= last && now - last >= kIdleDirectKeepaliveMs;
    }

    struct RelayCycleBudget
    {
        bool RecordReturn(bool persistent)
        {
            return !persistent || ++completed >= kMaxRelayCycles;
        }

        unsigned completed = 0;
    };

    inline int RetryDelayMs(int intervalMs, unsigned failures)
    {
        const int base = std::clamp(intervalMs, 10000, 180000);
        return (std::min)((std::max)(base, 90000), base * (1 << (std::min)(failures, 3U)));
    }

    inline uint16_t NextProbeRound(uint16_t previous)
    {
        return previous == UINT16_MAX ? 1 : static_cast<uint16_t>(previous + 1);
    }

    inline bool IsNewProbeRound(uint16_t received, uint16_t current)
    {
        return received != 0 && (current == 0 ||
            (received != current && static_cast<uint16_t>(received - current) < 0x8000));
    }

    inline std::mutex& BackgroundPunchMutex(proto::PeerRole role)
    {
        static std::mutex client;
        static std::mutex host;
        return role == proto::PeerRole::Host ? host : client;
    }

    static_assert(sizeof(proto::P2pPathProbePayload) + sizeof(proto::EncryptedFrameHeader) + 48 <= 1200);

    struct ProbeResult
    {
        explicit ProbeResult(bool paced = false)
            : windowSize(paced ? 20 : kSamplesPerWindow), windows(paced ? 3 : 2) {}

        void Record(uint16_t sample, bool peerReady)
        {
            const uint16_t total = windowSize * windows;
            if (sample < total && !received[sample])
            {
                received[sample] = true;
                ++counts[sample / windowSize];
            }
            endSeen |= sample >= total;
            peerPassed |= peerReady;
        }

        bool Passed() const
        {
            return endSeen && std::all_of(counts.begin(), counts.begin() + windows,
                [&](uint16_t count) { return count * 100 >= windowSize * 95; });
        }

        const uint16_t windowSize;
        const uint16_t windows;
        std::array<bool, kProbeSamples> received{};
        std::array<uint16_t, 3> counts{};
        bool endSeen = false;
        bool peerPassed = false;
    };

    template <typename Clock, typename Send, typename Receive, typename Cancelled>
    bool VerifyProbe(Clock nowMs, Send send, Receive receive, Cancelled cancelled, bool paced = false)
    {
        const uint64_t deadline = nowMs() + (paced ? 5200 : kProbeTimeoutMs);
        ProbeResult result(paced);
        uint64_t nextSend = 0;
        uint64_t bothReadyAt = 0;
        proto::P2pPathProbePayload packet{};
        std::vector<uint8_t> received;

        while (!cancelled())
        {
            const uint64_t now = nowMs();
            if (now >= deadline) return false;
            if (result.Passed() && result.peerPassed)
            {
                if (bothReadyAt == 0) bothReadyAt = now;
                if (now - bothReadyAt >= kReadyHoldMs) return true;
            }
            if (now >= nextSend)
            {
                packet.ready = result.Passed();
                send(packet);
                ++packet.sample;
                nextSend = now + (paced ? 50 : kProbeSpacingMs);
            }
            const int n = receive(received);
            if (n < 0) return false;
            if (n > 0 && received.size() == sizeof(packet) &&
                received[0] == static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe))
            {
                proto::P2pPathProbePayload sample;
                std::memcpy(&sample, received.data(), sizeof(sample));
                result.Record(sample.sample, sample.ready != 0);
            }
        }
        return false;
    }

    inline bool IsDirectCommit(const std::vector<uint8_t>& bytes, const uint8_t* token)
    {
        if (!token || bytes.size() != sizeof(proto::P2pUpgradeHeader)) return false;
        proto::P2pUpgradeHeader message{};
        std::memcpy(&message, bytes.data(), sizeof(message));
        return message.hdr.type == static_cast<uint8_t>(proto::AppPacketType::P2pUpgradeControl) &&
            message.op == static_cast<uint8_t>(proto::P2pUpgradeOp::DirectCommitted) &&
            message.roundId != 0 && !message.jsonLen &&
            std::memcmp(message.probeToken, token, sizeof(message.probeToken)) == 0;
    }

    // Per session. A missing echo disables only direct-to-direct probing.
    // Relay upgrades use their existing handshake, even for older peers.
    class StandbyPolicy
    {
    public:
        bool CanProbe(bool fromRelay, bool encrypted, uint8_t peerCaps) const
        {
            return fromRelay || (encrypted && (peerCaps & proto::kPeerCapPersistentRoutes) != 0 &&
                !missingEcho.load(std::memory_order_relaxed));
        }

        static constexpr uint8_t echoProtocol = 0x53;

        bool AcceptEcho(uint8_t marker)
        {
            if (marker == echoProtocol) return true;
            missingEcho.store(true, std::memory_order_relaxed);
            return false;
        }

    private:
        std::atomic<bool> missingEcho{false};
    };

    // A legacy ready bit does not prove receipt by the other endpoint.
    // Only the existing upgrade from relay can use this exchange.
    template <typename Clock, typename Send, typename Receive, typename Active>
    bool ConfirmLegacyRelayUpgrade(bool fromRelay, proto::PeerRole role, Clock nowMs, Send send,
                                   Receive receive, Active active)
    {
        if (!fromRelay) return false;
        constexpr uint16_t standbySample = UINT16_MAX;
        const bool controlsSwitch = role == proto::PeerRole::Client;
        uint64_t lastRx = nowMs(), nextSend = 0, committedAt = 0;
        bool localReady = false, peerReady = false;
        std::vector<uint8_t> received;
        while (active())
        {
            const auto now = nowMs();
            if (!localReady && (controlsSwitch || peerReady))
            {
                localReady = true;
                nextSend = 0;
            }
            if (now - lastRx >= 1800) return false;
            if (localReady && peerReady && committedAt == 0) committedAt = now;
            if (committedAt != 0 && now - committedAt >= 220)
                return true;
            if (now >= nextSend)
            {
                proto::P2pPathProbePayload packet{};
                packet.sample = standbySample;
                packet.ready = localReady;
                send(packet);
                nextSend = now + (localReady ? 40 : 600);
            }
            const int size = receive(received);
            if (size < 0) return false;
            if (size != sizeof(proto::P2pPathProbePayload) ||
                received[0] != static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe)) continue;
            proto::P2pPathProbePayload packet{};
            std::memcpy(&packet, received.data(), sizeof(packet));
            if (packet.sample != standbySample) continue;
            lastRx = nowMs();
            peerReady |= packet.ready != 0;
        }
        return false;
    }

    template <typename Clock, typename Send, typename Receive, typename WantsSwitch, typename Active, typename Report>
    bool HoldDirectStandby(Clock nowMs, Send send, Receive receive, WantsSwitch wantsSwitch, Active active,
                           Report reportFresh, const uint8_t* directToken, StandbyPolicy& policy)
    {
        // A new probe has its own key and token. Exchange advancing echoes before
        // retiring a direct socket. Relay upgrades keep their existing handshake.
        constexpr uint64_t spacingMs = 60;
        constexpr uint64_t echoWindowMs = 750;
        uint64_t lastRx = nowMs(), nextSend = 0, bothReadyAt = 0, peerReadyAt = 0;
        bool ready = false, peerSupportsEcho = false;
        uint8_t serial = 0, echo = 0, acknowledged = 0;
        std::array<uint64_t, kStandbyFreshMs / spacingMs + 1> sentAt{};
        std::vector<uint8_t> received;
        while (active())
        {
            const uint64_t now = nowMs();
            if (!serial && now - lastRx >= kStandbyFreshMs) return false;
            if (!ready && (wantsSwitch() || peerReadyAt != 0))
            {
                ready = true;
                nextSend = 0;
            }
            // Stop advertising before giving up, leaving time for an in-flight commit.
            const bool draining = serial && now - sentAt[1] >= kStandbyFreshMs;
            if (draining && now - sentAt[1] >= kStandbyFreshMs + echoWindowMs) return false;
            if (!draining && ready && peerReadyAt != 0 && now - peerReadyAt < 250)
            {
                if (bothReadyAt == 0) bothReadyAt = now;
                if (now - bothReadyAt >= 300 && (!directToken || peerReadyAt >= bothReadyAt + 250)) return true;
            }
            else bothReadyAt = 0;
            if (!draining && now >= nextSend)
            {
                proto::P2pStandbyPayload packet{};
                packet.ready = ready && (!directToken || peerSupportsEcho);
                if (directToken)
                {
                    packet.hdr.flags = StandbyPolicy::echoProtocol;
                    if (packet.ready) sentAt[++serial] = now;
                    packet.hdr.reserved = static_cast<uint16_t>((echo << 8) | serial);
                }
                send(packet);
                nextSend = now + (ready ? spacingMs : kDirectStandbyKeepaliveMs);
            }
            const int size = receive(received, serial != 0);
            if (size < 0) return false;
            if (size == 0) continue;
            if (serial && IsDirectCommit(received, directToken)) return active();
            if (received.size() != sizeof(proto::P2pStandbyPayload) ||
                received[0] != static_cast<uint8_t>(proto::AppPacketType::P2pPathProbe)) continue;
            proto::P2pStandbyPayload packet{};
            std::memcpy(&packet, received.data(), sizeof(packet));
            lastRx = nowMs();
            if (directToken && !policy.AcceptEcho(packet.hdr.flags)) return false;
            reportFresh(lastRx);
            if (!directToken)
            {
                peerReadyAt = packet.ready ? lastRx : 0;
                continue;
            }
            if (!peerSupportsEcho && ready) nextSend = 0;
            peerSupportsEcho = true;
            const auto incoming = static_cast<uint8_t>(packet.hdr.reserved);
            if (!packet.ready || incoming <= echo) continue;
            echo = incoming;
            if (!ready)
            {
                ready = true;
                nextSend = 0;
            }
            const auto ack = static_cast<uint8_t>(packet.hdr.reserved >> 8);
            if (ack > acknowledged && ack <= serial && lastRx - sentAt[ack] < echoWindowMs)
            {
                acknowledged = ack;
                peerReadyAt = lastRx;
            }
        }
        return false;
    }

    // Send under the session key after the socket handoff. A peer that missed
    // the last standby echo can still finish without accepting any media as proof.
    template <typename Send, typename Wait>
    void AnnounceDirectCommit(uint16_t round, const uint8_t* token, Send send, Wait done)
    {
        proto::P2pUpgradeHeader commit{};
        commit.hdr.type = static_cast<uint8_t>(proto::AppPacketType::P2pUpgradeControl);
        commit.op = static_cast<uint8_t>(proto::P2pUpgradeOp::DirectCommitted);
        commit.roundId = round;
        std::memcpy(commit.probeToken, token, sizeof(commit.probeToken));
        constexpr unsigned intervalMs = 100;
        for (unsigned elapsed = 0; elapsed < kStandbyFreshMs; elapsed += intervalMs)
        {
            send(commit);
            if (done(intervalMs)) break;
        }
    }

    struct DirectHealth
    {
        bool ShouldReturn(uint64_t now, uint64_t promotedAt, uint64_t directRx, uint64_t relayRx,
                          uint32_t lossX100, bool videoStalled)
        {
            if (now < promotedAt || now - promotedAt < 1600) return false;
            const auto lastDirect = (std::max)(directRx, promotedAt);
            const bool silent = DirectUnreachable(now, lastDirect);
            if (lossX100 < 1500 || !videoStalled) badSince = 0;
            else if (badSince == 0 || badSince < promotedAt) badSince = now;
            const bool poor = badSince != 0 && now >= badSince && now - badSince >= kDirectVideoLossMs;
            return StandbyFresh(now, relayRx) && (silent || poor);
        }

        uint64_t badSince = 0;
    };

    struct MediaPathHealth
    {
        uint64_t Update(uint64_t now, uint64_t lastRx, uint32_t lossX100, uint32_t rttMs)
        {
            const bool silent = lastRx != 0 && now >= lastRx && now - lastRx >= 1700;
            const bool poor = silent || lossX100 >= 1200 || (rttMs >= 240 && lossX100 >= 300);
            if (!poor) badSince = 0;
            else if (badSince == 0) badSince = now;
            return silent ? lastRx : badSince;
        }

        uint64_t badSince = 0;
    };
}
