#include "call_broadcast.h"
#include "call_conference.h"
#include "call_session.h"

#include "AudioFrame.h"
#include "StaticThreads.h"
#include "group/GroupInstanceCustomImpl.h"
#include "group/GroupInstanceImpl.h"
#include "group/GroupInstanceReferenceImpl.h"
#include "macos/Sources/BroadcastMedia/BroadcastPartHeader.h"
#include "platform/PlatformInterface.h"

namespace call_engine {

namespace {

constexpr size_t kUnansweredVoices = 1024;

using Identify = std::function<void(std::vector<tgcalls::MediaChannelDescription> &&)>;

class IdentifyTask final : public tgcalls::RequestMediaChannelDescriptionTask {
public:
    void cancel() override {}
};

class UnknownVoices {
public:
    explicit UnknownVoices(std::shared_ptr<Events> events) : _events(std::move(events)) {}

    void ask(const std::vector<uint32_t> &sources, Identify answer) {
        auto event = makeEvent(CallEngineEventUnknownVoices);
        {
            std::lock_guard<std::mutex> lock(_mutex);
            if (_answers.size() >= kUnansweredVoices) {
                return;
            }
            event.request = ++_last;
            _answers[event.request] = std::move(answer);
        }
        std::vector<CallEngineVoice> voices;
        for (const auto source : sources) {
            voices.push_back({.source = source});
        }
        _events->push(event, {}, std::move(voices));
    }

    void answer(int64_t request, const CallEngineMember *members, size_t count) {
        Identify answer;
        {
            std::lock_guard<std::mutex> lock(_mutex);
            const auto found = _answers.find(request);
            if (found == _answers.end()) {
                return;
            }
            answer = std::move(found->second);
            _answers.erase(found);
        }
        std::vector<tgcalls::MediaChannelDescription> descriptions;
        for (size_t index = 0; index < count; index++) {
            descriptions.push_back({.audioSsrc = members[index].source, .userId = members[index].user});
        }
        answer(std::move(descriptions));
    }

private:
    const std::shared_ptr<Events> _events;
    std::mutex _mutex;
    int64_t _last = 0;
    std::unordered_map<int64_t, Identify> _answers;
};

class Screens {
public:
    void add(const std::string &endpoint, VideoSink sink) {
        std::lock_guard<std::mutex> lock(_mutex);
        _sinks[endpoint].push_back(std::move(sink));
    }

    void show(const std::string &endpoint, const webrtc::VideoFrame &frame) {
        std::vector<std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>> shown;
        {
            std::lock_guard<std::mutex> lock(_mutex);
            auto &sinks = _sinks[endpoint];
            std::erase_if(sinks, [](const VideoSink &sink) { return sink.expired(); });
            for (const auto &sink : sinks) {
                shown.push_back(sink.lock());
            }
        }
        for (const auto &sink : shown) {
            if (sink) {
                sink->OnFrame(frame);
            }
        }
    }

private:
    std::mutex _mutex;
    std::unordered_map<std::string, std::vector<VideoSink>> _sinks;
};

tgcalls::VideoChannelDescription::Quality quality(CallEngineQuality quality) {
    switch (quality) {
        case CallEngineQualityThumbnail: break;
        case CallEngineQualityMedium: return tgcalls::VideoChannelDescription::Quality::Medium;
        case CallEngineQualityFull: return tgcalls::VideoChannelDescription::Quality::Full;
    }
    return tgcalls::VideoChannelDescription::Quality::Thumbnail;
}

tgcalls::VideoContentType contentType(CallEngineGroupVideo video) {
    switch (video) {
        case CallEngineGroupVideoCamera: return tgcalls::VideoContentType::Generic;
        case CallEngineGroupVideoScreen: return tgcalls::VideoContentType::Screencast;
        case CallEngineGroupVideoNone: break;
    }
    return tgcalls::VideoContentType::None;
}

}

class Group final : public Session {
public:
    Group(CallEngineID id, CallEngineGroupOptions options) : Session(id), unknown(std::make_shared<UnknownVoices>(events)), _options(options) {
        if (options.video != CallEngineGroupVideoScreen) {
            broadcast = std::make_shared<Broadcast>([screens = _screens](const std::string &endpoint, const webrtc::VideoFrame &frame) { screens->show(endpoint, frame); });
        }
    }

