#include "../../audio/Service.hpp"
#include "CallsRemoteAudio.hpp"
#include "CallsAudioPlayout.hpp"
#include "CallsRemoteVideo.hpp"
#include "api/video/encoded_image.h"
#include "api/video/video_frame_buffer.h"
#include "rtc_base/logging.h"
#include <opus.h>
#include <vpx/vpx_encoder.h>
#include <vpx/vp8cx.h>
#include <cmath>
#include <cstdio>
#include <signal.h>
#include <string>
#include <thread>
#include <vector>
#import <Foundation/Foundation.h>

using namespace calls::audio;

static int failures = 0;
static void check(bool condition, const std::string &message) {
    printf("%s %s\n", condition ? "PASS" : "FAIL", message.c_str());
    fflush(stdout);
    if (!condition) failures += 1;
}

static uint64_t now() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

class PrintSink : public webrtc::LogSink {
public:
    void OnLogMessage(const std::string &message) override {
        printf("rtc %s", message.c_str());
        fflush(stdout);
    }
};

static NSDictionary *report(xpc_connection_t connection) {
    auto request = xpc_dictionary_create(nullptr, nullptr, 0);
    xpc_dictionary_set_string(request, "op", "bootstrap_report");
    auto reply = xpc_connection_send_message_with_reply_sync(connection, request);
    if (xpc_get_type(reply) != XPC_TYPE_DICTIONARY) return nil;
    auto text = xpc_dictionary_get_string(reply, "report");
    if (!text) return nil;
    printf("status %s\n", text);
    auto plain = xpc_dictionary_create(nullptr, nullptr, 0);
    xpc_dictionary_set_string(plain, "op", "release");
    xpc_dictionary_set_uint64(plain, "token", 0);
    auto plainReply = xpc_connection_send_message_with_reply_sync(connection, plain);
    bool dropped = xpc_get_type(plainReply) == XPC_TYPE_DICTIONARY && xpc_dictionary_get_bool(plainReply, "bootstrap_dropped");
    printf("ordinary reply bootstrap_dropped=%d\n", dropped);
    NSData *data = [NSData dataWithBytes:text length:strlen(text)];
    NSDictionary *object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![object isKindOfClass:[NSDictionary class]]) return nil;
    NSMutableDictionary *result = [object mutableCopy];
    result[@"reply_dropped"] = @(dropped);
    return result;
}

static xpc_connection_t connect() {
    auto connection = xpc_connection_create(calls::video::serviceName, dispatch_queue_create("calls.bootstrap.raw", DISPATCH_QUEUE_SERIAL));
    xpc_connection_set_event_handler(connection, ^(xpc_object_t) {});
    xpc_connection_resume(connection);
    return connection;
}

static void checkStatus(NSDictionary *status, const std::string &label) {
    check([status[@"dropped"] boolValue], label + ": helper reports bootstrap dropped");
    check([status[@"reply_dropped"] boolValue], label + ": an ordinary reply carries bootstrap_dropped=1");
    check([status[@"special_null"] boolValue], label + ": TASK_BOOTSTRAP_PORT is null");
    check([status[@"global_null"] boolValue], label + ": bootstrap_port global is null");
    check([status[@"remaining"] intValue] == 0 && [status[@"object_known"] boolValue], label + ": no send right in the space names the old bootstrap port");
    check([status[@"xpc_after"] intValue] == 1, label + ": xpc_connection_create_mach_service(launchservicesd) is invalid after the drop");
    int before = [status[@"xpc_before"] intValue];
    check(before == 2 || before == 3, label + ": the same xpc lookup reached launchservicesd before the drop (" + std::to_string(before) + ")");
    NSDictionary *lookups = status[@"lookups"];
    for (NSString *name in @[@"com.apple.pasteboard.1", @"com.apple.coreservices.launchservicesd", @"com.apple.windowserver.active", @"com.apple.dock.server", @"com.apple.tccd", @"com.apple.CARenderServer"]) {
        NSArray *pair = lookups[name];
        bool valid = pair.count == 2 && [pair[0] intValue] == 0 && [pair[1] intValue] != 0;
        check(valid, label + ": bootstrap_look_up(" + name.UTF8String + ") before=" + std::to_string(pair.count ? [pair[0] intValue] : -1) + " after=" + std::to_string(pair.count == 2 ? [pair[1] intValue] : -1));
    }
}

static std::vector<std::vector<uint8_t>> encodeOpus(int count) {
    int error = 0;
    auto encoder = opus_encoder_create(48000, 1, OPUS_APPLICATION_VOIP, &error);
    opus_encoder_ctl(encoder, OPUS_SET_BITRATE(32000));
    std::vector<std::vector<uint8_t>> packets;
    int16_t pcm[960];
    for (int p = 0; p < count; ++p) {
        for (int i = 0; i < 960; ++i) {
            double t = (p * 960 + i) / 48000.0;
            pcm[i] = int16_t(6000 * std::sin(2 * M_PI * 180 * t) + 3000 * std::sin(2 * M_PI * 720 * t));
        }
        uint8_t out[1500];
        int size = opus_encode(encoder, pcm, 960, out, sizeof(out));
        packets.emplace_back(out, out + size);
    }
    opus_encoder_destroy(encoder);
    return packets;
}

