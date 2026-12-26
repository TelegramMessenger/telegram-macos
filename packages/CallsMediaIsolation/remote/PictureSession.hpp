#pragma once

#include "CallsRemoteVideo.hpp"
#include "modules/video_coding/include/video_error_codes.h"

namespace calls::video {

struct EncodedPicture {
    int64_t codec = 0;
    int64_t cores = 0;
    const uint8_t *bytes = nullptr;
    size_t size = 0;
    uint64_t width = 0;
    uint64_t height = 0;
    uint32_t timestamp = 0;
    int64_t ntp = 0;
    int64_t render = 0;
    bool isKey = false;
    bool missesFrames = false;
    std::optional<webrtc::ColorSpace> color;
};

class PictureSession final : public webrtc::DecodedImageCallback {
public:
    ~PictureSession() override { decoder_.reset(); }
    int32_t decode(const EncodedPicture &picture) {
        clear();
        if (!picture.bytes || picture.size == 0 || picture.size > maximumEncodedBytes || picture.width > uint64_t(maximumDimension) || picture.height > uint64_t(maximumDimension) || picture.width * picture.height > uint64_t(maximumPixels)) return WEBRTC_VIDEO_CODEC_ERROR;
        if (picture.cores < 1 || picture.cores > 8 || !(decoder_ ? picture.codec == codec_ : picture.isKey && open(picture))) return WEBRTC_VIDEO_CODEC_ERROR;
        webrtc::EncodedImage image;
        image.SetEncodedData(webrtc::EncodedImageBuffer::Create(picture.bytes, picture.size));
        image._encodedWidth = uint32_t(picture.width);
        image._encodedHeight = uint32_t(picture.height);
        image.SetRtpTimestamp(picture.timestamp);
        image.ntp_time_ms_ = picture.ntp;
        image.SetFrameType(picture.isKey ? webrtc::VideoFrameType::kVideoFrameKey : webrtc::VideoFrameType::kVideoFrameDelta);
        image.SetColorSpace(picture.color);
        auto status = decoder_->Decode(image, picture.missesFrames, picture.render);
        if (status < 0) frame_.reset();
        if (!frame_) return status;
        planes_ = frame_->video_frame_buffer()->ToI420();
        if (planes_ && planes_->width() > 0 && planes_->height() > 0 && planes_->width() <= maximumDimension && planes_->height() <= maximumDimension && int64_t(planes_->width()) * planes_->height() <= maximumPixels) return status;
        clear();
        return WEBRTC_VIDEO_CODEC_ERROR;
    }
    const webrtc::VideoFrame *frame() const { return frame_ ? &*frame_ : nullptr; }
    const webrtc::I420BufferInterface &planes() const { return *planes_; }
    int qp() const { return qp_ ? int(*qp_) : -1; }
    void clear() {
        frame_.reset();
        planes_ = nullptr;
        qp_.reset();
    }
    int32_t Decoded(webrtc::VideoFrame &frame) override { frame_ = frame; return 0; }
    void Decoded(webrtc::VideoFrame &frame, std::optional<int32_t>, std::optional<uint8_t> qp) override { frame_ = frame; qp_ = qp; }
private:
    bool open(const EncodedPicture &picture) {
        codec_ = static_cast<webrtc::VideoCodecType>(picture.codec);
        decoder_ = makeSoftwareDecoder(codec_);
        webrtc::VideoDecoder::Settings settings;
        settings.set_codec_type(codec_);
        settings.set_number_of_cores(int(picture.cores));
        settings.set_max_render_resolution(webrtc::RenderResolution(3840, 2160));
        if (codec_ != webrtc::kVideoCodecH264) settings.set_buffer_pool_size(6);
        if (!decoder_ || !decoder_->Configure(settings)) decoder_.reset();
        if (decoder_) decoder_->RegisterDecodeCompleteCallback(this);
        return decoder_ != nullptr;
    }
    std::unique_ptr<webrtc::VideoDecoder> decoder_;
    webrtc::VideoCodecType codec_ = webrtc::kVideoCodecGeneric;
    std::optional<webrtc::VideoFrame> frame_;
    webrtc::scoped_refptr<webrtc::I420BufferInterface> planes_;
    std::optional<uint8_t> qp_;
};

}
