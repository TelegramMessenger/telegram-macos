#include "CallsMediaChannel.hpp"
#include "CallsRemoteAudio.hpp"
#include "CallsRemoteVideo.hpp"
#include "Messages.hpp"
#include "../audio/Mailbox.hpp"
#include "common_video/include/video_frame_buffer.h"
#include <algorithm>
#include <atomic>
#include <limits>

namespace calls {

static std::atomic<OpenMediaChannel> openChannel{nullptr};

void setMediaChannels(OpenMediaChannel open) { openChannel = open; }

namespace audio {

namespace {

constexpr uint64_t startLimitNs = 10000000000;

class ChannelMailbox final : public Mailbox {
public:
    explicit ChannelMailbox(std::unique_ptr<MediaChannel> channel) : channel_(std::move(channel)) { channel_->ask({}); }
    uint64_t startLimit() const override { return startLimitNs; }
    bool ready() const override {
        if (!isReady_ && channel_->isAnswered()) isReady_ = answer().count == 0;
        return isReady_;
    }
    bool failed() const override { return channel_->hasEnded() || (!isReady_ && channel_->isAnswered() && answer().count != 0); }
    bool answered(uint64_t) const override { return channel_->isAnswered(); }
    bool faulted(uint64_t) const override { return isRepeated_ && !channel_->isAnswered(); }
    void submit(uint64_t sequence, const Request &request, const std::optional<Digest> &) override {
        sequence_ = sequence;
        isRepeated_ = request.operation != Operation::decode && request.operation != Operation::plc && request.operation != Operation::reset;
        std::vector<uint8_t> question;
        auto bytes = channel::write(question, channel::SoundRequest{sequence, uint64_t(request.operation), request.requested}, request.size);
        if (request.size) memcpy(bytes, request.bytes, request.size);
        channel_->ask(std::move(question));
    }
    void wait(uint64_t nanos) override { channel_->wait(nanos); }
    Answer answer() const override {
        Answer result;
        result.count = std::numeric_limits<int>::max();
        channel_->read([&](std::vector<uint8_t> &message) {
            channel::SoundAnswer answer;
            const uint8_t *bytes = message.data();
            auto size = message.size();
            if (!channel::read(bytes, size, answer) || answer.sequence != sequence_ || size != size_t(std::max(answer.count, 0)) * sizeof(int16_t)) return;
            result = {answer.count, answer.duration, answer.redundantDuration, answer.speech, answer.fec != 0};
        });
        return result;
    }
    void copySamples(int16_t *samples, int count) const override {
        channel_->read([&](std::vector<uint8_t> &message) { memcpy(samples, message.data() + sizeof(channel::SoundAnswer), size_t(count) * sizeof(int16_t)); });
    }
private:
    const std::unique_ptr<MediaChannel> channel_;
    uint64_t sequence_ = 0;
    bool isRepeated_ = false;
    mutable bool isReady_ = false;
};

}

bool enabled() { return openChannel != nullptr; }

std::unique_ptr<Transport> makeTransport(int channels, const DecoderOptions &options) {
    auto open = openChannel.load();
    if (!open) return nullptr;
    std::vector<uint8_t> opening;
    auto weights = options.dred ? options.dnnWeights : nullptr;
    auto size = weights && weights->size() <= maximumDnnWeightsBytes ? weights->size() : 0;
    auto bytes = channel::write(opening, channel::Opening{channel::messagesVersion, uint32_t(channels), options.generatePlc}, size);
    if (size) memcpy(bytes, weights->data(), size);
    return makeMailboxTransport(std::make_unique<ChannelMailbox>(open(MediaKind::audio, std::move(opening), sizeof(channel::SoundAnswer) + maximumSamples * sizeof(int16_t))));
}

}

namespace video {

namespace {

constexpr uint64_t decodeLimitNs = 500000000;

class ChannelTransport final : public DecoderTransport {
public:
    explicit ChannelTransport(std::unique_ptr<MediaChannel> channel) : channel_(std::move(channel)) {}
    bool hasEnded() const override { return channel_->hasEnded(); }
    DecodeResult decode(const webrtc::VideoDecoder::Settings &settings, const webrtc::EncodedImage &image, bool, int64_t) override {
        if (onMainThread() || !validImage(image)) return {};
        std::vector<uint8_t> question;
        const channel::PictureRequest request{uint32_t(settings.codec_type()), uint32_t(settings.number_of_cores()), image._encodedWidth, image._encodedHeight, image.RtpTimestamp(), image.FrameType() == webrtc::VideoFrameType::kVideoFrameKey};
        memcpy(channel::write(question, request, image.size()), image.data(), image.size());
        channel_->ask(std::move(question));
        if (!channel_->wait(decodeLimitNs)) return {};
        auto planes = std::make_shared<std::vector<uint8_t>>();
        channel_->read([&](std::vector<uint8_t> &message) { planes->swap(message); });
        return read(planes, image);
    }
private:
    static DecodeResult read(const std::shared_ptr<std::vector<uint8_t>> &message, const webrtc::EncodedImage &image) {
        channel::PictureAnswer answer;
        const uint8_t *y = message->data();
        auto size = message->size();
        if (!channel::read(y, size, answer) || !validStatus(answer.status, answer.hasPicture)) return {};
        DecodeResult result;
        result.status = answer.status;
        result.connectionFailed = false;
        if (!answer.hasPicture) return size ? DecodeResult{} : result;
        if (!validPicture(answer.width, answer.height, answer.timestamp, image)) return {};
        const size_t luma = size_t(answer.width) * answer.height, stride = (answer.width + 1) / 2, chroma = stride * ((answer.height + 1) / 2);
        if (size != luma + 2 * chroma) return {};
        auto buffer = webrtc::WrapI420Buffer(int(answer.width), int(answer.height), y, int(answer.width), y + luma, int(stride), y + luma + chroma, int(stride), [message] {});
        result.frame = webrtc::VideoFrame::Builder().set_video_frame_buffer(buffer).set_timestamp_rtp(answer.timestamp).build();
        using Color = webrtc::ColorSpace;
        if (answer.isFullRange) result.frame->set_color_space(Color(Color::PrimaryID::kUnspecified, Color::TransferID::kUnspecified, Color::MatrixID::kUnspecified, Color::RangeID::kFull));
        result.qp = validQp(answer.qp);
        return result;
    }
    const std::unique_ptr<MediaChannel> channel_;
};

}

bool enabled() { return openChannel != nullptr; }

std::unique_ptr<DecoderTransport> makeTransport() {
    auto open = openChannel.load();
    if (!open) return nullptr;
    std::vector<uint8_t> opening;
    channel::write(opening, channel::Opening{}, 0);
    return std::make_unique<ChannelTransport>(open(MediaKind::video, std::move(opening), sizeof(channel::PictureAnswer) + size_t(maximumPixels) * 3 / 2 + size_t(maximumDimension) * 2));
}

}

}
