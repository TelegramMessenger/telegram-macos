#include "CallsRemoteAudio.hpp"
#include "Reconnect.hpp"
#include "api/environment/environment.h"
#include "api/make_ref_counted.h"
#include "rtc_base/logging.h"
#include <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#include <algorithm>
#include <atomic>
#include <map>
#include <set>
#include <mutex>

namespace calls::audio {

bool enabled() {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:@"CallsRemoteOpusAudio"];
    if ([value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSString class]]) return [value boolValue];
    return true;
}

using Digest = std::array<unsigned char, CC_SHA256_DIGEST_LENGTH>;
static std::mutex failedMutex;
static std::set<Digest> failedPayloads;

static Digest digest(const uint8_t *bytes, size_t size) {
    Digest value;
    CC_SHA256(bytes, CC_LONG(size), value.data());
    return value;
}

static bool failed(const Digest &value) {
    std::lock_guard<std::mutex> lock(failedMutex);
    return failedPayloads.count(value);
}

void quarantine(const Digest &value) {
    std::lock_guard<std::mutex> lock(failedMutex);
    failedPayloads.insert(value);
}

static constexpr int weightsFailureLimit = 2;
static std::mutex failedWeightsMutex;
static std::map<Digest, int> weightsFailures;
static std::weak_ptr<const std::vector<uint8_t>> lastWeights;
static Digest lastWeightsKey;

static bool weightsFailed(const Digest &value) {
    std::lock_guard<std::mutex> lock(failedWeightsMutex);
    auto found = weightsFailures.find(value);
    return found != weightsFailures.end() && found->second >= weightsFailureLimit;
}

static int noteWeightsFailure(const Digest &value) {
    std::lock_guard<std::mutex> lock(failedWeightsMutex);
    return ++weightsFailures[value];
}

static void clearWeightsFailures(const Digest &value) {
    std::lock_guard<std::mutex> lock(failedWeightsMutex);
    auto found = weightsFailures.find(value);
    if (found != weightsFailures.end() && found->second < weightsFailureLimit) weightsFailures.erase(found);
}

static Digest weightsDigest(const std::shared_ptr<const std::vector<uint8_t>> &weights) {
    {
        std::lock_guard<std::mutex> lock(failedWeightsMutex);
        if (lastWeights.lock() == weights) return lastWeightsKey;
    }
    auto key = digest(weights->data(), weights->size());
    std::lock_guard<std::mutex> lock(failedWeightsMutex);
    lastWeights = weights;
    lastWeightsKey = key;
    return key;
}

#if CALLS_REMOTE_AUDIO_LAB
static std::atomic<uint64_t> labDredRebuiltPieces{0};
static std::atomic<uint64_t> labDredDecodedPieces{0};
static std::atomic<uint64_t> labDredStaleFrames{0};
uint64_t labDredRebuilt() { return labDredRebuiltPieces.load(); }
uint64_t labDredDecoded() { return labDredDecodedPieces.load(); }
uint64_t labDredStale() { return labDredStaleFrames.load(); }
#endif

ReconnectGate &reconnectGate() {
    static auto gate = new ReconnectGate();
    return *gate;
}

static uint64_t uptime() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

