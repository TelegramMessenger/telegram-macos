#pragma once

#include "CallsRemoteAudio.hpp"
#include "api/audio_codecs/audio_decoder_factory_template.h"
#include "api/audio_codecs/opus/audio_decoder_opus.h"
#include <algorithm>
#include "modules/audio_coding/codecs/opus/audio_decoder_opus.h"

namespace calls::audio {

class OpusTrials final : public webrtc::FieldTrialsView {
public:
    OpusTrials(bool generatePlc, bool previousDuration) : generatePlc_(generatePlc), previousDuration_(previousDuration) {}
    std::string Lookup(absl::string_view key) const override {
        if (key == "WebRTC-Audio-OpusGeneratePlc") return generatePlc_ ? "Enabled" : "Disabled";
        if (key == "WebRTC-Audio-OpusPlcUsePrevDecodedSamples") return previousDuration_ ? "Enabled" : "Disabled";
        return "";
    }
private:
    bool generatePlc_;
    bool previousDuration_;
};

class HelperFactory : public webrtc::AudioDecoderFactory {
public:
    HelperFactory(bool generatePlc, bool previousDuration) : trials_(generatePlc, previousDuration) {}
    std::vector<webrtc::AudioCodecSpec> GetSupportedDecoders() override {
        std::vector<webrtc::AudioCodecSpec> specs;
        webrtc::AudioDecoderOpus::AppendSupportedDecoders(&specs);
        return specs;
    }
    bool IsSupportedDecoder(const webrtc::SdpAudioFormat &format) override { return bool(webrtc::AudioDecoderOpus::SdpToConfig(format)); }
    std::unique_ptr<webrtc::AudioDecoder> MakeAudioDecoder(const webrtc::SdpAudioFormat &format, absl::optional<webrtc::AudioCodecPairId>) override {
        auto config = webrtc::AudioDecoderOpus::SdpToConfig(format);
        if (!config) return nullptr;
        return std::make_unique<webrtc::AudioDecoderOpusImpl>(config->num_channels, config->sample_rate_hz, trials_);
    }
private:
    OpusTrials trials_;
};

class DecoderSession {
public:
    explicit DecoderSession(int channels, bool generatePlc = false, bool previousDuration = false) {
        if (channels != 1 && channels != 2) return;
        auto factory = rtc::make_ref_counted<HelperFactory>(generatePlc, previousDuration);
        decoder_ = factory->MakeAudioDecoder(webrtc::SdpAudioFormat("opus", 48000, 2, {{"stereo", channels == 2 ? "1" : "0"}}), absl::nullopt);
    }
    Result perform(Operation operation, const uint8_t *bytes, size_t size, size_t requested) {
        Result result;
        result.connected = true;
        if (!decoder_ || size > maximumPacketBytes || (size && !bytes)) return result;
        if (operation == Operation::reset) {
            decoder_->Reset();
            result.count = 0;
        } else if (operation == Operation::plc) {
            if (requested > maximumFrames) return result;
            rtc::BufferT<int16_t> pcm;
            decoder_->GeneratePlc(requested, &pcm);
            if (pcm.size() > maximumSamples) return result;
            result.count = int(pcm.size());
            std::copy(pcm.begin(), pcm.end(), result.pcm.begin());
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
private:
    std::unique_ptr<webrtc::AudioDecoder> decoder_;
};

}
