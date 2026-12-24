#include "call_broadcast.h"

#include "api/environment/environment_factory.h"
#include "api/video/encoded_image.h"
#include "api/video_codecs/video_decoder.h"
#include "api/video_codecs/video_decoder_factory.h"
#include "modules/audio_device/include/audio_device_data_observer.h"
#include "platform/PlatformInterface.h"
#include "rtc_base/thread.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace call_engine {

namespace {

constexpr size_t kLargestFilm = 32 * 1024 * 1024;
constexpr size_t kMostFrames = 512;
constexpr size_t kMostVoices = 256;
constexpr size_t kLongestSound = 48000;
constexpr size_t kFramesAhead = 3;
constexpr double kSecondsAhead = 0.15;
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

std::pair<const char *, webrtc::VideoCodecType> codecKind(CallEngineCodec codec) {
    switch (codec) {
        case CallEngineCodecH264: break;
        case CallEngineCodecHEVC: return {"H265", webrtc::kVideoCodecH265};
        case CallEngineCodecVP8: return {"VP8", webrtc::kVideoCodecVP8};
        case CallEngineCodecVP9: return {"VP9", webrtc::kVideoCodecVP9};
        case CallEngineCodecAV1: return {"AV1", webrtc::kVideoCodecAV1};
    }
    return {"H264", webrtc::kVideoCodecH264};
}

}

class BroadcastDecoder final : public webrtc::DecodedImageCallback {
public:
    explicit BroadcastDecoder(const BroadcastFilm &film)
        : codec(film.codec), _factory(tgcalls::PlatformInterface::SharedInstance()->makeVideoDecoderFactory()),
          _decoder(_factory->Create(webrtc::CreateEnvironment(), webrtc::SdpVideoFormat(codecKind(codec).first))) {
        webrtc::VideoDecoder::Settings settings;
        settings.set_codec_type(codecKind(codec).second);
        settings.set_number_of_cores(2);
        settings.set_max_render_resolution({film.width, film.height});
        if (_decoder && !_decoder->Configure(settings)) {
            _decoder = nullptr;
        }
        if (_decoder) {
            _decoder->RegisterDecodeCompleteCallback(this);
        }
    }

    ~BroadcastDecoder() override {
        if (_decoder) {
            _decoder->Release();
        }
    }

    uint32_t reserve(size_t count) {
        std::lock_guard<std::mutex> lock(_mutex);
        _first = std::exchange(_next, _next + static_cast<uint32_t>(count));
        _decoded.clear();
        return _first;
    }

    void decode(const BroadcastFilm &film, const BroadcastFrame &frame, uint32_t stamp) {
        if (!_decoder) {
            return;
        }
        webrtc::EncodedImage image;
        image.SetEncodedData(webrtc::EncodedImageBuffer::Create(frame.bytes.data(), frame.bytes.size()));
        image.SetRtpTimestamp(stamp);
        image.SetFrameType(frame.isKey ? webrtc::VideoFrameType::kVideoFrameKey : webrtc::VideoFrameType::kVideoFrameDelta);
        image._encodedWidth = static_cast<uint32_t>(film.width);
        image._encodedHeight = static_cast<uint32_t>(film.height);
        _decoder->Decode(image, 0);
    }

    int32_t Decoded(webrtc::VideoFrame &frame) override {
        std::lock_guard<std::mutex> lock(_mutex);
        if (frame.rtp_timestamp() - _first < _next - _first) {
            _decoded.insert_or_assign(frame.rtp_timestamp(), frame);
        }
        return 0;
    }

    template <typename Action>
    auto use(Action action) {
        std::lock_guard<std::mutex> lock(_mutex);
        return action(_decoded);
    }

    const CallEngineCodec codec;

private:
    std::mutex _mutex;
    std::map<uint32_t, webrtc::VideoFrame> _decoded;
    uint32_t _first = 0;
    uint32_t _next = 0;
    const std::unique_ptr<webrtc::VideoDecoderFactory> _factory;
    std::unique_ptr<webrtc::VideoDecoder> _decoder;
};