static void decodeAudio(const std::string &label, int packetsCount) {
    auto packets = encodeOpus(packetsCount);
    auto transport = makeXpcTransport(1);
    auto start = now();
    while (!transport->ready() && now() - start < 3 * NSEC_PER_SEC) usleep(1000);
    DecoderSession reference(1);
    int decoded = 0;
    int exact = 0;
    for (auto &packet : packets) {
        Result result;
        auto deadline = now() + 2 * NSEC_PER_SEC;
        do {
            PlayoutScope scope;
            result = transport->perform(Operation::decode, packet.data(), packet.size(), 0);
            if (!result.connected) usleep(2000);
        } while (!result.connected && now() < deadline);
        auto expected = reference.perform(Operation::decode, packet.data(), packet.size(), 0);
        if (result.connected && result.count == 960) {
            decoded += 1;
            if (std::equal(result.pcm.begin(), result.pcm.begin() + 960, expected.pcm.begin())) exact += 1;
        }
        usleep(20000);
    }
    check(decoded == packetsCount && exact == packetsCount, label + ": helper decoded " + std::to_string(decoded) + "/" + std::to_string(packetsCount) + " Opus packets, " + std::to_string(exact) + " bit-exact with an in-process decoder");
}

static std::vector<std::pair<std::vector<uint8_t>, bool>> encodeVp8(int width, int height, int count) {
    vpx_codec_ctx_t codec;
    vpx_codec_enc_cfg_t config;
    vpx_codec_enc_config_default(vpx_codec_vp8_cx(), &config, 0);
    config.g_w = width;
    config.g_h = height;
    config.rc_target_bitrate = 600;
    config.g_lag_in_frames = 0;
    config.kf_max_dist = 1000;
    std::vector<std::pair<std::vector<uint8_t>, bool>> frames;
    if (vpx_codec_enc_init(&codec, vpx_codec_vp8_cx(), &config, 0) != VPX_CODEC_OK) return frames;
    vpx_image_t image;
    vpx_img_alloc(&image, VPX_IMG_FMT_I420, width, height, 16);
    for (int index = 0; index < count; ++index) {
        for (int y = 0; y < height; ++y) for (int x = 0; x < width; ++x) image.planes[0][y * image.stride[0] + x] = uint8_t((x + y + index * 4) & 0xff);
        for (int y = 0; y < height / 2; ++y) for (int x = 0; x < width / 2; ++x) {
            image.planes[1][y * image.stride[1] + x] = uint8_t(96 + x);
            image.planes[2][y * image.stride[2] + x] = uint8_t(160 - y);
        }
        vpx_codec_encode(&codec, &image, index, 1, index == 0 ? VPX_EFLAG_FORCE_KF : 0, VPX_DL_REALTIME);
        vpx_codec_iter_t iterator = nullptr;
        while (auto packet = vpx_codec_get_cx_data(&codec, &iterator)) {
            if (packet->kind != VPX_CODEC_CX_FRAME_PKT) continue;
            auto bytes = static_cast<const uint8_t *>(packet->data.frame.buf);
            frames.emplace_back(std::vector<uint8_t>(bytes, bytes + packet->data.frame.sz), (packet->data.frame.flags & VPX_FRAME_IS_KEY) != 0);
        }
    }
    vpx_img_free(&image);
    vpx_codec_destroy(&codec);
    return frames;
}

static void decodeVideo(const std::string &label) {
    auto frames = encodeVp8(320, 240, 12);
    auto transport = calls::video::makeXpcTransport();
    webrtc::VideoDecoder::Settings settings;
    settings.set_codec_type(webrtc::kVideoCodecVP8);
    settings.set_number_of_cores(1);
    int decoded = 0;
    int sized = 0;
    for (size_t index = 0; index < frames.size(); ++index) {
        webrtc::EncodedImage image;
        image.SetEncodedData(webrtc::EncodedImageBuffer::Create(frames[index].first.data(), frames[index].first.size()));
        image._encodedWidth = 320;
        image._encodedHeight = 240;
        image.SetRtpTimestamp(uint32_t(9000 + index * 3000));
        image.SetFrameType(frames[index].second ? webrtc::VideoFrameType::kVideoFrameKey : webrtc::VideoFrameType::kVideoFrameDelta);
        auto result = transport->decode(settings, image, false, 0);
        if (result.frame) {
            decoded += 1;
            auto buffer = result.frame->video_frame_buffer();
            if (buffer->width() == 320 && buffer->height() == 240) sized += 1;
        }
    }
    check(!frames.empty() && decoded == int(frames.size()) && sized == decoded, label + ": helper decoded " + std::to_string(decoded) + "/" + std::to_string(frames.size()) + " VP8 frames into 320x240 IOSurfaces");
}

int main(int argc, char **argv) {
    (void)argc;
    (void)argv;
    static PrintSink sink;
    webrtc::LogMessage::AddLogToStream(&sink, webrtc::LS_WARNING);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 90 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        printf("RESULT FAIL harness timed out\n");
        fflush(stdout);
        _exit(2);
    });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        auto first = connect();
        NSDictionary *firstStatus = report(first);
        check(firstStatus != nil, "first connection answered the DEBUG bootstrap report");
        if (!firstStatus) {
            printf("RESULT FAIL helper did not answer\n");
            exit(1);
        }
        checkStatus(firstStatus, "first connection");
        decodeAudio("after drop, audio with audio_hold", 75);
        decodeVideo("after drop, video");
        xpc_connection_cancel(first);
        usleep(300000);
        auto second = connect();
        NSDictionary *secondStatus = report(second);
        check(secondStatus && [secondStatus[@"pid"] intValue] == [firstStatus[@"pid"] intValue], "second connection accepted by the same helper process " + std::to_string([secondStatus[@"pid"] intValue]));
        if (secondStatus) checkStatus(secondStatus, "second connection");
        decodeAudio("second connection, audio", 20);
        decodeVideo("second connection, video");
        xpc_connection_cancel(second);
        printf("RESULT %s\n", failures ? "FAIL" : "PASS");
        fflush(stdout);
        exit(failures ? 1 : 0);
    });
    dispatch_main();
}