class Proxy final : public webrtc::AudioDecoder {
public:
    Proxy(int channels, TransportFactory factory, DecoderOptions options) : channels_(channels), factory_(std::move(factory)), options_(std::move(options)) {
        if (!options_.dred || !options_.dnnWeights || options_.dnnWeights->empty() || options_.dnnWeights->size() > maximumDnnWeightsBytes) {
            options_.dred = false;
            options_.dnnWeights = nullptr;
        } else {
            weightsKey_ = weightsDigest(options_.dnnWeights);
            if (weightsFailed(weightsKey_)) {
                options_.dred = false;
                options_.dnnWeights = nullptr;
                RTC_LOG(LS_WARNING) << "CallsMediaHelper: Opus DRED receive off for this decoder: the helper failed to start with these weights earlier";
            }
        }
        dred_ = options_.dred;
        if (dred_) RTC_LOG(LS_INFO) << "CallsMediaHelper: Opus DRED receive in the helper (decoder " << (reinterpret_cast<uintptr_t>(this) & 0xffff) << "), weights " << options_.dnnWeights->size() << " bytes";
        reconnectGate().attach();
        launch(uptime());
    }
    ~Proxy() override {
        transport_.reset();
        reconnectGate().detach(this);
    }
    std::vector<ParseResult> ParsePayload(webrtc::Buffer &&payload, uint32_t timestamp) override {
        auto metadata = inspect(payload.data(), payload.size());
        operationPending_ = metadata.pending;
        std::vector<ParseResult> frames;
        if (!metadata.connected || metadata.duration <= 0 || metadata.duration > int(maximumFrames)) return frames;
        if (metadata.fec && metadata.redundantDuration > 0 && metadata.redundantDuration <= int(maximumFrames)) {
            frames.emplace_back(timestamp - metadata.redundantDuration, 1, std::make_unique<Frame>(this, webrtc::Buffer(payload.data(), payload.size()), metadata.redundantDuration, true));
        }
        frames.emplace_back(timestamp, 0, std::make_unique<Frame>(this, std::move(payload), metadata.duration, false));
        if (dred_) countPacket();
        return frames;
    }
    std::vector<ParseResult> ParsePayloadWithGap(webrtc::Buffer &&payload, uint32_t timestamp, uint32_t missing) override {
        if (!dred_ || missing < dredPieceSamples || payload.size() == 0) return ParsePayload(std::move(payload), timestamp);
        auto source = digest(payload.data(), payload.size());
        auto pieces = perform(Operation::dredParse, payload.data(), payload.size(), std::min<size_t>(missing, maximumDredSamples));
        if (pieces.pending) {
            operationPending_ = true;
            return {};
        }
        auto frames = ParsePayload(std::move(payload), timestamp);
        if (frames.empty()) return frames;
        ++statsGaps_;
        statsMissing_ += missing;
        size_t rebuilt = 0;
        if (dred_ && pieces.connected && pieces.count > 0 && pieces.count % 3 == 0 && size_t(pieces.count / 3) <= maximumDredPieces) {
            for (int i = 0; i < pieces.count; i += 3) {
                auto piece = uint32_t(uint16_t(pieces.pcm[i]));
                auto id = uint32_t(uint16_t(pieces.pcm[i + 1])) | (uint32_t(uint16_t(pieces.pcm[i + 2])) << 16);
                if (piece == 0 || piece > maximumDredPieces || piece * dredPieceSamples > missing || id == 0) continue;
                frames.emplace_back(timestamp - piece * uint32_t(dredPieceSamples), kDredPriority, std::make_unique<DredFrame>(this, id, generation_, source));
                ++rebuilt;
            }
        }
        if (!rebuilt) ++statsGapsWithoutDred_;
        statsRebuilt_ += rebuilt * dredPieceSamples;
#if CALLS_REMOTE_AUDIO_LAB
        labDredRebuiltPieces.fetch_add(rebuilt);
#endif
        return frames;
    }
    int ErrorCode() override {
        if (operationPending_) return kPayloadPending;
        if (transport_) return transport_->ready() ? 0 : kTemporarilyUnavailable;
        return reconnectGate().peek(this, uptime()) == ReconnectGate::Admission::wait ? kTemporarilyUnavailable : 0;
    }
    void Reset() override {
        cacheBytes_.clear();
        pendingEmptyDuration_.reset();
        operationPending_ = false;
        perform(Operation::reset, nullptr, 0, 0);
    }
    int PacketDuration(const uint8_t *bytes, size_t size) const override {
        if (!size && pendingEmptyDuration_) return legacyDuration_ = *pendingEmptyDuration_;
        auto result = inspect(bytes, size);
        legacyDuration_ = !result.connected && !size ? 480 : result.duration;
        return legacyDuration_;
    }
    int PacketDurationRedundant(const uint8_t *bytes, size_t size) const override {
        legacyDuration_ = inspect(bytes, size).redundantDuration;
        return legacyDuration_;
    }
    bool PacketHasFec(const uint8_t *bytes, size_t size) const override { return inspect(bytes, size).fec; }
    int SampleRateHz() const override { return 48000; }
    size_t Channels() const override { return channels_; }
    void GeneratePlc(size_t requested, webrtc::BufferT<int16_t> *pcm) override {
        if (!options_.generatePlc) return;
        auto result = perform(Operation::plc, nullptr, 0, requested);
        if (result.connected && result.count > 0 && size_t(result.count) >= requested * channels_ && result.count <= int(maximumFrames) * channels_ && result.count % channels_ == 0) pcm->AppendData(result.pcm.data(), size_t(result.count));
    }
protected:
    int DecodeInternal(const uint8_t *bytes, size_t size, int rate, int16_t *pcm, SpeechType *speech) override {
        return decode(bytes, size, rate, pcm, speech, false);
    }
    int DecodeRedundantInternal(const uint8_t *bytes, size_t size, int rate, int16_t *pcm, SpeechType *speech) override {
        return decode(bytes, size, rate, pcm, speech, true);
    }
private:
    class Frame final : public EncodedAudioFrame {
    public:
        Frame(Proxy *owner, webrtc::Buffer bytes, int duration, bool fec) : owner_(owner), bytes_(std::move(bytes)), duration_(duration), fec_(fec) {}
        size_t Duration() const override { return duration_; }
        bool IsDtxPacket() const override { return bytes_.size() <= 2; }
        std::optional<DecodeResult> Decode(std::span<int16_t> pcm) const override {
            if (pcm.size() < duration_ * owner_->Channels()) return std::nullopt;
            auto result = owner_->perform(fec_ ? Operation::fec : Operation::decode, bytes_.data(), bytes_.size(), 0);
            owner_->operationPending_ = result.pending;
            if (result.pending) return std::nullopt;
            if (!result.connected) {
                auto count = duration_ * owner_->Channels();
                owner_->conceal(pcm.data(), count);
                return DecodeResult{count, kComfortNoise};
            }
            if (result.count < 0 || size_t(result.count) > duration_ * owner_->Channels() || result.count % owner_->Channels() != 0) return std::nullopt;
            std::copy_n(result.pcm.data(), result.count, pcm.data());
            return DecodeResult{size_t(result.count), result.speech};
        }
    private:
        Proxy *owner_;
        webrtc::Buffer bytes_;
        size_t duration_;
        bool fec_;
    };
    class DredFrame final : public EncodedAudioFrame {
    public:
        DredFrame(Proxy *owner, uint32_t id, uint64_t generation, const Digest &source) : owner_(owner), id_(id), generation_(generation), source_(source) {}
        size_t Duration() const override { return dredPieceSamples; }
        bool IsDtxPacket() const override { return false; }
        std::optional<DecodeResult> Decode(std::span<int16_t> pcm) const override {
            auto count = dredPieceSamples * owner_->Channels();
            if (pcm.size() < count) return std::nullopt;
            if (generation_ != owner_->generation_ || !owner_->transport_) {
#if CALLS_REMOTE_AUDIO_LAB
                labDredStaleFrames.fetch_add(1);
#endif
                owner_->conceal(pcm.data(), count);
                return DecodeResult{count, kComfortNoise};
            }
            auto result = owner_->perform(Operation::dredDecode, nullptr, 0, id_, &source_);
            owner_->operationPending_ = result.pending;
            if (result.pending) return std::nullopt;
            if (!result.connected || result.count != int(count)) {
                owner_->conceal(pcm.data(), count);
                return DecodeResult{count, kComfortNoise};
            }
            owner_->statsDecoded_ += dredPieceSamples;
#if CALLS_REMOTE_AUDIO_LAB
            labDredDecodedPieces.fetch_add(1);
#endif
            std::copy_n(result.pcm.data(), count, pcm.data());
            return DecodeResult{count, kSpeech};
        }
    private:
        Proxy *owner_;
        uint32_t id_;
        uint64_t generation_;
        Digest source_;
    };
    void countPacket() {
        ++statsPackets_;
        if (statsPackets_ != 50 && (statsPackets_ < 50 || (statsPackets_ - 50) % 500 != 0)) return;
        RTC_LOG(LS_INFO) << "CallsMediaHelper: Opus DRED receive (decoder " << (reinterpret_cast<uintptr_t>(this) & 0xffff) << "): packet " << statsPackets_ << "; since the last line " << statsGaps_ << " gaps (" << statsGapsWithoutDred_ << " without DRED), " << statsMissing_ / 48 << " ms missing, " << statsRebuilt_ / 48 << " ms rebuilt, " << statsDecoded_ / 48 << " ms decoded";
        statsGaps_ = 0;
        statsGapsWithoutDred_ = 0;
        statsMissing_ = 0;
        statsRebuilt_ = 0;
        statsDecoded_ = 0;
    }
    Result inspect(const uint8_t *bytes, size_t size) const {
        if ((size && !bytes) || size > maximumPacketBytes || [NSThread isMainThread]) return {};
        if (size && !failed(digest(bytes, size)) && cacheBytes_.size() == size && std::equal(cacheBytes_.begin(), cacheBytes_.end(), bytes)) return cache_;
        auto result = perform(Operation::inspect, bytes, size, 0);
        if (size && result.connected) {
            cacheBytes_.assign(bytes, bytes + size);
            cache_ = result;
        }
        return result;
    }
    void conceal(int16_t *pcm, size_t count) {
        for (size_t i = 0; i < count; ++i) {
            noise_ = noise_ * 1664525u + 1013904223u;
            pcm[i] = int16_t((noise_ >> 30) - 1);
        }
    }
    int decode(const uint8_t *bytes, size_t size, int rate, int16_t *pcm, SpeechType *speech, bool fec) {
        if (rate != 48000 || !pcm || !speech) return -1;
        int duration = legacyDuration_;
        if (duration <= 0 || duration > int(maximumFrames)) return -1;
        auto result = perform(fec ? Operation::fec : Operation::decode, bytes, size, 0);
        operationPending_ = result.pending;
        if (result.pending) {
            if (!size) pendingEmptyDuration_ = duration;
            return -1;
        }
        pendingEmptyDuration_.reset();
        if (!result.connected) {
            conceal(pcm, duration * channels_);
            *speech = kComfortNoise;
            return duration * channels_;
        }
        if (result.count < 0 || result.count > duration * channels_ || result.count % channels_ != 0) return -1;
        std::copy_n(result.pcm.data(), result.count, pcm);
        *speech = result.speech;
        return result.count;
    }
    Result perform(Operation operation, const uint8_t *bytes, size_t size, size_t requested, const Digest *source = nullptr) const {
        if ([NSThread isMainThread] || size > maximumPacketBytes || (size && !bytes) || !validRequest(uint64_t(operation), requested)) return {};
        Digest key{};
        if (size) {
            key = digest(bytes, size);
            if (failed(key)) return {};
        }
        auto now = uptime();
        if (!transport_) {
            auto admission = launch(now);
            if (admission == ReconnectGate::Admission::wait) {
                Result result;
                result.pending = true;
                return result;
            }
            if (admission == ReconnectGate::Admission::closed) return {};
        }
        auto result = transport_ ? transport_->perform(operation, bytes, size, requested) : Result{};
        if (!result.connected && !result.pending) {
            if (result.attributed) {
                if (result.failedPayload) quarantine(*result.failedPayload);
                else if (size) quarantine(key);
                else if (source) quarantine(*source);
                else if (lastDecodedKey_) quarantine(*lastDecodedKey_);
            }
            bool bootstrapped = !transport_ || transport_->bootstrapped();
            lastDecodedKey_.reset();
            cacheBytes_.clear();
            transport_.reset();
            bool wasStable = stable_;
            if (dred_ && !result.stalled && !bootstrapped) {
                auto failures = noteWeightsFailure(weightsKey_);
                if (failures >= weightsFailureLimit) {
                    dred_ = false;
                    options_.dred = false;
                    options_.dnnWeights = nullptr;
                    RTC_LOG(LS_WARNING) << "CallsMediaHelper: audio helper exited " << failures << " times while it loaded the Opus DRED weights; restarting it without DRED";
                } else {
                    RTC_LOG(LS_WARNING) << "CallsMediaHelper: audio helper exited while it loaded the Opus DRED weights; trying them once more";
                }
            }
            auto cause = result.stalled ? ReconnectGate::Cause::stall : ReconnectGate::Cause::exit;
            auto failure = reconnectGate().failed(this, epoch_, wasStable, now, cause);
            if (failure == ReconnectGate::Failure::opened) {
                RTC_LOG(LS_WARNING) << "CallsMediaHelper: audio helper failed " << ReconnectGate::breakerLaunches << " times in a row without a stable connection; remote Opus audio stays silent until the call ends";
            } else if (failure == ReconnectGate::Failure::backoff) {
                auto state = reconnectGate().snapshot();
                RTC_LOG(LS_WARNING) << "CallsMediaHelper: audio helper " << (result.stalled ? "stalled for 2 s" : "connection failed") << " (" << (wasStable ? "after a stable connection" : "before a stable connection") << ", attributed " << result.attributed << "); reconnecting in " << ReconnectGate::delay(state.failures) / 1000000 << " ms, failure " << state.failures << ", unstable failures " << state.exits << " of " << ReconnectGate::breakerLaunches;
            }
        } else if (result.connected) {
            if (!connectedAt_) {
                connectedAt_ = now;
                reconnectGate().connected(this, epoch_);
                if (dred_) clearWeightsFailures(weightsKey_);
            } else if (!stable_ && now - connectedAt_ >= ReconnectGate::stableNs) {
                stable_ = true;
                reconnectGate().stable(epoch_);
            }
            if (size && (operation == Operation::decode || operation == Operation::fec)) lastDecodedKey_ = key;
            if (operation == Operation::reset) lastDecodedKey_.reset();
        }
        return result;
    }
    ReconnectGate::Admission launch(uint64_t now) const {
        uint64_t epoch = 0;
        auto admission = reconnectGate().admit(this, now, epoch);
        if (admission != ReconnectGate::Admission::launch) return admission;
        epoch_ = epoch;
        connectedAt_ = 0;
        stable_ = false;
        ++generation_;
        transport_ = factory_ ? factory_() : makeXpcTransport(channels_, options_);
        return admission;
    }
    bool operationPending_ = false;
    uint32_t noise_ = 1;
    int channels_;
    mutable bool dred_ = false;
    TransportFactory factory_;
    mutable DecoderOptions options_;
    Digest weightsKey_{};
    mutable uint64_t generation_ = 0;
    uint64_t statsPackets_ = 0;
    uint64_t statsGaps_ = 0;
    uint64_t statsGapsWithoutDred_ = 0;
    uint64_t statsMissing_ = 0;
    uint64_t statsRebuilt_ = 0;
    uint64_t statsDecoded_ = 0;
    mutable std::unique_ptr<Transport> transport_;
    mutable uint64_t epoch_ = 0;
    mutable uint64_t connectedAt_ = 0;
    mutable bool stable_ = false;
    mutable std::vector<uint8_t> cacheBytes_;
    mutable Result cache_;
    mutable int legacyDuration_ = -1;
    std::optional<int> pendingEmptyDuration_;
    mutable std::optional<Digest> lastDecodedKey_;
};

