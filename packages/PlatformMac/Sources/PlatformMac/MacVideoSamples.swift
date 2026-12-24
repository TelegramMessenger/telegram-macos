import CoreMedia
import CoreVideo
import PlatformServices

extension PlatformSampleTime {
    var coreMediaTime: CMTime {
        timescale > 0 ? CMTime(value: value, timescale: timescale, flags: .valid, epoch: epoch) : .invalid
    }

    init(_ time: CMTime) {
        if time.isNumeric {
            self.init(value: time.value, timescale: time.timescale, epoch: time.epoch)
        } else {
            self.init(value: 0, timescale: 0, epoch: 0)
        }
    }
}

extension MacPlatform: PlatformVideoSamples {
    public func makeVideoSample(pixelBuffer: AnyObject, position: PlatformSampleTime, duration: PlatformSampleTime, offset: PlatformSampleTime) -> AnyObject? {
        guard CFGetTypeID(pixelBuffer) == CVPixelBufferGetTypeID() else { return nil }
        let image = pixelBuffer as! CVPixelBuffer
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image, formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: duration.coreMediaTime, presentationTimeStamp: CMTimeAdd(position.coreMediaTime, offset.coreMediaTime), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image, formatDescription: format,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }

    public func videoSampleTiming(of sample: AnyObject) -> (position: PlatformSampleTime, duration: PlatformSampleTime)? {
        guard CFGetTypeID(sample) == CMSampleBufferGetTypeID() else { return nil }
        let buffer = sample as! CMSampleBuffer
        return (PlatformSampleTime(CMSampleBufferGetPresentationTimeStamp(buffer)), PlatformSampleTime(CMSampleBufferGetDuration(buffer)))
    }
}
