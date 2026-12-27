#import <XCTest/XCTest.h>

#include "call_objects.h"

#include "api/video/i420_buffer.h"
#include "sdk/objc/native/src/objc_frame_buffer.h"
#import "platform/darwin/TGRTCCVPixelBuffer.h"

using namespace call_engine;

static CallEngineID lastWoken = 0;

@interface CallVideoTests : XCTestCase
@end

@implementation CallVideoTests {
    CallEngineID _id;
    std::shared_ptr<Video> _video;
}

- (void)setUp {
    call_engine_set_wake([](CallEngineID id) { lastWoken = id; });
    _id = makeID();
    _video = std::make_shared<Video>(_id);
    registry<Video>().add(_id, _video);
    lastWoken = 0;
}

- (webrtc::VideoFrame)frame:(webrtc::scoped_refptr<webrtc::VideoFrameBuffer>)buffer rotation:(webrtc::VideoRotation)rotation {
    const webrtc::ColorSpace color(webrtc::ColorSpace::PrimaryID::kUnspecified, webrtc::ColorSpace::TransferID::kUnspecified, webrtc::ColorSpace::MatrixID::kUnspecified, webrtc::ColorSpace::RangeID::kFull);
    return webrtc::VideoFrame::Builder().set_video_frame_buffer(buffer).set_rotation(rotation).set_color_space(color).build();
}

- (void)testFramesWithoutAMarkGetTheFullRange {
    auto buffer = webrtc::I420Buffer::Create(2, 2);
    memset(buffer->MutableDataY(), 235, 4);
    memset(buffer->MutableDataU(), 128, 1);
    memset(buffer->MutableDataV(), 16, 1);
    _video->OnFrame(webrtc::VideoFrame::Builder().set_video_frame_buffer(buffer).build());
    CallEngineFrameInfo info;
    XCTAssertTrue(call_engine_next_frame(_id, &info));
    const uint8_t expected[] = {255, 128, 0};
    for (int plane = 0; plane < 3; plane++) {
        NSData *bytes = CFBridgingRelease(call_engine_plane(_id, plane));
        XCTAssertEqual(bytes.length, plane == 0 ? 4ul : 1ul);
        XCTAssertEqual(((const uint8_t *)bytes.bytes)[0], expected[plane]);
    }
    XCTAssertEqual(buffer->DataY()[0], 235);
}

- (void)testDecodedFramesGiveTheirPlanesOnceAndOutliveTheNextFrame {
    auto buffer = webrtc::I420Buffer::Create(5, 3, 8, 4, 4);
    memset(buffer->MutableDataY(), 10, 8 * 3);
    memset(buffer->MutableDataU(), 20, 4 * 2);
    memset(buffer->MutableDataV(), 30, 4 * 2);
    _video->OnFrame([self frame:buffer rotation:webrtc::kVideoRotation_270]);
    buffer = nullptr;
    XCTAssertEqual(lastWoken, _id);

    CallEngineFrameInfo info;
    XCTAssertTrue(call_engine_next_frame(_id, &info));
    XCTAssertEqual(info.width, 5);
    XCTAssertEqual(info.height, 3);
    XCTAssertEqual(info.turns, 3);
    XCTAssertEqual(info.deviceTurns, -1);
    XCTAssertFalse(info.isNative || info.isMirroredHorizontally || info.isMirroredVertically);
    XCTAssertEqual(info.strideY, 8);
    XCTAssertEqual(info.strideU, 4);
    XCTAssertEqual(info.strideV, 4);

    uint8_t bytes[24] = {};
    XCTAssertEqual(call_engine_copy_plane(_id, 1, bytes, 7), 0ul);
    XCTAssertEqual(call_engine_copy_plane(_id, 1, bytes, 24), 8ul);
    XCTAssertEqual(bytes[7], 20);
    XCTAssertEqual(call_engine_copy_plane(_id, 3, bytes, 24), 0ul);

    NSData *luma = CFBridgingRelease(call_engine_plane(_id, 0));
    NSData *chroma = CFBridgingRelease(call_engine_plane(_id, 2));
    XCTAssertTrue(call_engine_pixels(_id) == nullptr);
    XCTAssertFalse(call_engine_next_frame(_id, &info));
    XCTAssertTrue(call_engine_plane(_id, 0) == nullptr);
    call_engine_close(_id);
    _video = nullptr;
    XCTAssertEqual(luma.length, 24ul);
    XCTAssertEqual(((const uint8_t *)luma.bytes)[23], 10);
    XCTAssertEqual(chroma.length, 8ul);
    XCTAssertEqual(((const uint8_t *)chroma.bytes)[7], 30);
}

- (void)testCameraFramesKeepTheirPixelsRotationAndMirroring {
    CVPixelBufferRef pixels = nullptr;
    XCTAssertEqual(CVPixelBufferCreate(nullptr, 64, 32, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nullptr, &pixels), kCVReturnSuccess);
    struct Case { webrtc::VideoRotation rotation; bool mirrored; int device; int turns; int deviceTurns; bool horizontal; bool vertical; };
    for (const Case &value : std::initializer_list<Case>{
             {webrtc::kVideoRotation_0, false, 90, 0, -1, false, false},
             {webrtc::kVideoRotation_90, true, -1, 1, -1, false, true},
             {webrtc::kVideoRotation_180, true, 270, 2, 3, true, false},
         }) {
        @autoreleasepool {
            TGRTCCVPixelBuffer *captured = [[TGRTCCVPixelBuffer alloc] initWithPixelBuffer:pixels];
            captured.shouldBeMirrored = value.mirrored;
            captured.deviceRelativeVideoRotation = value.device;
            _video->OnFrame([self frame:webrtc::make_ref_counted<webrtc::ObjCFrameBuffer>(captured) rotation:value.rotation]);
            CallEngineFrameInfo info;
            XCTAssertTrue(call_engine_next_frame(_id, &info));
            XCTAssertTrue(info.isNative);
            XCTAssertEqual(info.turns, value.turns);
            XCTAssertEqual(info.deviceTurns, value.deviceTurns);
            XCTAssertEqual(info.isMirroredHorizontally, value.horizontal);
            XCTAssertEqual(info.isMirroredVertically, value.vertical);
            CVPixelBufferRef shown = call_engine_pixels(_id);
            XCTAssertEqual(shown, pixels);
            CVPixelBufferRelease(shown);
        }
    }
    CallEngineFrameInfo info;
    XCTAssertFalse(call_engine_next_frame(_id, &info));
    XCTAssertEqual(CFGetRetainCount(pixels), 1);
    CVPixelBufferRelease(pixels);
}

- (void)testOnlyTheNewestFrameIsKeptAndAClosedVideoIsSilent {
    _video->OnFrame([self frame:webrtc::I420Buffer::Create(2, 2) rotation:webrtc::kVideoRotation_0]);
    _video->OnFrame([self frame:webrtc::I420Buffer::Create(4, 4) rotation:webrtc::kVideoRotation_0]);
    CallEngineFrameInfo info;
    XCTAssertTrue(call_engine_next_frame(_id, &info));
    XCTAssertEqual(info.width, 4);
    XCTAssertFalse(call_engine_next_frame(_id, &info));
    call_engine_close(_id);
    lastWoken = 0;
    _video->OnFrame([self frame:webrtc::I420Buffer::Create(2, 2) rotation:webrtc::kVideoRotation_0]);
    XCTAssertEqual(lastWoken, 0ull);
    XCTAssertFalse(call_engine_next_frame(_id, &info));
}

@end
