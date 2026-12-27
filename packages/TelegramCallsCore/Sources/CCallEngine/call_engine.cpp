#include "call_conference.h"
#include "call_session.h"
#include "call_sound.h"

#include "StaticThreads.h"
#include "rtc_base/event.h"
#include "rtc_base/thread.h"
#include "v2/InstanceV2CompatImpl.h"
#include "v2/InstanceV2Impl.h"
#include "v2/InstanceV2ReferenceImpl.h"

#include <algorithm>
#ifdef _WIN32
#include "rtc_base/win32_socket_init.h"
#endif

namespace call_engine {

namespace {

std::atomic<CallEngineID> lastID{0};
std::atomic<void (*)(CallEngineID)> wakeHandler{nullptr};
std::atomic<void (*)(const char *)> logHandler{nullptr};
std::atomic<bool> isStarted{false};

CallEngineEventKind eventKind(tgcalls::State state) {
    switch (state) {
        case tgcalls::State::Established: return CallEngineEventConnected;
        case tgcalls::State::Failed: return CallEngineEventFailed;
        case tgcalls::State::Reconnecting: return CallEngineEventReconnecting;
        case tgcalls::State::WaitInit:
        case tgcalls::State::WaitInitAck: break;
    }
    return CallEngineEventConnecting;
}

CallEngineVideoActivity videoActivity(tgcalls::VideoState state) {
    switch (state) {
        case tgcalls::VideoState::Active: return CallEngineVideoActive;
        case tgcalls::VideoState::Paused: return CallEngineVideoPaused;
        case tgcalls::VideoState::Inactive: break;
    }
    return CallEngineVideoInactive;
}

const std::vector<std::string> &versions() {
    static const auto *value = [] {
        tgcalls::Register<tgcalls::InstanceV2Impl>();
        tgcalls::Register<tgcalls::InstanceV2ReferenceImpl>();
        tgcalls::Register<tgcalls::InstanceV2CompatImpl>();
        auto *found = new std::vector<std::string>(tgcalls::Meta::Versions());
        std::sort(found->begin(), found->end());
        return found;
    }();
    return *value;
}

void park(webrtc::Thread *thread) {
    auto parked = std::make_shared<webrtc::Event>();
    thread->PostTask([parked] {
        parked->Set();
        webrtc::Event().Wait(webrtc::Event::kForever, webrtc::Event::kForever);
    });
    parked->Wait(webrtc::TimeDelta::Millis(300));
}

}

class Call final : public Session {
public:
    Call(CallEngineID id, CallEngineOptions options) : Session(id), _options(options) {
        _config.initializationTimeout = 30.0;
        _config.receiveTimeout = 10.0;
        _config.enableP2P = options.allowsP2P;
        _config.enableNS = true;
        _config.enableAGC = true;
        _config.maxApiLayer = options.maxLayer;
        _config.enableHighBitrateVideo = true;
        _config.customParameters = "{}";
    }

    ~Call() override { stopInstance([](tgcalls::FinalState) {}); }

    void setText(CallEngineText text, const std::string &string) override {
        std::lock_guard<std::mutex> lock(mutex);
        switch (text) {
            case CallEngineTextVersion: _version = string; break;
            case CallEngineTextCustomParameters: _config.customParameters = string.empty() ? "{}" : string; break;
            case CallEngineTextLogPath: _config.logPath = filePath(string); break;
            case CallEngineTextStatisticsPath: _config.statsLogPath = filePath(string); break;
            case CallEngineTextAudioInput:
                _devices.audioInputId = soundID(string);
                if (_instance) {
                    _instance->setAudioInputDevice(_devices.audioInputId);
                }
                break;
            case CallEngineTextAudioOutput:
                _devices.audioOutputId = soundID(string);
                if (_instance) {
                    _instance->setAudioOutputDevice(_devices.audioOutputId);
                }
                break;
        }
    }