    void setText(CallEngineText text, const std::string &string) override {
        std::lock_guard<std::mutex> lock(mutex);
        switch (text) {
            case CallEngineTextLogPath: _config.logPath = filePath(string); break;
            case CallEngineTextStatisticsPath: _statisticsPath = string; break;
            case CallEngineTextAudioInput:
                _input = string;
                if (_instance) {
                    _instance->setAudioInputDevice(string);
                }
                break;
            case CallEngineTextAudioOutput:
                _output = string;
                if (_instance) {
                    _instance->setAudioOutputDevice(string);
                }
                break;
            case CallEngineTextVersion:
            case CallEngineTextCustomParameters: break;
        }
    }

    bool start(std::shared_ptr<tgcalls::VideoCaptureInterface> capture) override {
        std::lock_guard<std::mutex> lock(mutex);
        if (_instance) {
            return false;
        }
        noteStart();
        tgcalls::PlatformInterface::SharedInstance()->preferX264 = _options.prefersVP8;
        const bool isScreen = _options.video == CallEngineGroupVideoScreen;
        tgcalls::GroupInstanceDescriptor descriptor{
            .threads = tgcalls::StaticThreads::getThreads(),
            .config = _config,
            .statsLogPath = _statisticsPath,
            .networkStateUpdated = [events = events](tgcalls::GroupNetworkState state) { events->push(makeEvent(state.isConnected ? CallEngineEventConnected : CallEngineEventConnecting)); },
            .audioLevelsUpdated = [events = events, broadcast = broadcast](const tgcalls::GroupLevelsUpdate &levels) {
                std::vector<CallEngineVoice> voices;
                for (const auto &update : levels.updates) {
                    voices.push_back({.source = update.ssrc, .level = update.value.isMuted ? 0 : update.value.level, .isSpeaking = update.value.voice});
                }
                if (broadcast) {
                    const auto more = broadcast->takeVoices();
                    voices.insert(voices.end(), more.begin(), more.end());
                }
                events->push(makeEvent(CallEngineEventVoices), {}, std::move(voices));
            },
            .onAudioFrame = [tap = tap](uint32_t source, const tgcalls::AudioFrame &frame) {
                tap->push(source, frame.audio_samples, frame.num_samples, frame.num_channels * sizeof(int16_t), frame.num_channels, frame.samples_per_sec);
            },
            .initialInputDeviceId = _input,
            .initialOutputDeviceId = _output,
            .createAudioDeviceModule = !broadcast ? MakeAudio() : [make = makeAudio(_options.audio, _options.isAudioProcessed), broadcast = broadcast](webrtc::TaskQueueFactory *factory) { return broadcast->replacePlayout(make(factory)); },
            .videoCapture = std::move(capture),
            .outgoingAudioBitrateKbit = 32,
            .dredFixedPacketLossPercent = _options.dredLossPercent,
            .dredReceiveEnabled = _options.receivesDred,
            .opusDnnWeights = opusWeights,
            .disableAudioInput = _options.isListener,
            .videoContentType = contentType(_options.video),
            .videoCodecPreferences = _options.prefersVP8 ? std::vector<tgcalls::VideoCodecName>{tgcalls::VideoCodecName::VP8} : std::vector<tgcalls::VideoCodecName>{},
            .requestMediaChannelDescriptions = [unknown = unknown](const std::vector<uint32_t> &sources, Identify answer) {
                unknown->ask(sources, std::move(answer));
                return std::make_shared<IdentifyTask>();
            },
            .minOutgoingVideoBitrateKbit = 500,
            .e2eEncryptDecrypt = cipher(isScreen ? 1 : 0),
            .isConference = _options.isConference,
        };
        if (_options.usesReferenceEngine) {
            _instance = std::make_unique<tgcalls::GroupInstanceReferenceImpl>(std::move(descriptor));
#ifdef WEBRTC_LINUX
            if (!isScreen) {
                _instance->setAudioOutputDevice(_output);
            }
#endif
        } else {
            _instance = std::make_unique<tgcalls::GroupInstanceCustomImpl>(std::move(descriptor));
        }
        return true;
    }

