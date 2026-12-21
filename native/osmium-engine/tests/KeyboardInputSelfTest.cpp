// Offline checks for key identity, reordering, loss recovery and focus resets.
#include "KeyboardInput.h"
#include <cassert>
#include <cstdio>
#include <vector>

using namespace osmium;

int main()
{
    constexpr auto left = keyboard::KeyIndex(0x1d, 0xa2);
    constexpr auto right = keyboard::KeyIndex(0xe01d, 0xa3);
    static_assert(left != right && keyboard::KeyIndex(0, 0xa2) != left);
    static_assert(keyboard::KeyIndex(0xe145, 0x13) != keyboard::KeyIndex(0xe045, 0x90));
    static_assert(keyboard::IsNumericKeypadScan(0x47) && !keyboard::IsNumericKeypadScan(0xe047));
    static_assert(keyboard::KeyIndex(0x1d, 0) == keyboard::kInvalidKey);
    proto::InputKeyboardStatePayload snapshot{};
    keyboard::SetHeld(snapshot.held, left, true);
    keyboard::SetHeld(snapshot.held, right, true);
    keyboard::SetHeld(snapshot.held, left, false);
    assert(!keyboard::IsHeld(snapshot.held, left) && keyboard::IsHeld(snapshot.held, right));

    keyboard::ReceiveOrder order;
    std::vector<unsigned> events;
    auto drain = [&](uint64_t tick) {
        order.Drain(tick, [&](const auto& key) { events.push_back(key.ordinal); },
                    [&](const auto& state) { events.push_back(1000 + state.ordinal); });
    };
    using Edge = proto::KeyboardEdge;
    auto key = [](uint32_t ordinal, Edge edge) {
        return proto::InputKeyboardKeyPayload{{}, 1, ordinal, 0x1e, 0x41, edge, proto::KeyboardMapping::Physical};
    };
    assert(order.Advance(1));
    assert(order.Push(key(3, Edge::Up)));
    assert(!order.Push(key(3, Edge::Up)));
    assert(order.Push(key(1, Edge::Down)));
    drain(100);
    assert(events == std::vector<unsigned>{1});
    assert(order.Push(key(2, Edge::Repeat)));
    drain(120);
    assert((events == std::vector<unsigned>{1, 2, 3}));
    assert(!order.Push(key(1, Edge::Down)));

    // Lost key-up, followed by a snapshot and another press.
    snapshot.generation = 1;
    snapshot.ordinal = 4;
    assert(order.Push(snapshot));
    assert(order.Push(key(5, Edge::Down)));
    drain(130);
    drain(177);
    assert(events.size() == 3);
    drain(178);
    assert((events == std::vector<unsigned>{1, 2, 3, 1004, 5}));

    assert(order.Push(key(7, Edge::Repeat)));
    assert(order.Advance(2));
    assert(!order.Push(key(6, Edge::Up)) && !order.Push(snapshot));
    auto fresh = key(1, Edge::Down);
    fresh.generation = 2;
    assert(order.Push(fresh));
    drain(999);
    assert(events.size() == 6 && events.back() == 1);
    std::puts("Keyboard identity, repeat, reordering, duplicates, snapshot and focus reset passed");
}
