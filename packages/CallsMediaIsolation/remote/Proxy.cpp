#include "CallsRemoteVideo.hpp"
#include "modules/video_coding/include/video_error_codes.h"
#include "absl/strings/match.h"
#include "api/environment/environment.h"
#include <chrono>
#include <set>
#include <map>
#include <mutex>

namespace calls::video {

bool validImage(const webrtc::EncodedImage &image) {
    auto data = image.GetEncodedData();
    return data && image.data() && image.size() > 0 && image.size() <= maximumEncodedBytes && image.size() <= data->size() && image._encodedWidth <= maximumDimension && image._encodedHeight <= maximumDimension && uint64_t(image._encodedWidth) * image._encodedHeight <= maximumPixels;
}

bool validStatus(int64_t status, bool hasFrame) {
    switch (status) {
        case WEBRTC_VIDEO_CODEC_OK:
        case WEBRTC_VIDEO_CODEC_OK_REQUEST_KEYFRAME: return hasFrame;
        case WEBRTC_VIDEO_CODEC_NO_OUTPUT:
        case WEBRTC_VIDEO_CODEC_ERROR:
        case WEBRTC_VIDEO_CODEC_MEMORY:
        case WEBRTC_VIDEO_CODEC_ERR_PARAMETER:
        case WEBRTC_VIDEO_CODEC_TIMEOUT:
        case WEBRTC_VIDEO_CODEC_UNINITIALIZED: return !hasFrame;
        default: return false;
    }
}

bool validPicture(uint64_t width, uint64_t height, uint64_t timestamp, const webrtc::EncodedImage &image) {
    return width && height && width <= uint64_t(maximumDimension) && height <= uint64_t(maximumDimension) && width * height <= uint64_t(maximumPixels) && timestamp == image.RtpTimestamp();
}

std::optional<uint8_t> validQp(int64_t qp) { return qp >= 0 && qp <= 255 ? std::optional<uint8_t>(uint8_t(qp)) : std::nullopt; }

using PayloadKey = std::pair<webrtc::VideoCodecType, Digest>;
static std::mutex failedMutex;
static auto &failedPayloads = *new std::set<PayloadKey>();
static auto &pendingPayloads = *new std::map<PayloadKey, std::weak_ptr<FaultState>>();

void quarantine(webrtc::VideoCodecType codec, const Digest &digest) {
    std::lock_guard<std::mutex> lock(failedMutex);
    failedPayloads.emplace(codec, digest);
    pendingPayloads.erase({codec, digest});
}

void holdForAttribution(webrtc::VideoCodecType codec, const Digest &digest, const std::shared_ptr<FaultState> &marker) {
    std::lock_guard<std::mutex> lock(failedMutex);
    for (auto it = pendingPayloads.begin(); it != pendingPayloads.end();) {
        auto pending = it->second.lock();
        if (!pending || !pending->active()) it = pendingPayloads.erase(it);
        else ++it;
    }
    if (marker->active()) pendingPayloads[{codec, digest}] = marker;
}

class Proxy final : public webrtc::VideoDecoder {
public:
    Proxy(webrtc::VideoCodecType codec, TransportFactory factory, RetryClock clock) : codec_(codec), factory_(std::move(factory)), clock_(std::move(clock)) {
        if (!clock_) clock_ = [] { return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count(); };
    }
    bool Configure(const Settings &settings) override {
        Release();
        settings_ = settings;
        settings_.set_codec_type(codec_);
        settings_.set_number_of_cores(std::min(8, std::max(1, settings.number_of_cores())));
        settings_.set_buffer_pool_size(6);
        configured_ = true;
        return true;
    }
    int32_t Decode(const webrtc::EncodedImage &image, bool missingFrames, int64_t renderTimeMs) override {
        if (!configured_ || !callback_ || !validImage(image)) return WEBRTC_VIDEO_CODEC_ERROR;
        PayloadKey key{codec_, digest(image.data(), image.size())};
        {
            std::lock_guard<std::mutex> lock(failedMutex);
            if (failedPayloads.count(key)) return WEBRTC_VIDEO_CODEC_ERROR;
            auto it = pendingPayloads.find(key);
            if (it != pendingPayloads.end()) {
                auto marker = it->second.lock();
                if (marker && (marker->active() || marker->cancel())) return WEBRTC_VIDEO_CODEC_ERROR;
                pendingPayloads.erase(it);
            }
        }
        if (transport_ && transport_->hasEnded()) {
            transport_.reset();
            needsKeyframe_ = true;
        }
        if (needsKeyframe_ && image.FrameType() != webrtc::VideoFrameType::kVideoFrameKey) return WEBRTC_VIDEO_CODEC_ERROR;
        if (clock_() < retryAt_) return WEBRTC_VIDEO_CODEC_ERROR;
        if (!transport_) transport_ = factory_();
        auto result = transport_ ? transport_->decode(settings_, image, missingFrames, renderTimeMs) : DecodeResult{};
        if (result.connectionFailed) {
            if (result.attributed) {
                std::lock_guard<std::mutex> lock(failedMutex);
                failedPayloads.insert(key);
            }
            return failed();
        }
        needsKeyframe_ = false;
        if (result.status < WEBRTC_VIDEO_CODEC_OK) {
            successfulFrames_ = 0;
            return result.status;
        }
        if (result.frame) {
            if (result.frame->rtp_timestamp() != image.RtpTimestamp()) {
                return failed();
            }
            result.frame->set_rotation(image.rotation());
            result.frame->set_ntp_time_ms(image.ntp_time_ms_);
            result.frame->set_packet_infos(image.PacketInfos());
            if (image.VideoFrameTrackingId()) result.frame->set_id(*image.VideoFrameTrackingId());
            callback_->Decoded(*result.frame, result.decodeTimeMs, result.qp);
            successfulFrames_ = std::min(successfulFrames_ + 1, 30);
            if (successfulFrames_ == 30) failures_ = 0;
        }
        return result.status;
    }
    int32_t RegisterDecodeCompleteCallback(webrtc::DecodedImageCallback *callback) override { callback_ = callback; return WEBRTC_VIDEO_CODEC_OK; }
    int32_t Release() override { transport_.reset(); configured_ = false; needsKeyframe_ = true; return WEBRTC_VIDEO_CODEC_OK; }
    const char *ImplementationName() const override { return "Sandboxed software video"; }
private:
    int32_t failed() {
        transport_.reset();
        needsKeyframe_ = true;
        successfulFrames_ = 0;
        failures_ = std::min(failures_ + 1, 3);
        retryAt_ = clock_() + (250 << std::min(std::max(failures_ - 1, 0), 2));
        return WEBRTC_VIDEO_CODEC_ERROR;
    }
    webrtc::VideoCodecType codec_;
    TransportFactory factory_;
    RetryClock clock_;
    int failures_ = 0;
    int successfulFrames_ = 0;
    int64_t retryAt_ = 0;
    std::unique_ptr<DecoderTransport> transport_;
    Settings settings_;
    webrtc::DecodedImageCallback *callback_ = nullptr;
    bool configured_ = false;
    bool needsKeyframe_ = true;
};

std::unique_ptr<webrtc::VideoDecoder> makeProxy(webrtc::VideoCodecType codec, TransportFactory transport, RetryClock clock) {
    return std::make_unique<Proxy>(codec, std::move(transport), std::move(clock));
}

class Factory final : public webrtc::VideoDecoderFactory {
public:
    explicit Factory(std::unique_ptr<webrtc::VideoDecoderFactory> factory) : factory_(std::move(factory)) {}
    std::vector<webrtc::SdpVideoFormat> GetSupportedFormats() const override { return factory_->GetSupportedFormats(); }
    CodecSupport QueryCodecSupport(const webrtc::SdpVideoFormat &format, bool scaling) const override { return factory_->QueryCodecSupport(format, scaling); }
    bool ShouldParseReceiveQp() const override { return false; }
    std::unique_ptr<webrtc::VideoDecoder> Create(const webrtc::Environment &env, const webrtc::SdpVideoFormat &format) override {
        if (absl::EqualsIgnoreCase(format.name, "VP8")) return makeProxy(webrtc::kVideoCodecVP8);
        if (absl::EqualsIgnoreCase(format.name, "VP9")) return makeProxy(webrtc::kVideoCodecVP9);
        if (absl::EqualsIgnoreCase(format.name, "AV1")) return makeProxy(webrtc::kVideoCodecAV1);
#ifndef __APPLE__
        if (absl::EqualsIgnoreCase(format.name, "H264")) return makeProxy(webrtc::kVideoCodecH264);
#endif
        return factory_->Create(env, format);
    }
private:
    std::unique_ptr<webrtc::VideoDecoderFactory> factory_;
};

std::unique_ptr<webrtc::VideoDecoderFactory> wrapFactory(std::unique_ptr<webrtc::VideoDecoderFactory> factory, bool enable) {
    if (!enable) return factory;
    return std::make_unique<Factory>(std::move(factory));
}

}
