#pragma once

#include "call_session.h"

#include "macos/Sources/BroadcastAudio/BroadcastAudioCore.h"

#include <map>
#include <optional>

namespace webrtc {
class Thread;
}

namespace call_engine {

struct BroadcastVoice {
    uint32_t source = 0;
    size_t start = 0;
    std::vector<int16_t> samples;
};

struct BroadcastSound {
    int32_t milliseconds = 0;
    std::map<std::string, int32_t> videoChannels;
    std::vector<BroadcastVoice> voices;
};

std::optional<BroadcastSound> readBroadcastSound(const uint8_t *bytes, size_t count, bool isDecoded);

class BroadcastPlayhead {
public:
    struct Play {
        int64_t timestamp = 0;
        double time = 0;
        int32_t offset = 0;

        double position(double now) const { return now - time + static_cast<double>(offset) / 1000; }
    };

    void add(Play play) { _plays.push_back(play); }
    std::optional<Play> active(double now);

private:
    std::vector<Play> _plays;
};

class BroadcastScreen;

class Broadcast {
public:
    using Show = std::function<void(const std::string &, const webrtc::VideoFrame &)>;

    explicit Broadcast(Show show);
    ~Broadcast();

    static double now();

    void setPlaying(bool isPlaying);
    void setVolume(uint32_t source, double volume);
    void addSound(int64_t timestamp, std::vector<uint8_t> bytes);
    void addVideo(const std::string &endpoint, int64_t timestamp, std::vector<uint8_t> bytes);
    void play(BroadcastPlayhead::Play play);
    std::vector<CallEngineVoice> takeVoices();
    AudioModule replacePlayout(AudioModule module) const;

private:
    const Show _show;
    const std::shared_ptr<broadcast_audio::Core> _core;
    std::mutex _mutex;
    std::unique_ptr<webrtc::Thread> _decoder;
    uint64_t _run = 0;
    BroadcastPlayhead _playhead;
    std::map<std::string, std::unique_ptr<BroadcastScreen>> _screens;
};

#ifdef __APPLE__
webrtc::scoped_refptr<webrtc::VideoFrameBuffer> wrapPixels(CVPixelBufferRef pixels);
#endif

}