struct BroadcastPart {
    explicit BroadcastPart(BroadcastFilm film) : film(std::move(film)) {
        for (const auto &frame : this->film.frames) {
            times.push_back(frame.microseconds);
        }
        std::sort(times.begin(), times.end());
    }

    void prepare(int64_t microseconds, std::unique_ptr<BroadcastDecoder> &idle) {
        if (!decoder) {
            decoder = idle && idle->codec == film.codec ? std::move(idle) : std::make_unique<BroadcastDecoder>(film);
            first = decoder->reserve(film.frames.size());
        }
        const auto due = static_cast<size_t>(std::upper_bound(times.begin(), times.end(), microseconds) - times.begin()) + kFramesAhead;
        for (; fed < std::min(due, film.frames.size()); fed++) {
            decoder->decode(film, film.frames[fed], first + static_cast<uint32_t>(fed));
        }
    }

    std::optional<std::pair<int64_t, webrtc::VideoFrame>> frameAt(int64_t microseconds, std::unique_ptr<BroadcastDecoder> &idle) {
        prepare(microseconds, idle);
        return decoder->use([&](std::map<uint32_t, webrtc::VideoFrame> &decoded) {
            const auto time = [&](const auto &item) { return film.frames[item.first - first].microseconds; };
            auto best = decoded.end();
            for (auto item = decoded.begin(); item != decoded.end(); ++item) {
                if (best == decoded.end() || (time(*item) <= microseconds ? time(*best) > microseconds || time(*item) >= time(*best) : time(*best) > microseconds && time(*item) < time(*best))) {
                    best = item;
                }
            }
            std::optional<std::pair<int64_t, webrtc::VideoFrame>> shown;
            if (best != decoded.end()) {
                shown.emplace(time(*best), best->second);
                std::erase_if(decoded, [&](const auto &item) { return time(item) < shown->first; });
            }
            return shown;
        });
    }

    const BroadcastFilm film;
    std::vector<int64_t> times;
    std::unique_ptr<BroadcastDecoder> decoder;
    uint32_t first = 0;
    size_t fed = 0;
};

std::optional<BroadcastPlayhead::Play> BroadcastPlayhead::at(double time) const {
    std::optional<Play> selected;
    for (const auto &play : _plays) {
        if (play.time <= time && (!selected || play.time >= selected->time)) {
            selected = play;
        }
    }
    return selected;
}

std::optional<BroadcastPlayhead::Play> BroadcastPlayhead::active(double now) {
    const auto selected = at(now);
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

    void add(int64_t timestamp, BroadcastFilm film) {
        lastTimestamp = std::max(lastTimestamp, timestamp);
        _thread->PostTask([this, timestamp, part = std::make_unique<BroadcastPart>(std::move(film))]() mutable {
            auto &parts = _parts.count(timestamp) == 0 ? _parts : _replacements;
            parts[timestamp] = std::move(part);
        });
    }

    void play(BroadcastPlayhead::Play play) {
        _thread->PostTask([this, play] { _playhead.add(play); });
    }

    int64_t lastTimestamp = std::numeric_limits<int64_t>::min();

private:
    using Parts = std::map<int64_t, std::unique_ptr<BroadcastPart>>;

    void tick() {
        const double now = Broadcast::now();
        if (const auto playing = _playhead.active(now)) {
            for (auto part = _parts.begin(); part != _parts.end() && part->first < playing->timestamp; part = _parts.erase(part)) {
                if (part->second->decoder) {
                    _idle = std::move(part->second->decoder);
                }
            }
            _replacements.erase(_replacements.begin(), _replacements.lower_bound(playing->timestamp));
            show(playing->timestamp, inPart(*playing, now));
        }
        if (const auto next = _playhead.at(now + kSecondsAhead); next && next->time > now) {
            if (const auto part = _parts.find(next->timestamp); part != _parts.end()) {
                part->second->prepare(inPart(*next, next->time), _idle);
            }
        }
        _thread->PostDelayedTask([this] { tick(); }, kTick);
    }

    static int64_t inPart(const BroadcastPlayhead::Play &play, double now) { return static_cast<int64_t>(std::clamp(play.position(now), -60.0, 60.0) * 1e6); }

    void show(int64_t timestamp, int64_t microseconds) {
        std::unique_ptr<BroadcastDecoder> none;
        const auto replacement = _replacements.find(timestamp);
        if (replacement != _replacements.end() && replacement->second->frameAt(microseconds, none)) {
            _parts[timestamp] = std::move(replacement->second);
            _replacements.erase(replacement);
            _shown.reset();
        }
        const auto part = _parts.find(timestamp);
        auto next = part == _parts.end() ? std::nullopt : part->second->frameAt(microseconds, _idle);
        if (!next || _shown == std::make_pair(timestamp, next->first)) {
            return;
        }
        _shown = std::make_pair(timestamp, next->first);
        const int32_t rotation = part->second->film.rotation;
        next->second.set_rotation(rotation == 90 || rotation == 180 || rotation == 270 ? static_cast<webrtc::VideoRotation>(rotation) : webrtc::kVideoRotation_0);
        _show(next->second);
    }

    const std::function<void(const webrtc::VideoFrame &)> _show;
    std::unique_ptr<BroadcastDecoder> _idle;
    Parts _parts;
    Parts _replacements;
    BroadcastPlayhead _playhead;
    std::optional<std::pair<int64_t, int64_t>> _shown;
    const std::unique_ptr<webrtc::Thread> _thread;
};