    bool setKey(const uint8_t *bytes, size_t count) {
        std::lock_guard<std::mutex> lock(mutex);
        if (count != tgcalls::EncryptionKey::kSize) {
            return false;
        }
        auto key = std::make_shared<std::array<uint8_t, tgcalls::EncryptionKey::kSize>>();
        std::copy_n(bytes, count, key->begin());
        _key = std::move(key);
        return true;
    }

    void add(tgcalls::RtcServer server) {
        std::lock_guard<std::mutex> lock(mutex);
        _servers.push_back(std::move(server));
    }

    void set(tgcalls::Proxy proxy) {
        std::lock_guard<std::mutex> lock(mutex);
        _proxy = std::make_unique<tgcalls::Proxy>(std::move(proxy));
    }

    bool start(std::shared_ptr<tgcalls::VideoCaptureInterface> capture) override {
        std::lock_guard<std::mutex> lock(mutex);
        if (_instance || !_key || !std::binary_search(versions().begin(), versions().end(), _version)) {
            return false;
        }
        noteStart();
        _instance = tgcalls::Meta::Create(_version, tgcalls::Descriptor{
            .version = _version,
            .config = _config,
            .proxy = std::move(_proxy),
            .rtcServers = _servers,
            .initialNetworkType = tgcalls::NetworkType::WiFi,
            .encryptionKey = tgcalls::EncryptionKey(_key, _options.isOutgoing),
            .mediaDevicesConfig = _devices,
            .videoCapture = std::move(capture),
            .stateUpdated = [events = events](tgcalls::State state) { events->push(makeEvent(eventKind(state))); },
            .signalBarsUpdated = [events = events](int bars) {
                auto event = makeEvent(CallEngineEventSignalBars);
                event.bars = bars;
                events->push(event);
            },
            .audioLevelUpdated = [events = events](float level) {
                auto event = makeEvent(CallEngineEventAudioLevel);
                event.value = level;
                events->push(event);
            },
            .remoteBatteryLevelIsLowUpdated = [events = events](bool isLow) {
                auto event = makeEvent(CallEngineEventRemoteBattery);
                event.flag = isLow;
                events->push(event);
            },
            .remoteMediaStateUpdated = [events = events](tgcalls::AudioState audio, tgcalls::VideoState video) {
                auto event = makeEvent(CallEngineEventRemoteMedia);
                event.flag = audio == tgcalls::AudioState::Active;
                event.video = videoActivity(video);
                events->push(event);
            },
            .remotePrefferedAspectRatioUpdated = [events = events](float aspect) {
                auto event = makeEvent(CallEngineEventRemoteAspect);
                event.value = aspect;
                events->push(event);
            },
            .signalingDataEmitted = [events = events](const std::vector<uint8_t> &data) { events->push(makeEvent(CallEngineEventSignaling), data); },
            .createAudioDeviceModule = audioModule(),
            .initialInputDeviceId = _devices.audioInputId,
            .initialOutputDeviceId = _devices.audioOutputId,
            .opusDnnWeights = opusWeights,
        });
        return _instance != nullptr;
    }

    void stop() override {
        auto stopped = [events = events](tgcalls::FinalState state) {
            auto event = makeEvent(CallEngineEventStopped);
            event.sentWifi = static_cast<int64_t>(state.trafficStats.bytesSentWifi);
            event.receivedWifi = static_cast<int64_t>(state.trafficStats.bytesReceivedWifi);
            event.sentCellular = static_cast<int64_t>(state.trafficStats.bytesSentMobile);
            event.receivedCellular = static_cast<int64_t>(state.trafficStats.bytesReceivedMobile);
            events->push(event);
        };
        tap->setEnabled(false);
        if (!stopInstance(stopped)) {
            stopped({});
        }
    }

    void setMuted(bool isMuted) override {
        _isMuted->store(isMuted, std::memory_order_relaxed);
        use([&](tgcalls::Instance &instance) { instance.setMuteMicrophone(isMuted); });
    }

