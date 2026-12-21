// Offline mouse packet playback. No desktop input or network session is created.
#include "MouseInput.h"
#include "VideoStage.h"
#include <cassert>
#include <cstdio>
#include <limits>
#include <vector>

using namespace osmium;

int main()
{
    using Move = proto::InputMouseMovePayload;
    static_assert(sizeof(Move) == 16);
    auto position = [](uint16_t seq, uint16_t epoch = 1)
    {
        Move move{};
        move.isAbsolute = 1;
        move.motionEpoch = epoch;
        move.xOrDeltaX = seq / 65535.0f;
        mouse::StampPosition(move, seq);
        return move;
    };
    const auto sample = position(1);
    assert(!(sample.hdr.flags & proto::kAppFlagHasActionSeq));
    assert(proto::SelectKcpChannel(proto::AppPacketType::InputMouseMove, &sample, sizeof(sample)) == 0);
    mouse::MotionBurst burst;
    std::vector<int> delivered;
    auto apply = [&](const Move& move) {
        delivered.push_back(move.isAbsolute ? static_cast<int>(move.hdr.reserved) : -1);
    };
    // A single sample is delivered at the end of a nonblocking receive burst.
    burst.Push(position(65534), apply);
    burst.Flush(apply);
    assert((delivered == std::vector<int>{65534}));
    burst.Push(position(65535), apply);
    burst.Push(position(0), apply);
    burst.Push(position(65535), apply);
    burst.Flush(apply);
    assert((delivered == std::vector<int>{65534,0}));
    burst.Push(position(1), apply);
    burst.Push(position(1), apply); // duplicate sample attached to the button edge
    burst.Flush(apply);
    delivered.push_back(-2); // button down
    for (int seq = 2; seq <= 33; ++seq) burst.Push(position(static_cast<uint16_t>(seq)), apply);
    burst.Flush(apply);
    delivered.push_back(-3); // button up
    burst.Push(position(32), apply);
    burst.Push(position(33), apply);
    burst.Flush(apply);
    assert((delivered == std::vector<int>{65534,0,1,-2,33,-3}));
    std::puts("Drag: 32 queued positions -> latest, down/up ordered, stale and duplicate positions dropped");

    auto relative = Move{};
    relative.motionEpoch = 2;
    relative.motionFlags = proto::kMouseMotionFlagModeChange;
    assert(proto::SelectKcpChannel(proto::AppPacketType::InputMouseMove, &relative, sizeof(relative))
           == proto::kKcpConvControl);
    burst.Push(position(36), apply);
    burst.Push(relative, apply);
    relative.motionFlags = 0;
    relative.xOrDeltaX = 1;
    burst.Push(relative, apply);
    burst.Push(relative, apply);
    burst.Push(position(37), apply); // previous epoch
    auto bad = position(55, 3);
    bad.xOrDeltaX = std::numeric_limits<float>::quiet_NaN();
    burst.Push(bad, apply);
    burst.Push(position(1,3), apply);
    burst.Flush(apply);
    assert((delivered == std::vector<int>{65534,0,1,-2,33,-3,36,-1,-1,1}));
    auto legacy = position(0,0);
    legacy.motionFlags = 0;
    burst.Push(legacy, apply);
    burst.Push(legacy, apply);
    assert(delivered.size() == 12);
    std::puts("Relative deltas, mode boundaries, sequence wrap, invalid data, legacy moves passed");

    for (int fps : {30,60,90,120,144,165,240})
    {
        int initial = std::clamp((1000000 / fps + 999) / 1000 + 2, 5, 36);
        int active = video::CachedFrameWaitMs(initial, false, 1000, 851);
        assert(active >= 1 && active <= 4);
        assert(video::CachedFrameWaitMs(initial, false, 1000, 0) == -1);
        assert(video::CachedFrameWaitMs(initial, false, 1000, 850) == -1);
        assert(video::CachedFrameWaitMs(initial, true, 1000, 999) == std::clamp(initial/4, 1, 6));
        std::printf("%d fps, requested capture budget (initial/interactive cached) %d/%d ms\n",fps,initial,active);
    }
}
