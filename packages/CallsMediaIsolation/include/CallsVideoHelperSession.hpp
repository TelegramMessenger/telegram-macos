#pragma once

#include "video/VideoReplay.hpp"
#include <functional>
#include <utility>

namespace calls::isolation {

struct VideoFrameInfo {
    bool ready = false;
    uint32_t width = 0;
    uint32_t height = 0;
    uint32_t timestamp = 0;
};

class VideoHelperSession {
public:
    using Sink = std::function<bool(const calls_lab::VideoFrame &)>;

    VideoHelperSession(uint64_t generation, Sink sink) : generation_(generation), sink_(std::move(sink)) {}

    bool decode(uint64_t generation, uint64_t sequence, const uint8_t *packet, size_t size, VideoFrameInfo &info) {
        info = {};
        if (failed_ || generation == 0 || generation != generation_ || sequence != nextSequence_ || !packet || size == 0 || size > 2048) return false;
        calls_lab::VideoFrame frame;
        bool ready = false;
        if (!decoder_.decodeRtp(packet, size, frame, ready) || (ready && (!sink_ || !sink_(frame)))) {
            failed_ = true;
            return false;
        }
        ++nextSequence_;
        if (ready) info = {true, frame.width, frame.height, frame.timestamp};
        return true;
    }

private:
    calls_lab::VideoReplay decoder_;
    uint64_t generation_;
    uint64_t nextSequence_ = 1;
    Sink sink_;
    bool failed_ = false;
};

}