    void setCapture(std::shared_ptr<tgcalls::VideoCaptureInterface> capture) override {
        use([&](tgcalls::Instance &instance) { instance.setVideoCapture(std::move(capture)); });
    }

    bool show(const std::string &, VideoSink sink) override {
        return use([&](tgcalls::Instance &instance) { instance.setIncomingVideoOutput(sink); });
    }

    template <typename Action>
    bool use(Action action) {
        std::lock_guard<std::mutex> lock(mutex);
        if (_instance) {
            action(*_instance);
        }
        return _instance != nullptr;
    }

private:
    MakeAudio audioModule() const {
        const auto make = makeAudio(_options.audio, _options.isAudioProcessed);
        return [make, tap = tap, isMuted = _isMuted](webrtc::TaskQueueFactory *factory) -> AudioModule {
            AudioModule module = make(factory);
            return module ? webrtc::CreateAudioDeviceWithDataObserver(module, std::make_unique<AudioTapObserver>(tap, isMuted)) : nullptr;
        };
    }

    bool stopInstance(std::function<void(tgcalls::FinalState)> completion) {
        std::unique_ptr<tgcalls::Instance> instance;
        {
            std::lock_guard<std::mutex> lock(mutex);
            std::swap(instance, _instance);
            _key = nullptr;
        }
        if (instance) {
            instance->stop(std::move(completion));
        }
        return instance != nullptr;
    }

    const CallEngineOptions _options;
    const std::shared_ptr<std::atomic<bool>> _isMuted = std::make_shared<std::atomic<bool>>(true);
    std::string _version;
    tgcalls::Config _config;
    tgcalls::MediaDevicesConfig _devices;
    std::vector<tgcalls::RtcServer> _servers;
    std::unique_ptr<tgcalls::Proxy> _proxy;
    std::shared_ptr<const std::array<uint8_t, tgcalls::EncryptionKey::kSize>> _key;
    std::unique_ptr<tgcalls::Instance> _instance;
};

void noteStart() {
#ifdef _WIN32
    static const auto *sockets = new webrtc::WinsockInitializer();
    (void)sockets;
#endif
    isStarted = true;
}

CallEngineID makeID() {
    return ++lastID;
}

void wake(CallEngineID id) {
    if (auto handler = wakeHandler.load()) {
        handler(id);
    }
}

}

using namespace call_engine;

namespace {

std::shared_ptr<Session> find(CallEngineID id) {
    return registry<Session>().find(id);
}

std::shared_ptr<Call> findCall(CallEngineID id) {
    return findSession<Call>(id);
}

std::shared_ptr<tgcalls::VideoCaptureInterface> findCapture(CallEngineID id) {
    auto capturer = registry<Capturer>().find(id);
    return capturer ? capturer->interface : nullptr;
}

}

