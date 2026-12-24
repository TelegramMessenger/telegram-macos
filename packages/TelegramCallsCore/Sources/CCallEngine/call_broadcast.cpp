#include "call_broadcast.h"

#include "macos/Sources/BroadcastMedia/BroadcastPartHeader.h"
#include "macos/Sources/BroadcastMedia/BroadcastVideoDecoder.h"

#include "api/video/i420_buffer.h"
#include "modules/audio_device/include/audio_device_data_observer.h"
#include "rtc_base/thread.h"

#include <cmath>
#include <limits>

namespace call_engine {

namespace {

constexpr size_t kLargestPart = 32 * 1024 * 1024;
constexpr auto kTick = webrtc::TimeDelta::Millis(16);

class PlayoutReplacement final : public webrtc::AudioDeviceDataObserver {
public:
    explicit PlayoutReplacement(std::shared_ptr<broadcast_audio::Core> core) : _core(std::move(core)) {}

    void OnCaptureData(const void *, size_t, size_t, size_t, uint32_t) override {}

    void OnRenderData(const void *samples, size_t frames, size_t bytesPerFrame, size_t channels, uint32_t sampleRate) override {
        if (bytesPerFrame == channels * sizeof(int16_t)) {
            _core->render(const_cast<int16_t *>(static_cast<const int16_t *>(samples)), frames, channels, sampleRate);
        }
    }

private:
    const std::shared_ptr<broadcast_audio::Core> _core;
};

std::unique_ptr<webrtc::Thread> startThread(const char *name) {
    auto thread = webrtc::Thread::Create();
    thread->SetName(name, nullptr);
    thread->Start();
    return thread;
}

std::optional<webrtc::VideoFrame> makeFrame(const broadcast_media::VideoFrame &frame) {
    webrtc::scoped_refptr<webrtc::VideoFrameBuffer> buffer;
#ifdef __APPLE__
    if (frame.pixelBuffer) {
        buffer = wrapPixels(frame.pixelBuffer);
    }
#endif
    if (!buffer && frame.width > 0 && frame.height > 0 && !frame.y.empty() && !frame.u.empty() && !frame.v.empty()) {
        buffer = webrtc::I420Buffer::Copy(frame.width, frame.height, frame.y.data(), frame.strideY, frame.u.data(), frame.strideU, frame.v.data(), frame.strideV);
    }
    if (!buffer) {
        return std::nullopt;
    }
    const bool isTurned = frame.rotation == 90 || frame.rotation == 180 || frame.rotation == 270;
    return webrtc::VideoFrame::Builder().set_video_frame_buffer(buffer).set_rotation(isTurned ? static_cast<webrtc::VideoRotation>(frame.rotation) : webrtc::kVideoRotation_0).build();
}

}

std::optional<BroadcastPlayhead::Play> BroadcastPlayhead::active(double now) {
    std::optional<Play> selected;
    for (const auto &play : _plays) {
        if (play.time <= now && (!selected || play.time >= selected->time)) {
            selected = play;
        }
    }
    if (selected) {
        std::erase_if(_plays, [&](const Play &play) { return play.time <= now; });
        _plays.insert(_plays.begin(), *selected);
    }
    return selected;
}

class BroadcastScreen {
public:
    BroadcastScreen(BroadcastPlayhead playhead, std::function<void(const webrtc::VideoFrame &)> show) : _show(std::move(show)), _playhead(std::move(playhead)), _thread(startThread("broadcast video")) {
        _thread->PostTask([this] { tick(); });
    }

    ~BroadcastScreen() { _thread->Stop(); }

    void add(int64_t timestamp, std::vector<uint8_t> bytes) {
        lastTimestamp = std::max(lastTimestamp, timestamp);
        _thread->PostTask([this, timestamp, bytes = std::move(bytes)] {
            if (auto part = broadcast_media::VideoPart::open(_decoder, bytes.data(), bytes.size())) {
                auto &parts = _parts.count(timestamp) == 0 ? _parts : _replacements;
                parts[timestamp] = std::move(part);
            }
        });
    }

    void play(BroadcastPlayhead::Play play) {
        _thread->PostTask([this, play] { _playhead.add(play); });
    }

    int64_t lastTimestamp = std::numeric_limits<int64_t>::min();

private:
    using Parts = std::map<int64_t, std::unique_ptr<broadcast_media::VideoPart>>;

    void tick() {
        const double now = Broadcast::now();
        if (const auto playing = _playhead.active(now)) {
            _parts.erase(_parts.begin(), _parts.lower_bound(playing->timestamp));
            _replacements.erase(_replacements.begin(), _replacements.lower_bound(playing->timestamp));
            show(playing->timestamp, playing->position(now));
        }
        _thread->PostDelayedTask([this] { tick(); }, kTick);
    }

