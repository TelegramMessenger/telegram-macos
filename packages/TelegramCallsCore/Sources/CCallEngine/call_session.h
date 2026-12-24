#pragma once

#include "call_audio.h"
#include "call_objects.h"

#include "Instance.h"
#include "api/scoped_refptr.h"
#include "modules/audio_device/include/audio_device.h"

#include <atomic>
#include <functional>
#include <string>

namespace webrtc {
class TaskQueueFactory;
}

namespace call_engine {

using AudioModule = webrtc::scoped_refptr<webrtc::AudioDeviceModule>;
using MakeAudio = std::function<AudioModule(webrtc::TaskQueueFactory *)>;
using VideoSink = std::weak_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>;

tgcalls::FilePath filePath(const std::string &path);
CallEngineEvent makeEvent(CallEngineEventKind kind);
size_t keepMade(std::optional<std::string> value);
void noteStart();

class Events {
public:
    explicit Events(CallEngineID id) : _id(id) {}

    void push(CallEngineEvent event, std::vector<uint8_t> bytes = {}, std::vector<CallEngineVoice> voices = {});
    bool next(CallEngineEvent &event);
    size_t copyBytes(uint8_t *bytes, size_t capacity);
    size_t copyVoices(CallEngineVoice *voices, size_t capacity);

private:
    struct Entry {
        CallEngineEvent event;
        std::vector<uint8_t> bytes;
        std::vector<CallEngineVoice> voices;
    };

    const CallEngineID _id;
    std::mutex _mutex;
    std::deque<Entry> _pending;
    Entry _current = {};
};

class Session {
public:
    explicit Session(CallEngineID id) : events(std::make_shared<Events>(id)) {}
    virtual ~Session() = default;

    virtual void setText(CallEngineText text, const std::string &value) = 0;
    virtual bool start(std::shared_ptr<tgcalls::VideoCaptureInterface> capture) = 0;
    virtual void stop() = 0;
    virtual void setMuted(bool isMuted) = 0;
    virtual void setCapture(std::shared_ptr<tgcalls::VideoCaptureInterface> capture) = 0;
    virtual bool show(const std::string &endpoint, VideoSink sink) = 0;

    void setOpusWeights(const uint8_t *bytes, size_t count) {
        std::lock_guard<std::mutex> lock(mutex);
        opusWeights = count == 0 ? nullptr : std::make_shared<const std::vector<uint8_t>>(bytes, bytes + count);
    }

    const std::shared_ptr<Events> events;
    const std::shared_ptr<AudioTap> tap = std::make_shared<AudioTap>();
    const std::shared_ptr<SampleRing> captured = std::make_shared<SampleRing>();
    const std::shared_ptr<SampleRing> played = std::make_shared<SampleRing>();

protected:
    MakeAudio makeAudio(CallEngineAudio audio, bool isProcessed) const;

    std::mutex mutex;
    std::shared_ptr<const std::vector<uint8_t>> opusWeights;
};

template <typename T>
std::shared_ptr<T> findSession(CallEngineID id) {
    return std::dynamic_pointer_cast<T>(registry<Session>().find(id));
}

}
