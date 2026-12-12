#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

namespace osmium {

// Keep one same-size pixel buffer. Only the last reader can return it, even if
// that reader is on the render thread or outlives the decoder or stream.
template<class Frame, std::vector<uint8_t> Frame::*Pixels>
class PixelBufferCache {
    struct Slot {
        std::mutex mutex;
        size_t size = 0;
        std::vector<uint8_t> spare;
    };
    struct BufferedFrame final : Frame {
        std::weak_ptr<Slot> slot;

        ~BufferedFrame() {
            if (auto cache = slot.lock()) {
                auto& pixels = this->*Pixels;
                std::lock_guard lock(cache->mutex);
                if (pixels.size() == cache->size && cache->spare.empty())
                    cache->spare.swap(pixels);
            }
        }
    };

    std::shared_ptr<Slot> slot_ = std::make_shared<Slot>();

public:
    bool HasSpare() const {
        std::lock_guard lock(slot_->mutex);
        return !slot_->spare.empty();
    }

    std::shared_ptr<Frame> Make(size_t bytes) {
        auto frame = std::make_shared<BufferedFrame>();
        frame->slot = slot_;
        auto& pixels = frame.get()->*Pixels;
        {
            std::lock_guard lock(slot_->mutex);
            slot_->size = bytes;
            pixels.swap(slot_->spare);
        }
        if (pixels.size() != bytes) pixels = std::vector<uint8_t>(bytes);
        return frame;
    }
};

} // namespace osmium
