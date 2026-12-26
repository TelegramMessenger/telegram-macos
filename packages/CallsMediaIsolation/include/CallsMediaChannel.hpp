#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <vector>

namespace calls {

enum class MediaKind : uint16_t { audio = 1, video = 2 };

class MediaChannel {
public:
    virtual ~MediaChannel() = default;
    virtual void ask(std::vector<uint8_t> question) = 0;
    virtual bool isAnswered() const = 0;
    virtual bool hasEnded() const = 0;
    virtual bool wait(uint64_t nanos) const = 0;
    virtual void read(const std::function<void(std::vector<uint8_t> &answer)> &read) const = 0;
};

using OpenMediaChannel = std::unique_ptr<MediaChannel> (*)(MediaKind kind, std::vector<uint8_t> opening, size_t largestAnswer);

void setMediaChannels(OpenMediaChannel open);

}