    void stop() override {
        tap->setEnabled(false);
        if (broadcast) {
            broadcast->setPlaying(false);
        }
        std::unique_ptr<tgcalls::GroupInstanceInterface> instance;
        {
            std::lock_guard<std::mutex> lock(mutex);
            std::swap(instance, _instance);
        }
        auto stopped = [events = events] { events->push(makeEvent(CallEngineEventStopped)); };
        if (instance) {
            instance->stop(stopped);
        } else {
            stopped();
        }
    }

    void setMuted(bool isMuted) override {
        use([&](Instance &instance) { instance.setIsMuted(isMuted); });
    }

    void setCapture(std::shared_ptr<tgcalls::VideoCaptureInterface> capture) override {
        use([&](Instance &instance) { instance.setVideoCapture(std::move(capture)); });
    }

    bool show(const std::string &endpoint, VideoSink sink) override {
        return use([&](Instance &instance) {
            _screens->add(endpoint, sink);
            instance.addIncomingVideoOutput(endpoint, sink);
        });
    }

    void requestJoin() {
        use([&](Instance &instance) {
            instance.emitJoinPayload([events = events](const tgcalls::GroupJoinPayload &payload) {
                auto event = makeEvent(CallEngineEventJoinPayload);
                event.source = payload.audioSsrc;
                events->push(event, {payload.json.begin(), payload.json.end()});
            });
        });
    }

    using Instance = tgcalls::GroupInstanceInterface;

    template <typename Action>
    bool use(Action action) {
        std::lock_guard<std::mutex> lock(mutex);
        if (_instance) {
            action(*_instance);
        }
        return _instance != nullptr;
    }

    void addChannel(CallEngineChannel channel, const std::string &endpoint) {
        std::lock_guard<std::mutex> lock(mutex);
        _channels.push_back({.audioSsrc = channel.source, .userId = channel.user, .endpointId = endpoint, .minQuality = quality(channel.smallest), .maxQuality = quality(channel.largest)});
    }

    void addChannelSources(const std::string &semantics, const uint32_t *sources, size_t count) {
        std::lock_guard<std::mutex> lock(mutex);
        if (!_channels.empty()) {
            _channels.back().ssrcGroups.push_back({semantics, {sources, sources + count}});
        }
    }

    void requestChannels() {
        use([&](Instance &instance) { instance.setRequestedVideoChannels(std::exchange(_channels, {})); });
    }

    const std::shared_ptr<UnknownVoices> unknown;
    std::shared_ptr<Broadcast> broadcast;

private:
    std::function<std::vector<uint8_t>(const std::vector<uint8_t> &, int64_t, bool, int32_t)> cipher(int32_t channel) const {
        if (!_options.isEncrypted) {
            return nullptr;
        }
        return [conference = registry<Conference>().find(_options.conference), channel](const std::vector<uint8_t> &frame, int64_t user, bool isOutgoing, int32_t plainPrefix) -> std::vector<uint8_t> {
            if (!conference || plainPrefix < 0) {
                return {};
            }
            const std::string_view message(reinterpret_cast<const char *>(frame.data()), frame.size());
            const auto made = isOutgoing ? conference->encrypt(channel, message, static_cast<size_t>(plainPrefix)) : conference->decrypt(user, message);
            return made ? std::vector<uint8_t>(made->begin(), made->end()) : std::vector<uint8_t>();
        };
    }

    const CallEngineGroupOptions _options;
    const std::shared_ptr<Screens> _screens = std::make_shared<Screens>();
    std::vector<tgcalls::VideoChannelDescription> _channels;
    tgcalls::GroupConfig _config;
    std::string _statisticsPath;
    std::string _input;
    std::string _output;
    std::unique_ptr<Instance> _instance;
};

}

using namespace call_engine;

namespace {

template <typename Action>
void use(CallEngineID group, Action action) {
    if (auto found = findSession<Group>(group)) {
        found->use(action);
    }
}

template <typename Action>
void useBroadcast(CallEngineID group, Action action) {
    if (auto found = findSession<Group>(group); found && found->broadcast) {
        action(*found->broadcast);
    }
}

}

