#include "call_microphone.h"
#include "call_session.h"

#include "api/audio/create_audio_device_module.h"
#include "api/environment/environment_factory.h"
#include "platform/PlatformInterface.h"

#include <cstring>
#ifdef _WIN32
#include <filesystem>
#endif

namespace call_engine {

namespace {

AudioModule systemAudio(webrtc::TaskQueueFactory *factory) {
    const auto environment = webrtc::CreateEnvironment(factory);
#if defined(WEBRTC_LINUX) || defined(WEBRTC_WIN)
#ifdef WEBRTC_WIN
    const auto layers = {webrtc::AudioDeviceModule::kWindowsCoreAudio};
#else
    const auto layers = {webrtc::AudioDeviceModule::kLinuxPulseAudio, webrtc::AudioDeviceModule::kLinuxAlsaAudio};
#endif
    for (const auto layer : layers) {
        AudioModule module = webrtc::CreateAudioDeviceModule(environment, layer);
        if (module && module->Init() == 0) {
            return module;
        }
    }
    return webrtc::CreateAudioDeviceModule(environment, webrtc::AudioDeviceModule::kDummyAudio);
#else
    return webrtc::CreateAudioDeviceModule(environment, webrtc::AudioDeviceModule::kPlatformDefaultAudio);
#endif
}

class ExternalAudio : public tgcalls::DefaultWrappedAudioDeviceModule {
public:
    explicit ExternalAudio(AudioModule module) : DefaultWrappedAudioDeviceModule(std::move(module)) {}

    int32_t RegisterAudioCallback(webrtc::AudioTransport *callback) override {
        _hasCallback = callback != nullptr;
        const auto result = DefaultWrappedAudioDeviceModule::RegisterAudioCallback(callback);
        return _hasCallback && std::exchange(_isWaiting, false) ? StartPlayout() : result;
    }

    int32_t StartPlayout() override {
        _isWaiting = !_hasCallback;
        return _isWaiting ? 0 : DefaultWrappedAudioDeviceModule::StartPlayout();
    }

    int32_t StopPlayout() override {
        _isWaiting = false;
        return DefaultWrappedAudioDeviceModule::StopPlayout();
    }

private:
    bool _hasCallback = false;
    bool _isWaiting = false;
};

thread_local std::string made;

template <typename T>
size_t copy(const std::vector<T> &source, T *target, size_t capacity) {
    if (source.empty() || source.size() > capacity) {
        return 0;
    }
    memcpy(target, source.data(), source.size() * sizeof(T));
    return source.size();
}

}

tgcalls::FilePath filePath(const std::string &path) {
#ifdef _WIN32
    return {std::filesystem::path(std::u8string(path.begin(), path.end())).wstring()};
#else
    return {path};
#endif
}

size_t keepMade(std::optional<std::string> value) {
    made = value ? std::move(*value) : std::string();
    return made.size();
}

CallEngineEvent makeEvent(CallEngineEventKind kind) {
    CallEngineEvent event = {};
    event.kind = kind;
    return event;
}

void Events::push(CallEngineEvent event, std::vector<uint8_t> bytes, std::vector<CallEngineVoice> voices) {
    event.byteCount = bytes.size();
    event.voiceCount = voices.size();
    bool isFirst;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        isFirst = _pending.empty();
        _pending.push_back({event, std::move(bytes), std::move(voices)});
    }
    if (isFirst) {
        wake(_id);
    }
}

bool Events::next(CallEngineEvent &event) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (_pending.empty()) {
        _current = {};
        return false;
    }
    _current = std::move(_pending.front());
    _pending.pop_front();
    event = _current.event;
    return true;
}

size_t Events::copyBytes(uint8_t *bytes, size_t capacity) {
    std::lock_guard<std::mutex> lock(_mutex);
    return copy(_current.bytes, bytes, capacity);
}

size_t Events::copyVoices(CallEngineVoice *voices, size_t capacity) {
    std::lock_guard<std::mutex> lock(_mutex);
    return copy(_current.voices, voices, capacity);
}

MakeAudio Session::makeAudio(CallEngineAudio audio, bool isProcessed) const {
    if (audio == CallEngineAudioSystem) {
        return [](webrtc::TaskQueueFactory *factory) {
            auto module = systemAudio(factory);
            return module ? AudioModule(webrtc::make_ref_counted<SharedMicrophone>(std::move(module))) : nullptr;
        };
    }
    tgcalls::FakeAudioDeviceModule::Options options;
    options.num_channels = 1;
    options.reports_builtin_processing = isProcessed;
    return [make = tgcalls::FakeAudioDeviceModule::Creator(std::make_shared<PulledRenderer>(played), std::make_shared<PushedRecorder>(captured), options)](webrtc::TaskQueueFactory *factory) {
        return webrtc::make_ref_counted<ExternalAudio>(make(factory));
    };
}

}

extern "C" size_t call_engine_copy_made(uint8_t *bytes, size_t capacity) {
    const auto value = std::exchange(call_engine::made, {});
    if (value.empty() || value.size() > capacity) {
        return 0;
    }
    memcpy(bytes, value.data(), value.size());
    return value.size();
}