Broadcast::Broadcast(Show show) : _show(std::move(show)), _core(std::make_shared<broadcast_audio::Core>()) {}

Broadcast::~Broadcast() { setPlaying(false); }

double Broadcast::now() {
    return static_cast<double>(broadcast_audio::defaultClockMicroseconds()) / 1e6;
}

void Broadcast::setPlaying(bool isPlaying) {
    std::map<std::string, std::unique_ptr<BroadcastScreen>> screens;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        _core->setActive(isPlaying);
        if (isPlaying) {
            return;
        }
        _core->reset();
        _voices.clear();
        _playhead = {};
        std::swap(screens, _screens);
    }
}

void Broadcast::setVolume(uint32_t source, double volume) {
    std::lock_guard<std::mutex> lock(_mutex);
    _core->setVolume(source, static_cast<float>(volume));
}

void Broadcast::addVoice(BroadcastVoice voice) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (_voices.size() < kMostVoices && voice.start < kLongestSound && voice.samples.size() <= kLongestSound - voice.start) {
        _voices.push_back(std::move(voice));
    }
}

void Broadcast::addSound(int64_t timestamp) {
    std::lock_guard<std::mutex> lock(_mutex);
    std::vector<broadcast_audio::ChannelSamples> channels;
    for (const auto &voice : _voices) {
        channels.push_back({voice.source, voice.samples.data(), voice.samples.size(), voice.start});
    }
    if (_core->isActive()) {
        _core->enqueueSegment(timestamp, channels.data(), channels.size());
    }
    _voices.clear();
}

void Broadcast::addFrame(BroadcastFrame frame) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (_frames.size() < kMostFrames && !frame.bytes.empty() && frame.bytes.size() <= kLargestFilm - _frameBytes) {
        _frameBytes += frame.bytes.size();
        _frames.push_back(std::move(frame));
    }
}

void Broadcast::addFilm(const std::string &endpoint, int64_t timestamp, BroadcastFilm film) {
    std::lock_guard<std::mutex> lock(_mutex);
    film.frames = std::exchange(_frames, {});
    _frameBytes = 0;
    if (!_core->isActive() || film.frames.empty()) {
        return;
    }
    auto &screen = _screens[endpoint];
    if (!screen) {
        screen = std::make_unique<BroadcastScreen>(_playhead, [show = _show, endpoint](const webrtc::VideoFrame &frame) { show(endpoint, frame); });
    }
    screen->add(timestamp, std::move(film));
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