extern "C" {

CallEngineID call_engine_group(CallEngineGroupOptions options) {
    const CallEngineID id = makeID();
    registry<Session>().add(id, std::make_shared<Group>(id, options));
    return id;
}

void call_engine_group_set_connected(CallEngineID group, bool isConnected) {
    use(group, [&](Group::Instance &instance) {
        instance.setConnectionMode(isConnected ? tgcalls::GroupConnectionMode::GroupConnectionModeRtc : tgcalls::GroupConnectionMode::GroupConnectionModeNone);
    });
}

void call_engine_group_request_join(CallEngineID group) {
    if (auto found = findSession<Group>(group)) {
        found->requestJoin();
    }
}

void call_engine_group_join(CallEngineID group, const char *response) {
    use(group, [&](Group::Instance &instance) { instance.setJoinResponsePayload(response); });
}

void call_engine_group_identify(CallEngineID group, int64_t request, const CallEngineMember *members, size_t count) {
    if (auto found = findSession<Group>(group)) {
        found->unknown->answer(request, members, count);
    }
}

void call_engine_group_remove(CallEngineID group, const uint32_t *sources, size_t count) {
    use(group, [&](Group::Instance &instance) { instance.removeSsrcs({sources, sources + count}); });
}

void call_engine_group_set_volume(CallEngineID group, uint32_t source, double volume) {
    use(group, [&](Group::Instance &instance) { instance.setVolume(source, volume); });
    useBroadcast(group, [&](Broadcast &broadcast) { broadcast.setVolume(source, volume); });
}

void call_engine_group_set_noise_suppression(CallEngineID group, bool isEnabled) {
    use(group, [&](Group::Instance &instance) { instance.setIsNoiseSuppressionEnabled(isEnabled); });
}

void call_engine_group_add_channel(CallEngineID group, CallEngineChannel channel, const char *endpoint) {
    if (auto found = findSession<Group>(group)) {
        found->addChannel(channel, endpoint);
    }
}

void call_engine_group_add_channel_sources(CallEngineID group, const char *semantics, const uint32_t *sources, size_t count) {
    if (auto found = findSession<Group>(group)) {
        found->addChannelSources(semantics, sources, count);
    }
}

void call_engine_group_request_channels(CallEngineID group) {
    if (auto found = findSession<Group>(group)) {
        found->requestChannels();
    }
}

double call_engine_broadcast_now(void) {
    return Broadcast::now();
}

size_t call_engine_broadcast_describe_sound(const uint8_t *bytes, size_t count) {
    const auto sound = readBroadcastSound(bytes, count, false);
    if (!sound) {
        return keepMade(std::nullopt);
    }
    auto text = std::to_string(sound->milliseconds);
    for (const auto &[endpoint, channel] : sound->videoChannels) {
        text += " " + std::to_string(channel) + " " + endpoint;
    }
    return keepMade(text);
}

bool call_engine_broadcast_find_slice(const uint8_t *bytes, size_t count, size_t *start, size_t *length) {
    const auto header = broadcast_media::parsePartHeaderLayout(bytes, count);
    if (!header || header->sliceOffset > count || header->sliceSize > count - header->sliceOffset) {
        return false;
    }
    *start = header->sliceOffset;
    *length = header->sliceSize;
    return true;
}

void call_engine_broadcast_set_playing(CallEngineID group, bool isPlaying) {
    useBroadcast(group, [&](Broadcast &broadcast) { broadcast.setPlaying(isPlaying); });
}

void call_engine_broadcast_add_sound(CallEngineID group, int64_t timestamp, const uint8_t *bytes, size_t count) {
    useBroadcast(group, [&](Broadcast &broadcast) { broadcast.addSound(timestamp, {bytes, bytes + count}); });
}

void call_engine_broadcast_add_video(CallEngineID group, const char *endpoint, int64_t timestamp, const uint8_t *bytes, size_t count) {
    useBroadcast(group, [&](Broadcast &broadcast) { broadcast.addVideo(endpoint, timestamp, {bytes, bytes + count}); });
}

void call_engine_broadcast_play(CallEngineID group, int64_t timestamp, double time, int32_t offset) {
    useBroadcast(group, [&](Broadcast &broadcast) { broadcast.play({timestamp, time, offset}); });
}

}
