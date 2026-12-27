#import <XCTest/XCTest.h>

#include "GroupScenarios.h"
#include "call_session.h"

#include "call_parts.h"
#include "part_samples.h"

#include "VideoCaptureInterfaceImpl.h"
#include "api/video/i420_buffer.h"
#include "pc/video_track_source_proxy.h"
#import "base/RTCVideoFrame.h"
#import "components/video_frame_buffer/RTCCVPixelBuffer.h"
#import "platform/darwin/DarwinVideoSource.h"

static CVPixelBufferRef CF_RETURNS_RETAINED makePixels(int width, int height, uint8_t luma) {
    CVPixelBufferRef pixels = nullptr;
    CVPixelBufferCreate(nullptr, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &pixels);
    CVPixelBufferLockBaseAddress(pixels, 0);
    for (size_t plane = 0; plane < 2; plane++) {
        memset(CVPixelBufferGetBaseAddressOfPlane(pixels, plane), plane == 0 ? luma : 128, CVPixelBufferGetBytesPerRowOfPlane(pixels, plane) * CVPixelBufferGetHeightOfPlane(pixels, plane));
    }
    CVPixelBufferUnlockBaseAddress(pixels, 0);
    return pixels;
}

static void capture(CallEngineID camera, uint8_t luma) {
    CVPixelBufferRef pixels = makePixels(1280, 720, luma);
    RTC_OBJC_TYPE(RTCVideoFrame) *frame = [[RTC_OBJC_TYPE(RTCVideoFrame) alloc] initWithBuffer:[[RTC_OBJC_TYPE(RTCCVPixelBuffer) alloc] initWithPixelBuffer:pixels] rotation:RTCVideoRotation_0 timeStampNs:(int64_t)(CACurrentMediaTime() * 1e9)];
    CVPixelBufferRelease(pixels);
    auto interface = call_engine::registry<call_engine::Capturer>().find(camera)->interface;
    tgcalls::StaticThreads::getThreads()->getMediaThread()->BlockingCall([&] {
        const auto source = static_cast<tgcalls::VideoCaptureInterfaceImpl *>(interface.get())->object()->getSyncAssumingSameThread()->source();
        static_cast<tgcalls::DarwinVideoTrackSource *>(static_cast<webrtc::VideoTrackSourceProxy *>(source.get())->internal())->OnCapturedFrame(frame);
    });
}

static int lumaOf(CallEngineID video, const CallEngineFrameInfo &info) {
    if (!info.isNative) {
        std::vector<uint8_t> bytes(static_cast<size_t>(info.strideY) * static_cast<size_t>(info.height));
        call_engine_copy_plane(video, 0, bytes.data(), bytes.size());
        return 16 + bytes[bytes.size() / 2 + 8] * 219 / 255;
    }
    CVPixelBufferRef pixels = call_engine_pixels(video);
    CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
    const auto *bytes = static_cast<const uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pixels, 0));
    const double luma = bytes[CVPixelBufferGetBytesPerRowOfPlane(pixels, 0) * (CVPixelBufferGetHeight(pixels) / 2) + 8];
    CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
    const bool isFullRange = CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    CVPixelBufferRelease(pixels);
    return static_cast<int>(isFullRange ? 16 + luma * 219 / 255 : luma);
}

static std::vector<uint8_t> readFilm(uint8_t luma) {
    std::vector<uint8_t> part(part_samples_film(luma, "one", 0));
    part_samples_copy(part.data(), part.size());
    const size_t header = 32;
    std::vector<uint8_t> film(call_parts_read_film("mp4", part.data() + header, part.size() - header));
    call_parts_copy_answer(film.data(), film.size());
    return film;
}

static void addFilm(CallEngineID group, const std::vector<uint8_t> &film, int64_t timestamp, int32_t rotation) {
    size_t position = 0;
    const auto number = [&](int size) {
        uint64_t value = 0;
        while (size-- > 0) {
            value = value << 8 | film[position++];
        }
        return value;
    };
    const auto codec = static_cast<CallEngineCodec>(number(1));
    const auto width = static_cast<int32_t>(number(2)), height = static_cast<int32_t>(number(2));
    for (auto count = number(4); count > 0; count--) {
        const auto time = static_cast<int64_t>(number(4));
        const bool isKey = number(1) == 1;
        const size_t size = number(4);
        call_engine_broadcast_add_frame(group, time, isKey, film.data() + position, size);
        position += size;
    }
    call_engine_broadcast_add_film(group, "one", timestamp, {codec, width, height, rotation});
}

using namespace group_scenarios;

@interface GroupCallTests : XCTestCase
@end

@implementation GroupCallTests

+ (void)setUp {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"CallsRemoteOpusAudio": @NO, @"CallsRemoteSoftwareVideo": @NO}];
}

+ (void)tearDown {
    call_engine_prepare_to_quit();
}

- (void)expect:(std::string)problem {
    XCTAssertTrue(problem.empty(), @"%s", problem.c_str());
}

- (void)testThreeCustomEnginesTalk {
    [self expect:conversation({false, false, false}, false)];
}

- (void)testThreeReferenceEnginesTalk {
    [self expect:conversation({true, true, true}, false)];
}

- (void)testBothEnginesTalkToEachOther {
    [self expect:conversation({true, false}, false)];
}

- (void)testAConferenceIsEncryptedInBothEngines {
    [self expect:conversation({true, false, true}, true)];
}

