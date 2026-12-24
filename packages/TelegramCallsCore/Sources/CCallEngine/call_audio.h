#pragma once

#include "call_engine.h"

#include <array>
#include <atomic>
#include <chrono>
#include <memory>
#include <mutex>
#include <vector>

#include "FakeAudioDeviceModule.h"
#include "modules/audio_device/include/audio_device_data_observer.h"

namespace call_engine {

class AudioTap {
public:
    void setEnabled(bool isEnabled);
    void push(uint32_t source, const void *samples, size_t frames, size_t bytesPerFrame, size_t channels, uint32_t sampleRate);
    CallEngineSamples next(uint8_t *bytes, size_t capacity);

private:
    struct Chunk {
        CallEngineSamples samples = {};
        std::array<int16_t, 480> values = {};
    };
    static constexpr size_t kChunks = 512;

    std::atomic<bool> _isEnabled{false};
    std::mutex _mutex;
    std::vector<Chunk> _chunks;
    size_t _first = 0;
    size_t _count = 0;
};

class AudioTapObserver final : public webrtc::AudioDeviceDataObserver {
public:
    AudioTapObserver(std::shared_ptr<AudioTap> tap, std::shared_ptr<std::atomic<bool>> isMuted) : _tap(std::move(tap)), _isMuted(std::move(isMuted)) {}

    void OnCaptureData(const void *samples, size_t frames, size_t bytesPerFrame, size_t channels, uint32_t sampleRate) override {
        if (!_isMuted->load(std::memory_order_relaxed)) {
            _tap->push(0, samples, frames, bytesPerFrame, channels, sampleRate);
        }
    }

    void OnRenderData(const void *samples, size_t frames, size_t bytesPerFrame, size_t channels, uint32_t sampleRate) override {
        _tap->push(1, samples, frames, bytesPerFrame, channels, sampleRate);
    }

private:
    std::shared_ptr<AudioTap> _tap;
    std::shared_ptr<std::atomic<bool>> _isMuted;
};

class SampleRing {
public:
    void push(const int16_t *samples, size_t count);
    size_t pull(int16_t *samples, size_t capacity);

private:
    static constexpr size_t kSamples = 48000;

    std::mutex _mutex;
    std::vector<int16_t> _samples = std::vector<int16_t>(kSamples);
    size_t _first = 0;
    size_t _count = 0;
};

class Pace {
public:
    int32_t microsecondsToWait();

private:
    std::chrono::steady_clock::time_point _next;
};

class PushedRecorder final : public tgcalls::FakeAudioDeviceModule::Recorder {
public:
    explicit PushedRecorder(std::shared_ptr<SampleRing> ring) : _ring(std::move(ring)) {}
    tgcalls::AudioFrame Record() override;
    int32_t WaitForUs() override { return _pace.microsecondsToWait(); }

private:
    std::shared_ptr<SampleRing> _ring;
    std::array<int16_t, 480> _samples = {};
    Pace _pace;
};

class PulledRenderer final : public tgcalls::FakeAudioDeviceModule::Renderer {
public:
    explicit PulledRenderer(std::shared_ptr<SampleRing> ring) : _ring(std::move(ring)) {}
    bool Render(const tgcalls::AudioFrame &frame) override;
    int32_t WaitForUs() override { return _pace.microsecondsToWait(); }

private:
    std::shared_ptr<SampleRing> _ring;
    Pace _pace;
};

}
