#import <XCTest/XCTest.h>

#include "GroupScenarios.h"
#include "call_session.h"

#import <AVFoundation/AVFoundation.h>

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
        return bytes[bytes.size() / 2 + 8];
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

static std::string makeFilm(uint8_t luma) {
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mp4"]]];
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:nil];
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @320, AVVideoHeightKey: @240}];
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:nil];
    [writer addInput:input];
    [writer startWriting];
    [writer startSessionAtSourceTime:kCMTimeZero];
    for (int index = 0; index < 10; index++) {
        while (!input.readyForMoreMediaData) {
            [NSThread sleepForTimeInterval:0.01];
        }
        CVPixelBufferRef pixels = makePixels(320, 240, luma);
        [adaptor appendPixelBuffer:pixels withPresentationTime:CMTimeMake(index, 10)];
        CVPixelBufferRelease(pixels);
    }
    [input markAsFinished];
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(finished); }];
    dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
    NSData *film = [NSData dataWithContentsOfURL:url];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    return {static_cast<const char *>(film.bytes), film.length};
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

- (void)testBrokenBroadcastPartsAreRefused {
    [self expect:badParts()];
}

- (void)testBroadcastVideoFollowsThePlayheadAndTakesBetterParts {
    Room room({true});
    room.members[0].joinsServer = false;
    const CallEngineID group = room.members[0].group;
    const CallEngineID video = call_engine_video(group, "one");
    const auto dark = broadcast_parts::video(makeFilm(60), "one"), light = broadcast_parts::video(makeFilm(180), "one", 90), better = broadcast_parts::video(makeFilm(120), "one", 180);
    const auto add = [&](int64_t timestamp, const std::string &part) {
        call_engine_broadcast_add_video(group, "one", timestamp, data(part), part.size());
    };
    std::vector<int> lumas;
    CallEngineFrameInfo info;
    const auto see = [&] {
        while (call_engine_next_frame(video, &info)) {
            lumas.push_back(lumaOf(video, info));
        }
    };
    add(0, dark);
    XCTAssertFalse(room.run(0.3, [&] { see(); return !lumas.empty(); }));
    call_engine_broadcast_set_playing(group, true);
    add(0, dark);
    add(1000, light);
    const double start = call_engine_broadcast_now() + 0.2;
    call_engine_broadcast_play(group, 0, start, 0);
    call_engine_broadcast_play(group, 1000, start + 1, 0);
    XCTAssertTrue(room.run(3, [&] { see(); return lumas.size() >= 3; }));
    XCTAssertEqualWithAccuracy(lumas.back(), 60, 6);
    XCTAssertEqual(info.turns, 0);
    add(0, better);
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