- (void)testARemovedConferenceMemberHearsAndReadsNothing {
    [self expect:strangers()];
}

- (void)testAMemberReconnectsWithTheCustomEngine {
    [self expect:reconnection(false)];
}

- (void)testAMemberReconnectsWithTheReferenceEngine {
    [self expect:reconnection(true)];
}

- (void)testAListenerBecomesASpeakerInBothEngines {
    [self expect:promotion(false)];
    [self expect:promotion(true)];
}

- (void)testLeavingWhileJoining {
    [self expect:earlyExits()];
}

- (void)seeVideoWithReferenceEngine:(BOOL)usesReferenceEngine conference:(BOOL)isConference {
    const CallEngineID camera = call_engine_capturer("desktop_capturer_screen_-1");
    CallEngineEvent event = {};
    while (!call_engine_next_event(camera, &event)) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    XCTAssertEqual(event.kind, CallEngineEventCaptureFailed);
    Room room({static_cast<bool>(usesReferenceEngine), static_cast<bool>(usesReferenceEngine)}, isConference, {camera});
    XCTAssertTrue(room.run(20, [&] { return room.members[0].isConnected && room.members[1].isConnected; }));
    std::string error;
    const auto payload = json11::Json::parse(room.members[0].payload, error);
    const CallEngineID group = room.members[1].group;
    call_engine_group_add_channel(group, {Room::user(0), room.members[0].source, CallEngineQualityThumbnail, CallEngineQualityFull}, "0");
    for (const auto &item : payload["ssrc-groups"].array_items()) {
        std::vector<uint32_t> sources;
        for (const auto &source : item["sources"].array_items()) {
            sources.push_back(static_cast<uint32_t>(source.int_value()));
        }
        call_engine_group_add_channel_sources(group, item["semantics"].string_value().c_str(), sources.data(), sources.size());
    }
    call_engine_group_request_channels(group);
    const CallEngineID video = call_engine_video(group, "0"), other = call_engine_video(group, "7");
    CallEngineFrameInfo info;
    int tick = 0, frames = 0, luma = 0;
    XCTAssertTrue(room.run(20, [&] {
        if (tick++ % 3 == 0) {
            capture(camera, 180);
        }
        while (call_engine_next_frame(video, &info)) {
            luma = lumaOf(video, info);
            frames++;
        }
        return frames >= 10;
    }), @"%d frames", frames);
    XCTAssertEqualWithAccuracy(luma, 180, 6);
    XCTAssertEqualWithAccuracy((double)info.width / info.height, 16.0 / 9.0, 0.02);
    XCTAssertFalse(call_engine_next_frame(other, &info));
    call_engine_set_capturer(room.members[0].group, 0);
    for (const auto object : {video, other, camera}) {
        call_engine_close(object);
    }
}

- (void)testVideoReachesAnotherMemberInBothEngines {
    [self seeVideoWithReferenceEngine:NO conference:NO];
    [self seeVideoWithReferenceEngine:YES conference:NO];
}

- (void)testConferenceVideoIsDecryptedInBothEngines {
    [self seeVideoWithReferenceEngine:NO conference:YES];
    [self seeVideoWithReferenceEngine:YES conference:YES];
}

- (void)testAListenerHearsTheBroadcastInBothEngines {
    [self expect:listener(false)];
    [self expect:listener(true)];
}

- (void)testBrokenBroadcastsAreRefused {
    [self expect:badBroadcasts()];
}

- (void)testBroadcastVideoFollowsThePlayheadAndTakesBetterParts {
    Room room({true});
    room.members[0].joinsServer = false;
    const CallEngineID group = room.members[0].group;
    const CallEngineID video = call_engine_video(group, "one");
    const auto dark = readFilm(60), light = readFilm(180), better = readFilm(120);
    std::vector<int> lumas;
    CallEngineFrameInfo info;
    const auto see = [&] {
        while (call_engine_next_frame(video, &info)) {
            lumas.push_back(lumaOf(video, info));
        }
    };
    addFilm(group, dark, 0, 0);
    XCTAssertFalse(room.run(0.3, [&] { see(); return !lumas.empty(); }));
    call_engine_broadcast_set_playing(group, true);
    addFilm(group, dark, 0, 0);
    addFilm(group, light, 1000, 90);
    const double start = call_engine_broadcast_now() + 0.2;
    call_engine_broadcast_play(group, 0, start, 0);
    call_engine_broadcast_play(group, 1000, start + 1, 0);
    XCTAssertTrue(room.run(3, [&] { see(); return lumas.size() >= 3; }));
    XCTAssertEqualWithAccuracy(lumas.back(), 60, 6);
    XCTAssertEqual(info.turns, 0);
    addFilm(group, better, 0, 180);
    XCTAssertTrue(room.run(1, [&] { see(); return info.turns == 2; }));
    XCTAssertEqualWithAccuracy(lumas.back(), 120, 6);
    XCTAssertTrue(room.run(3, [&] { see(); return info.turns == 1; }));
    XCTAssertEqualWithAccuracy(lumas.back(), 180, 6);
    XCTAssertGreaterThan(call_engine_broadcast_now(), start + 0.95);
    call_engine_broadcast_set_playing(group, false);
    see();
    const auto count = lumas.size();
    XCTAssertFalse(room.run(0.5, [&] { see(); return lumas.size() > count; }));
    call_engine_close(video);
}

@end
