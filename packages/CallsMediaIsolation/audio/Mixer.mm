#include "CallsRemoteAudio.hpp"
#include "CallsAudioPlayout.hpp"
#include "modules/audio_mixer/audio_mixer_impl.h"
#include "modules/audio_mixer/default_output_rate_calculator.h"
#include "api/make_ref_counted.h"
#include <mutex>
#include <pthread.h>

namespace calls::audio {

class Mixer : public webrtc::AudioMixer {
    struct SourceState final : Source {
        explicit SourceState(Source *source) : source(source) {}
        AudioFrameInfo GetAudioFrameWithInfo(int, webrtc::AudioFrame *output) override {
            output->CopyFrom(frame);
            return info;
        }
        int Ssrc() const override { return source->Ssrc(); }
        int PreferredSampleRate() const override { return preferred; }
        Source *source;
        webrtc::AudioFrame frame;
        AudioFrameInfo info = AudioFrameInfo::kMuted;
        int preferred = 48000;
        PlayoutWorker *worker = nullptr;
    };
public:
    Mixer() : mixer_(webrtc::AudioMixerImpl::Create()) {}
    bool AddSource(Source *source) override {
        if (!source) return false;
        auto state = std::make_unique<SourceState>(source);
        auto raw = state.get();
        auto worker = std::make_unique<PlayoutWorker>([this, raw] { raw->info = raw->source->GetAudioFrameWithInfo(rate_, &raw->frame); });
        raw->worker = worker.get();
        std::lock_guard<std::mutex> lock(mutex_);
        if (std::any_of(sources_.begin(), sources_.end(), [source](const auto &item) { return item->source == source; })) return false;
        if (!mixer_->AddSource(raw)) return false;
        batch_.add(std::move(worker));
        sources_.push_back(std::move(state));
        return true;
    }
    void RemoveSource(Source *source) override {
        std::unique_ptr<SourceState> state;
        std::unique_ptr<PlayoutWorker> worker;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            auto item = std::find_if(sources_.begin(), sources_.end(), [source](const auto &item) { return item->source == source; });
            if (item == sources_.end()) return;
            mixer_->RemoveSource(item->get());
            worker = batch_.remove((*item)->worker);
            state = std::move(*item);
            sources_.erase(item);
        }
    }
    void Mix(size_t channels, webrtc::AudioFrame *output) override {
        if (pthread_main_np()) { output->Reset(); return; }
        std::lock_guard<std::mutex> lock(mutex_);
        PlayoutScope scope;
        rates_.clear();
        for (auto &item : sources_) {
            item->preferred = item->source->PreferredSampleRate();
            rates_.push_back(item->preferred);
        }
        rate_ = calculator_.CalculateOutputRateFromRange(rates_);
        batch_.run();
        mixer_->Mix(channels, output);
    }
private:
    std::mutex mutex_;
    webrtc::scoped_refptr<webrtc::AudioMixer> mixer_;
    std::vector<std::unique_ptr<SourceState>> sources_;
    std::vector<int> rates_;
    int rate_ = 48000;
    webrtc::DefaultOutputRateCalculator calculator_;
    PlayoutBatch batch_;
};

webrtc::scoped_refptr<webrtc::AudioMixer> makeMixer() { return webrtc::make_ref_counted<Mixer>(); }

}
