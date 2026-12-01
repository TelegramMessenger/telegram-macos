#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <IOSurface/IOSurfaceRef.h>
#include <mach/mach.h>

namespace calls::media {

constexpr uint32_t audioSampleRate = 48000;
constexpr size_t audioMaximumFrames = 480;
constexpr size_t audioMaximumPacketFrames = 5760;
constexpr size_t audioMaximumPacketBlocks = (audioMaximumPacketFrames + audioMaximumFrames - 1) / audioMaximumFrames;
constexpr size_t audioMaximumChannels = 2;
constexpr size_t audioRingSlots = 16;
constexpr uint32_t audioRingMagic = 0x434d4132;

enum class TransportStatus { ok, empty, full, invalid, stale };

struct AudioBlock {
    uint64_t generation = 0;
    uint64_t sequence = 0;
    uint32_t frames = 0;
    uint32_t channels = 0;
    int16_t samples[audioMaximumFrames * audioMaximumChannels] = {};
};

struct alignas(64) SharedAudioSlot {
    std::atomic<uint64_t> generation{0};
    std::atomic<uint64_t> sequence{0};
    std::atomic<uint32_t> frames{0};
    std::atomic<uint32_t> channels{0};
    std::atomic<int16_t> samples[audioMaximumFrames * audioMaximumChannels]{};
};

struct alignas(64) SharedAudioRing {
    std::atomic<uint32_t> magic{audioRingMagic};
    std::atomic<uint32_t> sampleRate{audioSampleRate};
    std::atomic<uint64_t> generation{0};
    alignas(64) std::atomic<uint64_t> published{0};
    alignas(64) std::atomic<uint64_t> consumed{0};
    SharedAudioSlot slots[audioRingSlots];
};

void initializeAudioRing(SharedAudioRing &ring, uint64_t generation);

class AudioProducer {
public:
    AudioProducer(SharedAudioRing &ring, uint64_t generation);
    TransportStatus push(const AudioBlock &block);
    TransportStatus pushPcm(const int16_t *samples, uint32_t frames, uint32_t channels);
private:
    TransportStatus capacityStatus(size_t blocks) const;
    void writeSamples(const int16_t *samples, uint32_t frames, uint32_t channels);
    SharedAudioRing &ring_;
    uint64_t generation_;
    uint64_t position_ = 0;
};

class AudioConsumer {
public:
    AudioConsumer(SharedAudioRing &ring, uint64_t generation);
    TransportStatus pop(AudioBlock &block);
private:
    SharedAudioRing &ring_;
    uint64_t generation_;
    uint64_t position_ = 0;
};

struct ConstPlane {
    const uint8_t *bytes = nullptr;
    size_t stride = 0;
    size_t count = 0;
};

struct MutablePlane {
    uint8_t *bytes = nullptr;
    size_t stride = 0;
    size_t count = 0;
};

class I420Surface {
public:
    I420Surface() = default;
    ~I420Surface();
    I420Surface(I420Surface &&other) noexcept;
    I420Surface &operator=(I420Surface &&other) noexcept;
    I420Surface(const I420Surface &) = delete;
    I420Surface &operator=(const I420Surface &) = delete;
    static I420Surface create(size_t width, size_t height);
    static I420Surface fromMachPort(mach_port_t port, size_t width, size_t height);
    explicit operator bool() const;
    TransportStatus write(const ConstPlane (&planes)[3]);
    TransportStatus read(const MutablePlane (&planes)[3]) const;
    mach_port_t createMachPort() const;
    IOSurfaceRef get() const;
    size_t width() const;
    size_t height() const;
private:
    I420Surface(IOSurfaceRef surface, size_t width, size_t height);
    bool validate() const;
    IOSurfaceRef surface_ = nullptr;
    size_t width_ = 0;
    size_t height_ = 0;
};

}
