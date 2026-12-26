#pragma once

#include "api/video_codecs/video_decoder_factory.h"
#include "CallsFaultState.hpp"
#include "CallsSystem.hpp"
#include <algorithm>
#include <functional>

namespace calls::video {

constexpr size_t maximumEncodedBytes = 2 * 1024 * 1024;
constexpr int maximumDimension = 4096;
constexpr int maximumPixels = 3840 * 2160;
constexpr int decodeTimeoutMs = 40;
constexpr int maximumDecodeTimeoutMs = 160;
constexpr uint64_t decodeTimeoutPixels = 1280 * 720;
constexpr int abandonDecodeMs = 200;
constexpr int runawayDecodeMs = 2000;
static_assert(maximumDecodeTimeoutMs < abandonDecodeMs && abandonDecodeMs < runawayDecodeMs);
inline int decodeTimeoutFor(uint64_t width, uint64_t height) {
    if (width > uint64_t(maximumDimension) || height > uint64_t(maximumDimension)) return maximumDecodeTimeoutMs;
    auto scaled = uint64_t(decodeTimeoutMs) * width * height / decodeTimeoutPixels;
    return int(std::min<uint64_t>(std::max<uint64_t>(scaled, decodeTimeoutMs), maximumDecodeTimeoutMs));
}
constexpr const char *serviceName = "org.telegram.calls.RemoteVideo";

struct DecodeResult {
    int32_t status = -1;
    bool connectionFailed = true;
    bool attributed = false;
    std::optional<webrtc::VideoFrame> frame;
    std::optional<int32_t> decodeTimeMs;
    std::optional<uint8_t> qp;
};

class DecoderTransport {
public:
    virtual ~DecoderTransport() = default;
    virtual DecodeResult decode(const webrtc::VideoDecoder::Settings &, const webrtc::EncodedImage &, bool missingFrames, int64_t renderTimeMs) = 0;
    virtual bool hasEnded() const { return false; }
};

using TransportFactory = std::function<std::unique_ptr<DecoderTransport>()>;
using RetryClock = std::function<int64_t()>;
#if CALLS_REMOTE_VIDEO_LAB
void setLabFault(int fault);
bool labDecodeStarted();
uint64_t labPeakHelperBytes();
uint64_t labHelperPid();
uint64_t labSurfaceAllocations();
double labDecodeMs();
double labSurfaceMs();
#endif
bool enabled();
void quarantine(webrtc::VideoCodecType codec, const Digest &digest);
void holdForAttribution(webrtc::VideoCodecType codec, const Digest &digest, const std::shared_ptr<FaultState> &marker);
bool validImage(const webrtc::EncodedImage &image);
bool validStatus(int64_t status, bool hasFrame);
bool validPicture(uint64_t width, uint64_t height, uint64_t timestamp, const webrtc::EncodedImage &image);
std::optional<uint8_t> validQp(int64_t qp);
std::unique_ptr<DecoderTransport> makeTransport();
std::unique_ptr<webrtc::VideoDecoder> makeProxy(webrtc::VideoCodecType codec, TransportFactory transport = makeTransport, RetryClock clock = {});
std::unique_ptr<webrtc::VideoDecoderFactory> wrapFactory(std::unique_ptr<webrtc::VideoDecoderFactory> factory, bool enabled);
std::unique_ptr<webrtc::VideoDecoder> makeSoftwareDecoder(webrtc::VideoCodecType codec);

}
