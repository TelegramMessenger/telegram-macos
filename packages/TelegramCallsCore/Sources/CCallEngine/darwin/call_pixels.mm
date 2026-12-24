#ifdef __APPLE__

#include "../call_broadcast.h"

#include "sdk/objc/native/src/objc_frame_buffer.h"
#import "platform/darwin/TGRTCCVPixelBuffer.h"

namespace call_engine {

CVPixelBufferRef nativePixels(const webrtc::VideoFrame &frame, CallEngineFrameInfo &info) {
    if (frame.video_frame_buffer()->type() != webrtc::VideoFrameBuffer::Type::kNative) {
        return nullptr;
    }
    id<RTC_OBJC_TYPE(RTCVideoFrameBuffer)> buffer = static_cast<webrtc::ObjCFrameBuffer *>(frame.video_frame_buffer().get())->wrapped_frame_buffer();
    if (![buffer isKindOfClass:[RTC_OBJC_TYPE(RTCCVPixelBuffer) class]]) {
        return nullptr;
    }
    if ([buffer isKindOfClass:[TGRTCCVPixelBuffer class]]) {
        TGRTCCVPixelBuffer *captured = (TGRTCCVPixelBuffer *)buffer;
        if (captured.shouldBeMirrored) {
            info.isMirroredHorizontally = info.turns % 2 == 0;
            info.isMirroredVertically = info.turns % 2 == 1;
            const int rotation = captured.deviceRelativeVideoRotation;
            info.deviceTurns = rotation == -1 ? -1 : rotation / 90 % 4;
        }
    }
    return CVPixelBufferRetain(((RTC_OBJC_TYPE(RTCCVPixelBuffer) *)buffer).pixelBuffer);
}

webrtc::scoped_refptr<webrtc::VideoFrameBuffer> wrapPixels(CVPixelBufferRef pixels) {
    return webrtc::make_ref_counted<webrtc::ObjCFrameBuffer>([[RTC_OBJC_TYPE(RTCCVPixelBuffer) alloc] initWithPixelBuffer:pixels]);
}

}

#endif
