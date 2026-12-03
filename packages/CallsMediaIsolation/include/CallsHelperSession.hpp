#pragma once

#include "CallsMediaTransport.hpp"
#include "ProductionReplay.hpp"

namespace calls::isolation {

class HelperSession {
public:
    HelperSession(media::SharedAudioRing &ring, uint64_t generation)
    : producer_(ring, generation), generation_(generation) {}

    bool decode(uint64_t generation, uint64_t sequence, const uint8_t *packet, size_t size) {
        if (failed_ || generation != generation_ || sequence != nextSequence_ || !packet || size == 0 || size > 2048) {
            return false;
        }
        std::vector<int16_t> pcm;
        if (!decoder_.decodeRtp(packet, size, pcm) || pcm.empty() || pcm.size() > media::audioMaximumPacketFrames) {
            failed_ = true;
            return false;
        }
        if (producer_.pushPcm(pcm.data(), static_cast<uint32_t>(pcm.size()), 1) != media::TransportStatus::ok) {
            failed_ = true;
            return false;
        }
        ++nextSequence_;
        return true;
    }

private:
    calls_lab::ProductionReplay decoder_;
    media::AudioProducer producer_;
    uint64_t generation_;
    uint64_t nextSequence_ = 1;
    bool failed_ = false;
};

}
