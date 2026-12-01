#pragma once

#include "api/video_codecs/video_decoder_factory.h"
#include <algorithm>
#include <functional>
#include <array>

namespace calls { class FaultMarker; }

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
    absl::optional<webrtc::VideoFrame> frame;
    absl::optional<int32_t> decodeTimeMs;
    absl::optional<uint8_t> qp;
};

class DecoderTransport {
public:
    virtual ~DecoderTransport() = default;
    virtual DecodeResult decode(const webrtc::VideoDecoder::Settings &, const webrtc::EncodedImage &, bool missingFrames, int64_t renderTimeMs) = 0;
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
void quarantine(webrtc::VideoCodecType codec, const std::array<unsigned char, 32> &digest);
void holdForAttribution(webrtc::VideoCodecType codec, const std::array<unsigned char, 32> &digest, const std::shared_ptr<calls::FaultMarker> &marker);
bool validImage(const webrtc::EncodedImage &image);
std::unique_ptr<DecoderTransport> makeXpcTransport();
std::unique_ptr<webrtc::VideoDecoder> makeProxy(webrtc::VideoCodecType codec, TransportFactory transport = makeXpcTransport, RetryClock clock = {});
std::unique_ptr<webrtc::VideoDecoderFactory> wrapFactory(std::unique_ptr<webrtc::VideoDecoderFactory> factory, bool enabled);
std::unique_ptr<webrtc::VideoDecoder> makeSoftwareDecoder(webrtc::VideoCodecType codec);

}