extern "C" {

void call_engine_set_wake(void (*wake)(CallEngineID)) {
    wakeHandler = wake;
}

void call_engine_set_log(void (*log)(const char *)) {
    logHandler = log;
    tgcalls::SetLoggingFunction([](const std::string &line) {
        if (auto handler = logHandler.load()) {
            handler(line.c_str());
        }
    });
}

void call_engine_prepare_to_quit(void) {
    if (isStarted.exchange(false)) {
        static const auto *threads = new std::shared_ptr<tgcalls::Threads>(tgcalls::StaticThreads::getThreads());
        park((*threads)->getMediaThread());
        park((*threads)->getNetworkThread());
    }
}

size_t call_engine_version_count(void) {
    return versions().size();
}

const char *call_engine_version(size_t index) {
    return index < versions().size() ? versions()[index].c_str() : "";
}

CallEngineID call_engine_call(CallEngineOptions options) {
    const CallEngineID id = makeID();
    registry<Session>().add(id, std::make_shared<Call>(id, options));
    return id;
}

void call_engine_set_text(CallEngineID call, CallEngineText text, const char *value) {
    if (auto found = find(call)) {
        found->setText(text, value);
    }
}

bool call_engine_set_key(CallEngineID call, const uint8_t *bytes, size_t count) {
    auto found = findCall(call);
    return found && found->setKey(bytes, count);
}

void call_engine_set_opus_weights(CallEngineID call, const uint8_t *bytes, size_t count) {
    if (auto found = find(call)) {
        found->setOpusWeights(bytes, count);
    }
}

void call_engine_add_server(CallEngineID call, CallEngineServer server, const char *host, const char *login, const char *password) {
    if (auto found = findCall(call)) {
        found->add({.id = server.reflector, .host = host, .port = server.port, .login = login, .password = password, .isTurn = server.isTurn});
    }
}

void call_engine_set_proxy(CallEngineID call, const char *host, uint16_t port, const char *login, const char *password) {
    if (auto found = findCall(call)) {
        found->set(tgcalls::Proxy{.host = host, .port = port, .login = login, .password = password});
    }
}

bool call_engine_start(CallEngineID call, CallEngineID capturer) {
    auto found = find(call);
    return found && found->start(findCapture(capturer));
}

void call_engine_stop(CallEngineID call) {
    if (auto found = find(call)) {
        found->stop();
    }
}

void call_engine_close(CallEngineID object) {
    registry<Session>().remove(object);
    registry<Capturer>().remove(object);
    registry<Conference>().remove(object);
    if (auto video = registry<Video>().remove(object)) {
        video->close();
    }
}

bool call_engine_next_event(CallEngineID source, CallEngineEvent *event) {
    if (auto capturer = registry<Capturer>().find(source)) {
        return capturer->events->next(*event);
    }
    auto found = find(source);
    return found && found->events->next(*event);
}

size_t call_engine_event_voices(CallEngineID call, CallEngineVoice *voices, size_t capacity) {
    auto found = find(call);
    return found ? found->events->copyVoices(voices, capacity) : 0;
}

size_t call_engine_event_bytes(CallEngineID call, uint8_t *bytes, size_t capacity) {
    auto found = find(call);
    return found ? found->events->copyBytes(bytes, capacity) : 0;
}

void call_engine_receive_signaling(CallEngineID call, const uint8_t *bytes, size_t count) {
    if (auto found = findCall(call)) {
        found->use([&](tgcalls::Instance &instance) { instance.receiveSignalingData({bytes, bytes + count}); });
    }
}

void call_engine_set_muted(CallEngineID call, bool isMuted) {
    if (auto found = find(call)) {
        found->setMuted(isMuted);
    }
}

void call_engine_set_capturer(CallEngineID call, CallEngineID capturer) {
    if (auto found = find(call)) {
        found->setCapture(findCapture(capturer));
    }
}

void call_engine_tap_audio(CallEngineID call, bool isEnabled) {
    if (auto found = find(call)) {
        found->tap->setEnabled(isEnabled);
    }
}

CallEngineSamples call_engine_next_tapped(CallEngineID call, uint8_t *bytes, size_t capacity) {
    auto found = find(call);
    return found ? found->tap->next(bytes, capacity) : CallEngineSamples{};
}

void call_engine_push_captured(CallEngineID call, const int16_t *samples, size_t count) {
    if (auto found = find(call)) {
        found->captured->push(samples, count);
    }
}

size_t call_engine_pull_played(CallEngineID call, int16_t *samples, size_t capacity) {
    auto found = find(call);
    return found ? found->played->pull(samples, capacity) : 0;
}

CallEngineID call_engine_video(CallEngineID source, const char *endpoint) {
    const CallEngineID id = makeID();
    auto video = std::make_shared<Video>(id);
    registry<Video>().add(id, video);
    if (auto capture = findCapture(source)) {
        capture->setOutput(video);
        return id;
    }
    auto session = find(source);
    if (session && session->show(endpoint, VideoSink(video))) {
        return id;
    }
    registry<Video>().remove(id);
    return 0;
}

}
