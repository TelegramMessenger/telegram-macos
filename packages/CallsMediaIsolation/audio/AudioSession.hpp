#pragma once

#include "CallsRemoteAudio.hpp"
#include "api/audio_codecs/audio_decoder_factory_template.h"
#include "api/audio_codecs/opus/audio_decoder_opus.h"
#include <algorithm>
#include <deque>
#include <mutex>
#include <span>
#include "modules/audio_coding/codecs/opus/audio_decoder_opus.h"

namespace calls::audio {

inline std::shared_ptr<const std::vector<uint8_t>> sharedDnnWeights(const uint8_t *bytes, size_t size) {
    static std::mutex mutex;
    static std::weak_ptr<const std::vector<uint8_t>> cached;
    if (!bytes || !size || size > maximumDnnWeightsBytes) return nullptr;
    std::lock_guard<std::mutex> lock(mutex);
    if (auto current = cached.lock()) {
        if (current->size() == size && std::equal(current->begin(), current->end(), bytes)) return current;
    }
    auto value = std::make_shared<const std::vector<uint8_t>>(bytes, bytes + size);
    cached = value;
    return value;
}

class OpusTrials final : public webrtc::FieldTrialsView {
public:
    OpusTrials(bool generatePlc, bool dred) : generatePlc_(generatePlc), dred_(dred) {}
    std::string Lookup(absl::string_view key) const override {
        if (key == "WebRTC-Audio-OpusGeneratePlc") return generatePlc_ ? "Enabled" : "Disabled";
        if (key == "WebRTC-Audio-OpusDred") return dred_ ? "Enabled" : "Disabled";
        return "";
    }
private:
    bool generatePlc_;
    bool dred_;
};

class DecoderSession {
public:
    static constexpr size_t maximumDredParses = 16;
    explicit DecoderSession(int channels, bool generatePlc = false, std::shared_ptr<const std::vector<uint8_t>> dnnWeights = nullptr) : trials_(std::make_unique<OpusTrials>(generatePlc, dnnWeights != nullptr)), nextDredId_(uint32_t(uptime())) {
        if (channels != 1 && channels != 2) return;
        decoder_ = std::make_unique<webrtc::AudioDecoderOpusImpl>(*trials_, size_t(channels), 48000, std::move(dnnWeights));
    }
    Result perform(Operation operation, const uint8_t *bytes, size_t size, size_t requested) {
        Result result;
        result.connected = true;
        if (!decoder_ || size > maximumPacketBytes || (size && !bytes) || !validRequest(uint64_t(operation), requested)) return result;
        if (operation == Operation::reset) {
            decoder_->Reset();
            dredParses_.clear();
            result.count = 0;
        } else if (operation == Operation::plc) {
            webrtc::BufferT<int16_t> pcm;
            decoder_->GeneratePlc(requested, &pcm);
            if (pcm.size() > maximumSamples) return result;
            result.count = int(pcm.size());
            std::copy(pcm.begin(), pcm.end(), result.pcm.begin());
        } else if (operation == Operation::dredParse) {
            result.count = parseDred(bytes, size, uint32_t(requested), result.pcm);
        } else if (operation == Operation::dredDecode) {
            result.count = decodeDred(uint32_t(requested), result.pcm);
        } else {
            result.duration = decoder_->PacketDuration(bytes, size);
            result.redundantDuration = decoder_->PacketDurationRedundant(bytes, size);
            result.fec = decoder_->PacketHasFec(bytes, size);
            if (operation == Operation::inspect) {
                result.count = 0;
            } else if (operation == Operation::decode) {
                result.count = decoder_->Decode(bytes, size, 48000, result.pcm.size() * sizeof(int16_t), result.pcm.data(), &result.speech);
            } else if (operation == Operation::fec) {
                result.count = decoder_->DecodeRedundant(bytes, size, 48000, result.pcm.size() * sizeof(int16_t), result.pcm.data(), &result.speech);
            }
        }
        return result;
    }
    size_t heldDredParses() const { return dredParses_.size(); }
    size_t heldDredFrames() const {
        size_t count = 0;
        for (auto &parse : dredParses_) count += parse.frames.size();
        return count;
    }
private:
    struct DredParse {
        std::vector<uint8_t> packet;
        uint32_t missing = 0;
        std::vector<std::pair<uint32_t, std::unique_ptr<webrtc::AudioDecoder::EncodedAudioFrame>>> frames;
    };
    int parseDred(const uint8_t *bytes, size_t size, uint32_t missing, std::array<int16_t, maximumSamples> &out) {
        if (!size || missing < dredPieceSamples) return 0;
        dredParses_.erase(std::remove_if(dredParses_.begin(), dredParses_.end(), [bytes, size, missing](const DredParse &parse) { return parse.missing == missing && parse.packet.size() == size && std::equal(parse.packet.begin(), parse.packet.end(), bytes); }), dredParses_.end());
        const uint32_t timestamp = uint32_t(maximumDredSamples);
        auto results = decoder_->ParsePayloadWithGap(webrtc::Buffer(bytes, size), timestamp, missing);
        DredParse parse;
        int count = 0;
        for (auto &item : results) {
            if (item.priority != webrtc::AudioDecoder::kDredPriority || !item.frame) continue;
            auto offset = timestamp - item.timestamp;
            if (offset == 0 || offset % dredPieceSamples != 0 || offset > missing || size_t(count + 3) > out.size()) continue;
            if (++nextDredId_ == 0) ++nextDredId_;
            auto id = nextDredId_;
            parse.frames.emplace_back(id, std::move(item.frame));
            out[count++] = int16_t(uint16_t(offset / dredPieceSamples));
            out[count++] = int16_t(uint16_t(id & 0xffff));
            out[count++] = int16_t(uint16_t(id >> 16));
        }
        if (!parse.frames.empty()) {
            parse.packet.assign(bytes, bytes + size);
            parse.missing = missing;
            dredParses_.push_back(std::move(parse));
            while (dredParses_.size() > maximumDredParses) dredParses_.pop_front();
        }
        return count;
    }
    int decodeDred(uint32_t id, std::array<int16_t, maximumSamples> &out) {
        for (auto parse = dredParses_.begin(); parse != dredParses_.end(); ++parse) {
            auto item = std::find_if(parse->frames.begin(), parse->frames.end(), [id](const auto &entry) { return entry.first == id; });
            if (item == parse->frames.end()) continue;
            auto frame = std::move(item->second);
            parse->frames.erase(item);
            auto decoded = frame->Decode(std::span<int16_t>(out.data(), out.size()));
            if (parse->frames.empty()) dredParses_.erase(parse);
            if (!decoded) return -1;
            return int(decoded->num_decoded_samples);
        }
        return -1;
    }
    std::unique_ptr<OpusTrials> trials_;
    std::unique_ptr<webrtc::AudioDecoder> decoder_;
    std::deque<DredParse> dredParses_;
    uint32_t nextDredId_;
};

}
