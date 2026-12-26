#include "CallsRemoteVideo.hpp"
#include "modules/video_coding/codecs/vp8/include/vp8.h"
#include "modules/video_coding/codecs/vp9/include/vp9.h"
#include "modules/video_coding/codecs/av1/dav1d_decoder.h"
#ifndef __APPLE__
#include "modules/video_coding/codecs/h264/include/h264.h"
#endif
#include "api/environment/environment_factory.h"

namespace calls::video {
std::unique_ptr<webrtc::VideoDecoder> makeSoftwareDecoder(webrtc::VideoCodecType codec) {
    switch (codec) {
        case webrtc::kVideoCodecVP8: return webrtc::CreateVp8Decoder(webrtc::CreateEnvironment());
        case webrtc::kVideoCodecVP9: return webrtc::VP9Decoder::Create();
        case webrtc::kVideoCodecAV1: return webrtc::CreateDav1dDecoder(webrtc::CreateEnvironment());
#ifndef __APPLE__
        case webrtc::kVideoCodecH264: return webrtc::H264Decoder::Create();
#endif
        default: return nullptr;
    }
}
}
