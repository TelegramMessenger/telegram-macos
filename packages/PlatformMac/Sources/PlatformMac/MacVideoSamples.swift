import CoreMedia
import CoreVideo
import PlatformServices

extension MacPlatform: PlatformVideoSamples {
    public func makeVideoSample(pixelBuffer: AnyObject, position: PlatformSampleTime, duration: PlatformSampleTime) -> PlatformMediaSample? {
        guard CFGetTypeID(pixelBuffer) == CVPixelBufferGetTypeID() else { return nil }
        return videoSample(pixelBuffer as! CVPixelBuffer, at: CMTime(position), duration: CMTime(duration))
    }
}

func videoSample(_ image: CVPixelBuffer, at position: CMTime, duration: CMTime = .invalid) -> CMSampleBuffer? {
    var format: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image, formatDescriptionOut: &format) == noErr,
          let format else { return nil }
    var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: position, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image, formatDescription: format,
                                                   sampleTiming: &timing, sampleBufferOut: &sample) == noErr else { return nil }
    return sample
}

extension CMSampleBuffer: @retroactive PlatformMediaSample {
    public var sampleTimes: (position: PlatformSampleTime, duration: PlatformSampleTime) {
        (PlatformSampleTime(CMSampleBufferGetPresentationTimeStamp(self)), PlatformSampleTime(CMSampleBufferGetDuration(self)))
    }
}

private extension PlatformSampleTime {
    init(_ time: CMTime) { self.init(value: time.value, timescale: time.isNumeric ? time.timescale : 0, epoch: time.epoch) }
}

extension CMTime {
    init(_ time: PlatformSampleTime) {
        self = time.timescale > 0 ? CMTime(value: time.value, timescale: time.timescale, flags: .valid, epoch: time.epoch) : .invalid
    }
}
