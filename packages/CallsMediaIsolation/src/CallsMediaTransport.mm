#include "CallsMediaTransport.hpp"
#import <Foundation/Foundation.h>
#include <CoreVideo/CoreVideo.h>
#include <algorithm>
#include <cstring>
#include <limits>
#include <new>
#include <utility>

namespace calls::media {

static_assert(std::atomic<uint64_t>::is_always_lock_free);
static_assert(std::atomic<uint32_t>::is_always_lock_free);
static_assert(std::atomic<int16_t>::is_always_lock_free);
static_assert(audioMaximumPacketBlocks <= audioRingSlots);

static TransportStatus audioHeaderStatus(const SharedAudioRing &ring, uint64_t generation) {
    if (generation == 0 || ring.magic.load(std::memory_order_acquire) != audioRingMagic || ring.sampleRate.load(std::memory_order_acquire) != audioSampleRate) return TransportStatus::invalid;
    if (ring.generation.load(std::memory_order_acquire) != generation) return TransportStatus::stale;
    return TransportStatus::ok;
}

void initializeAudioRing(SharedAudioRing &ring, uint64_t generation) {
    new (&ring) SharedAudioRing;
    ring.generation.store(generation, std::memory_order_release);
}

AudioProducer::AudioProducer(SharedAudioRing &ring, uint64_t generation) : ring_(ring), generation_(generation) {}

TransportStatus AudioProducer::capacityStatus(size_t blocks) const {
    auto header = audioHeaderStatus(ring_, generation_);
    if (header != TransportStatus::ok) return header;
    if (blocks == 0 || blocks > audioRingSlots || position_ > std::numeric_limits<uint64_t>::max() - blocks) return TransportStatus::invalid;
    uint64_t consumed = ring_.consumed.load(std::memory_order_acquire);
    if (consumed > position_ || position_ - consumed > audioRingSlots) return TransportStatus::invalid;
    return audioRingSlots - (position_ - consumed) < blocks ? TransportStatus::full : TransportStatus::ok;
}

void AudioProducer::writeSamples(const int16_t *samples, uint32_t frames, uint32_t channels) {
    auto &slot = ring_.slots[position_ % audioRingSlots];
    slot.generation.store(generation_, std::memory_order_relaxed);
    slot.sequence.store(position_ + 1, std::memory_order_relaxed);
    slot.frames.store(frames, std::memory_order_relaxed);
    slot.channels.store(channels, std::memory_order_relaxed);
    for (size_t index = 0; index < frames * channels; ++index) slot.samples[index].store(samples[index], std::memory_order_relaxed);
    ++position_;
}

TransportStatus AudioProducer::push(const AudioBlock &block) {
    if (block.frames == 0 || block.frames > audioMaximumFrames || block.channels == 0 || block.channels > audioMaximumChannels) return TransportStatus::invalid;
    if (position_ == std::numeric_limits<uint64_t>::max()) return TransportStatus::invalid;
    if (block.generation != generation_ || block.sequence != position_ + 1) return TransportStatus::stale;
    auto capacity = capacityStatus(1);
    if (capacity != TransportStatus::ok) return capacity;
    writeSamples(block.samples, block.frames, block.channels);
    ring_.published.store(position_, std::memory_order_release);
    return TransportStatus::ok;
}

TransportStatus AudioProducer::pushPcm(const int16_t *samples, uint32_t frames, uint32_t channels) {
    if (!samples || frames == 0 || frames > audioMaximumPacketFrames || channels == 0 || channels > audioMaximumChannels) return TransportStatus::invalid;
    size_t blocks = (frames + audioMaximumFrames - 1) / audioMaximumFrames;
    auto capacity = capacityStatus(blocks);
    if (capacity != TransportStatus::ok) return capacity;
    for (size_t offset = 0; offset < frames; offset += audioMaximumFrames) {
        auto blockFrames = static_cast<uint32_t>(std::min<size_t>(audioMaximumFrames, frames - offset));
        writeSamples(samples + offset * channels, blockFrames, channels);
    }
    ring_.published.store(position_, std::memory_order_release);
    return TransportStatus::ok;
}

AudioConsumer::AudioConsumer(SharedAudioRing &ring, uint64_t generation) : ring_(ring), generation_(generation) {}

TransportStatus AudioConsumer::pop(AudioBlock &block) {
    auto header = audioHeaderStatus(ring_, generation_);
    if (header != TransportStatus::ok) return header;
    uint64_t published = ring_.published.load(std::memory_order_acquire);
    if (published < position_ || published - position_ > audioRingSlots || position_ == std::numeric_limits<uint64_t>::max()) return TransportStatus::invalid;
    if (published == position_) return TransportStatus::empty;
    auto &slot = ring_.slots[position_ % audioRingSlots];
    AudioBlock snapshot;
    snapshot.generation = slot.generation.load(std::memory_order_acquire);
    snapshot.sequence = slot.sequence.load(std::memory_order_acquire);
    snapshot.frames = slot.frames.load(std::memory_order_acquire);
    snapshot.channels = slot.channels.load(std::memory_order_acquire);
    if (snapshot.generation != generation_ || snapshot.sequence != position_ + 1) return TransportStatus::stale;
    if (snapshot.frames == 0 || snapshot.frames > audioMaximumFrames || snapshot.channels == 0 || snapshot.channels > audioMaximumChannels) return TransportStatus::invalid;
    for (size_t index = 0; index < snapshot.frames * snapshot.channels; ++index) snapshot.samples[index] = slot.samples[index].load(std::memory_order_relaxed);
    if (slot.generation.load(std::memory_order_acquire) != snapshot.generation || slot.sequence.load(std::memory_order_acquire) != snapshot.sequence || slot.frames.load(std::memory_order_acquire) != snapshot.frames || slot.channels.load(std::memory_order_acquire) != snapshot.channels) return TransportStatus::invalid;
    header = audioHeaderStatus(ring_, generation_);
    if (header != TransportStatus::ok) return header;
    block = snapshot;
    ++position_;
    ring_.consumed.store(position_, std::memory_order_release);
    return TransportStatus::ok;
}

static constexpr size_t maximumSurfaceDimension = 8192;
static constexpr size_t maximumSurfaceBytes = 128 * 1024 * 1024;

struct SurfaceLayout {
    size_t width[3] = {};
    size_t height[3] = {};
    size_t stride[3] = {};
    size_t offset[3] = {};
    size_t count[3] = {};
    size_t allocation = 0;
};

static bool surfaceLayout(size_t width, size_t height, SurfaceLayout &layout) {
    if (width == 0 || height == 0 || width > maximumSurfaceDimension || height > maximumSurfaceDimension) return false;
    for (size_t plane = 0; plane < 3; ++plane) {
        layout.width[plane] = plane == 0 ? width : (width + 1) / 2;
        layout.height[plane] = plane == 0 ? height : (height + 1) / 2;
        layout.stride[plane] = IOSurfaceAlignProperty(kIOSurfacePlaneBytesPerRow, layout.width[plane]);
        layout.offset[plane] = IOSurfaceAlignProperty(kIOSurfacePlaneOffset, layout.allocation);
        layout.count[plane] = IOSurfaceAlignProperty(kIOSurfacePlaneSize, layout.stride[plane] * layout.height[plane]);
        layout.allocation = layout.offset[plane] + layout.count[plane];
    }
    layout.allocation = IOSurfaceAlignProperty(kIOSurfaceAllocSize, layout.allocation);
    return layout.allocation <= maximumSurfaceBytes;
}

static bool planeFits(const void *bytes, size_t stride, size_t count, size_t width, size_t height) {
    if (bytes == nullptr || stride < width || stride > maximumSurfaceBytes) return false;
    if (height - 1 > (std::numeric_limits<size_t>::max() - width) / stride) return false;
    return (height - 1) * stride + width <= count;
}

I420Surface::I420Surface(IOSurfaceRef surface, size_t width, size_t height) : surface_(surface), width_(width), height_(height) {}

I420Surface::~I420Surface() {
    if (surface_) CFRelease(surface_);
}

I420Surface::I420Surface(I420Surface &&other) noexcept : surface_(std::exchange(other.surface_, nullptr)), width_(std::exchange(other.width_, 0)), height_(std::exchange(other.height_, 0)) {}

I420Surface &I420Surface::operator=(I420Surface &&other) noexcept {
    if (this != &other) {
        if (surface_) CFRelease(surface_);
        surface_ = std::exchange(other.surface_, nullptr);
        width_ = std::exchange(other.width_, 0);
        height_ = std::exchange(other.height_, 0);
    }
    return *this;
}

I420Surface I420Surface::create(size_t width, size_t height) {
    SurfaceLayout layout;
    if (!surfaceLayout(width, height, layout)) return {};
    NSMutableArray *planes = [NSMutableArray arrayWithCapacity:3];
    for (size_t plane = 0; plane < 3; ++plane) {
        [planes addObject:@{
            (__bridge NSString *)kIOSurfacePlaneWidth: @(layout.width[plane]),
            (__bridge NSString *)kIOSurfacePlaneHeight: @(layout.height[plane]),
            (__bridge NSString *)kIOSurfacePlaneBytesPerRow: @(layout.stride[plane]),
            (__bridge NSString *)kIOSurfacePlaneBytesPerElement: @1,
            (__bridge NSString *)kIOSurfacePlaneOffset: @(layout.offset[plane]),
            (__bridge NSString *)kIOSurfacePlaneSize: @(layout.count[plane])
        }];
    }
    NSDictionary *properties = @{
        (__bridge NSString *)kIOSurfaceWidth: @(width),
        (__bridge NSString *)kIOSurfaceHeight: @(height),
        (__bridge NSString *)kIOSurfacePixelFormat: @(kCVPixelFormatType_420YpCbCr8Planar),
        (__bridge NSString *)kIOSurfaceAllocSize: @(layout.allocation),
        (__bridge NSString *)kIOSurfacePlaneInfo: planes
    };
    I420Surface result(IOSurfaceCreate((__bridge CFDictionaryRef)properties), width, height);
    if (!result.validate()) return {};
    return result;
}

I420Surface I420Surface::fromMachPort(mach_port_t port, size_t width, size_t height) {
    SurfaceLayout layout;
    if (port == MACH_PORT_NULL || !surfaceLayout(width, height, layout)) return {};
    I420Surface result(IOSurfaceLookupFromMachPort(port), width, height);
    if (!result.validate()) return {};
    return result;
}

bool I420Surface::validate() const {
    SurfaceLayout layout;
    if (!surface_ || !surfaceLayout(width_, height_, layout)) return false;
    if (IOSurfaceGetWidth(surface_) != width_ || IOSurfaceGetHeight(surface_) != height_ || IOSurfaceGetPixelFormat(surface_) != kCVPixelFormatType_420YpCbCr8Planar || IOSurfaceGetPlaneCount(surface_) != 3 || IOSurfaceGetAllocSize(surface_) != layout.allocation) return false;
    for (size_t plane = 0; plane < 3; ++plane) {
        if (IOSurfaceGetWidthOfPlane(surface_, plane) != layout.width[plane] || IOSurfaceGetHeightOfPlane(surface_, plane) != layout.height[plane] || IOSurfaceGetBytesPerRowOfPlane(surface_, plane) != layout.stride[plane] || IOSurfaceGetBytesPerElementOfPlane(surface_, plane) != 1) return false;
        auto base = reinterpret_cast<uintptr_t>(IOSurfaceGetBaseAddress(surface_));
        auto planeBase = reinterpret_cast<uintptr_t>(IOSurfaceGetBaseAddressOfPlane(surface_, plane));
        if (base == 0 || planeBase < base || planeBase - base != layout.offset[plane]) return false;
    }
    return true;
}

I420Surface::operator bool() const { return surface_ != nullptr; }
IOSurfaceRef I420Surface::get() const { return surface_; }
size_t I420Surface::width() const { return width_; }
size_t I420Surface::height() const { return height_; }

TransportStatus I420Surface::write(const ConstPlane (&planes)[3]) {
    SurfaceLayout layout;
    if (!validate() || !surfaceLayout(width_, height_, layout)) return TransportStatus::invalid;
    for (size_t plane = 0; plane < 3; ++plane) if (!planeFits(planes[plane].bytes, planes[plane].stride, planes[plane].count, layout.width[plane], layout.height[plane])) return TransportStatus::invalid;
    if (IOSurfaceLock(surface_, 0, nullptr) != kIOReturnSuccess) return TransportStatus::invalid;
    for (size_t plane = 0; plane < 3; ++plane) {
        auto destination = static_cast<uint8_t *>(IOSurfaceGetBaseAddressOfPlane(surface_, plane));
        for (size_t row = 0; row < layout.height[plane]; ++row) std::memcpy(destination + row * layout.stride[plane], planes[plane].bytes + row * planes[plane].stride, layout.width[plane]);
    }
    return IOSurfaceUnlock(surface_, 0, nullptr) == kIOReturnSuccess ? TransportStatus::ok : TransportStatus::invalid;
}

TransportStatus I420Surface::read(const MutablePlane (&planes)[3]) const {
    SurfaceLayout layout;
    if (!validate() || !surfaceLayout(width_, height_, layout)) return TransportStatus::invalid;
    for (size_t plane = 0; plane < 3; ++plane) if (!planeFits(planes[plane].bytes, planes[plane].stride, planes[plane].count, layout.width[plane], layout.height[plane])) return TransportStatus::invalid;
    if (IOSurfaceLock(surface_, kIOSurfaceLockReadOnly, nullptr) != kIOReturnSuccess) return TransportStatus::invalid;
    for (size_t plane = 0; plane < 3; ++plane) {
        auto source = static_cast<const uint8_t *>(IOSurfaceGetBaseAddressOfPlane(surface_, plane));
        for (size_t row = 0; row < layout.height[plane]; ++row) std::memcpy(planes[plane].bytes + row * planes[plane].stride, source + row * layout.stride[plane], layout.width[plane]);
    }
    return IOSurfaceUnlock(surface_, kIOSurfaceLockReadOnly, nullptr) == kIOReturnSuccess ? TransportStatus::ok : TransportStatus::invalid;
}

mach_port_t I420Surface::createMachPort() const {
    return validate() ? IOSurfaceCreateMachPort(surface_) : MACH_PORT_NULL;
}

}
