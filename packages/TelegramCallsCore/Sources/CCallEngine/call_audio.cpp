#include "call_audio.h"

#include <algorithm>
#include <cstring>

namespace call_engine {

void AudioTap::setEnabled(bool isEnabled) {
    std::lock_guard<std::mutex> lock(_mutex);
    _first = 0;
    _count = 0;
    _chunks.resize(isEnabled ? kChunks : 0);
    _chunks.shrink_to_fit();
    _isEnabled.store(isEnabled, std::memory_order_relaxed);
}

void AudioTap::push(uint32_t source, const void *samples, size_t frames, size_t bytesPerFrame, size_t channels, uint32_t sampleRate) {
    if (!_isEnabled.load(std::memory_order_relaxed) || samples == nullptr || channels == 0 || sampleRate == 0 || bytesPerFrame != channels * sizeof(int16_t)) {
        return;
    }
    const auto *values = static_cast<const int16_t *>(samples);
    if (std::all_of(values, values + frames * channels, [](int16_t value) { return value == 0; })) {
        return;
    }
    std::unique_lock<std::mutex> lock(_mutex, std::try_to_lock);
    if (!lock) {
        return;
    }
    for (size_t offset = 0; offset < frames && _count < _chunks.size();) {
        Chunk &chunk = _chunks[(_first + _count) % _chunks.size()];
        const size_t count = std::min(chunk.values.size(), frames - offset);
        for (size_t frame = 0; frame < count; frame++) {
            int32_t sum = 0;
            for (size_t channel = 0; channel < channels; channel++) {
                sum += values[(offset + frame) * channels + channel];
            }
            chunk.values[frame] = static_cast<int16_t>(sum / static_cast<int32_t>(channels));
        }
        chunk.samples = {source, static_cast<int32_t>(sampleRate), count * sizeof(int16_t)};
        _count++;
        offset += count;
    }
}

CallEngineSamples AudioTap::next(uint8_t *bytes, size_t capacity) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (_count == 0 || _chunks[_first].samples.byteCount > capacity) {
        return {};
    }
    const Chunk &chunk = _chunks[_first];
    memcpy(bytes, chunk.values.data(), chunk.samples.byteCount);
    _first = (_first + 1) % _chunks.size();
    _count--;
    return chunk.samples;
}

void SampleRing::push(const int16_t *samples, size_t count) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (count > kSamples) {
        samples += count - kSamples;
        count = kSamples;
    }
    for (size_t index = 0; index < count; index++) {
        _samples[(_first + _count + index) % kSamples] = samples[index];
    }
    const size_t total = _count + count;
    _first = total > kSamples ? (_first + total - kSamples) % kSamples : _first;
    _count = std::min(total, kSamples);
}

size_t SampleRing::pull(int16_t *samples, size_t capacity) {
    std::lock_guard<std::mutex> lock(_mutex);
    const size_t count = std::min(capacity, _count);
    for (size_t index = 0; index < count; index++) {
        samples[index] = _samples[(_first + index) % kSamples];
    }
    _first = (_first + count) % kSamples;
    _count -= count;
    return count;
}

int32_t Pace::microsecondsToWait() {
    using namespace std::chrono;
    const auto now = steady_clock::now();
    if (_next + milliseconds(100) < now) {
        _next = now;
    }
    _next += milliseconds(10);
    return static_cast<int32_t>(std::max<int64_t>(0, duration_cast<microseconds>(_next - now).count()));
}

tgcalls::AudioFrame PushedRecorder::Record() {
    const size_t count = _ring->pull(_samples.data(), _samples.size());
    std::fill(_samples.begin() + count, _samples.end(), 0);
    return {_samples.data(), _samples.size(), sizeof(int16_t), 1, 48000, 0, 0};
}

bool PulledRenderer::Render(const tgcalls::AudioFrame &frame) {
    if (frame.num_channels == 1) {
        _ring->push(frame.audio_samples, frame.num_samples);
    }
    return true;
}

}