    void show(int64_t timestamp, double position) {
        if (auto replacement = _replacements.extract(timestamp)) {
            if (replacement.mapped()->frameAt(position)) {
                _parts[timestamp] = std::move(replacement.mapped());
                _shown.reset();
            }
        }
        const auto part = _parts.find(timestamp);
        const auto *decoded = part == _parts.end() ? nullptr : part->second->frameAt(position);
        if (!decoded || _shown == std::make_pair(timestamp, decoded->index)) {
            return;
        }
        _shown = std::make_pair(timestamp, decoded->index);
        if (const auto frame = makeFrame(*decoded)) {
            _show(*frame);
        }
    }

    const std::function<void(const webrtc::VideoFrame &)> _show;
    const std::shared_ptr<broadcast_media::VideoDecoder> _decoder = std::make_shared<broadcast_media::VideoDecoder>(true);
    Parts _parts;
    Parts _replacements;
    BroadcastPlayhead _playhead;
    std::optional<std::pair<int64_t, int>> _shown;
    const std::unique_ptr<webrtc::Thread> _thread;
};

Broadcast::Broadcast(Show show) : _show(std::move(show)), _core(std::make_shared<broadcast_audio::Core>()) {}

Broadcast::~Broadcast() { setPlaying(false); }

double Broadcast::now() {
    return static_cast<double>(broadcast_audio::defaultClockMicroseconds()) / 1e6;
}

void Broadcast::setPlaying(bool isPlaying) {
    std::map<std::string, std::unique_ptr<BroadcastScreen>> screens;
    std::unique_ptr<webrtc::Thread> decoder;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        _core->setActive(isPlaying);
        if (isPlaying) {
            return;
        }
        _run++;
        _core->reset();
        _playhead = {};
        std::swap(screens, _screens);
        std::swap(decoder, _decoder);
    }
    if (decoder) {
        decoder->Stop();
    }
}

void Broadcast::setVolume(uint32_t source, double volume) {
    std::lock_guard<std::mutex> lock(_mutex);
    _core->setVolume(source, static_cast<float>(volume));
}

void Broadcast::addSound(int64_t timestamp, std::vector<uint8_t> bytes) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_core->isActive()) {
        return;
    }
    if (!_decoder) {
        _decoder = startThread("broadcast sound");
    }
    _decoder->PostTask([this, timestamp, run = _run, bytes = std::move(bytes)] {
        const auto sound = readBroadcastSound(bytes.data(), bytes.size(), true);
        std::lock_guard<std::mutex> lock(_mutex);
        if (!sound || run != _run) {
            return;
        }
        std::vector<broadcast_audio::ChannelSamples> channels;
        for (const auto &voice : sound->voices) {
            channels.push_back({voice.source, voice.samples.data(), voice.samples.size(), voice.start});
        }
        _core->enqueueSegment(timestamp, channels.data(), channels.size());
    });
}

void Broadcast::addVideo(const std::string &endpoint, int64_t timestamp, std::vector<uint8_t> bytes) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_core->isActive() || bytes.size() > kLargestPart) {
        return;
    }
    auto &screen = _screens[endpoint];
    if (!screen) {
        screen = std::make_unique<BroadcastScreen>(_playhead, [show = _show, endpoint](const webrtc::VideoFrame &frame) { show(endpoint, frame); });
    }
    screen->add(timestamp, std::move(bytes));
}

void Broadcast::play(BroadcastPlayhead::Play play) {
    std::vector<std::unique_ptr<BroadcastScreen>> finished;
    std::lock_guard<std::mutex> lock(_mutex);
    if (!_core->isActive() || !std::isfinite(play.time)) {
        return;
    }
    _core->play(play.timestamp, std::llround(play.time * 1e6), play.offset);
    _playhead.add(play);
    const auto playing = _playhead.active(now());
    for (auto screen = _screens.begin(); screen != _screens.end();) {
        if (playing && screen->second->lastTimestamp < playing->timestamp) {
            finished.push_back(std::move(screen->second));
            screen = _screens.erase(screen);
        } else {
            screen->second->play(play);
            ++screen;
        }
    }
}

std::vector<CallEngineVoice> Broadcast::takeVoices() {
    std::lock_guard<std::mutex> lock(_mutex);
    std::vector<CallEngineVoice> voices;
    for (const auto &level : _core->takeLevels()) {
        voices.push_back({.source = level.ssrc, .level = level.level, .isSpeaking = level.voice});
    }
    return voices;
}

AudioModule Broadcast::replacePlayout(AudioModule module) const {
    return module ? webrtc::CreateAudioDeviceWithDataObserver(module, std::make_unique<PlayoutReplacement>(_core)) : nullptr;
}

}