std::unique_ptr<webrtc::AudioDecoder> makeProxy(int channels, TransportFactory factory, DecoderOptions options) {
    if (channels != 1 && channels != 2) return nullptr;
    return std::make_unique<Proxy>(channels, std::move(factory), options);
}

class Factory : public webrtc::AudioDecoderFactory {
public:
    Factory(webrtc::scoped_refptr<webrtc::AudioDecoderFactory> factory, std::shared_ptr<const std::vector<uint8_t>> dnnWeights) : factory_(std::move(factory)), dnnWeights_(std::move(dnnWeights)) {}
    std::vector<webrtc::AudioCodecSpec> GetSupportedDecoders() override { return factory_->GetSupportedDecoders(); }
    bool IsSupportedDecoder(const webrtc::SdpAudioFormat &format) override { return factory_->IsSupportedDecoder(format); }
    std::unique_ptr<webrtc::AudioDecoder> Create(const webrtc::Environment &env, const webrtc::SdpAudioFormat &format, std::optional<webrtc::AudioCodecPairId> id) override {
        if (strcasecmp(format.name.c_str(), "opus") != 0) return factory_->Create(env, format, id);
        if (!factory_->IsSupportedDecoder(format)) return nullptr;
        auto stereo = format.parameters.find("stereo");
        DecoderOptions options;
        options.generatePlc = env.field_trials().IsEnabled("WebRTC-Audio-OpusGeneratePlc");
        options.dred = dnnWeights_ && env.field_trials().IsEnabled("WebRTC-Audio-OpusDred");
        options.dnnWeights = options.dred ? dnnWeights_ : nullptr;
        return makeProxy(stereo != format.parameters.end() && stereo->second == "1" ? 2 : 1, {}, options);
    }
private:
    webrtc::scoped_refptr<webrtc::AudioDecoderFactory> factory_;
    std::shared_ptr<const std::vector<uint8_t>> dnnWeights_;
};

webrtc::scoped_refptr<webrtc::AudioDecoderFactory> wrapFactory(webrtc::scoped_refptr<webrtc::AudioDecoderFactory> factory, bool enable, std::shared_ptr<const std::vector<uint8_t>> dnnWeights) {
    if (!enable) return factory;
    return webrtc::make_ref_counted<Factory>(std::move(factory), std::move(dnnWeights));
}

}
