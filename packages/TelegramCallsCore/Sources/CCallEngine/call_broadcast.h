#pragma once

#include "call_session.h"

#include "macos/Sources/BroadcastAudio/BroadcastAudioCore.h"

#include <map>
#include <optional>

namespace call_engine {

struct BroadcastVoice {
    uint32_t source = 0;
    size_t start = 0;
    std::vector<int16_t> samples;
};

struct BroadcastFrame {
    int64_t microseconds = 0;
    bool isKey = false;
    std::vector<uint8_t> bytes;
};

struct BroadcastFilm {
    CallEngineCodec codec = CallEngineCodecH264;
    int32_t width = 0;
    int32_t height = 0;
    int32_t rotation = 0;
    std::vector<BroadcastFrame> frames;
};

class BroadcastPlayhead {
public:
    struct Play {
        int64_t timestamp = 0;
        double time = 0;
        int32_t offset = 0;

        double position(double now) const { return now - time + static_cast<double>(offset) / 1000; }
    };

    void add(Play play) { _plays.push_back(play); }
    std::optional<Play> at(double time) const;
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
    void addVoice(BroadcastVoice voice);
    void addSound(int64_t timestamp);
    void addFrame(BroadcastFrame frame);
    void addFilm(const std::string &endpoint, int64_t timestamp, BroadcastFilm film);
    void play(BroadcastPlayhead::Play play);
    std::vector<CallEngineVoice> takeVoices();
    AudioModule replacePlayout(AudioModule module) const;

private:
    const Show _show;
    const std::shared_ptr<broadcast_audio::Core> _core;
    std::mutex _mutex;
    std::vector<BroadcastVoice> _voices;
    std::vector<BroadcastFrame> _frames;
    size_t _frameBytes = 0;
    BroadcastPlayhead _playhead;
    std::map<std::string, std::unique_ptr<BroadcastScreen>> _screens;
};

}
