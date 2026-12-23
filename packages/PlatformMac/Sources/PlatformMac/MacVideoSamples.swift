import CoreMedia
import CoreVideo
import PlatformServices

extension MacPlatform: PlatformVideoSamples {
    public func makeVideoSample<Time, Sample: AnyObject>(pixelBuffer: AnyObject, position: Time, duration: Time, offset: Time, as type: Sample.Type) -> Sample? {
        guard type == CMSampleBuffer.self, CFGetTypeID(pixelBuffer) == CVPixelBufferGetTypeID(),
              let position = position as? CMTime, let duration = duration as? CMTime, let offset = offset as? CMTime else { return nil }
        let image = pixelBuffer as! CVPixelBuffer
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image, formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: CMTimeAdd(position, offset), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image, formatDescription: format,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr else { return nil }
        return sample as? Sample
    }

    public func videoSampleTiming<Time>(of sample: AnyObject, as type: Time.Type) -> (position: Time, duration: Time)? {
        guard CFGetTypeID(sample) == CMSampleBufferGetTypeID() else { return nil }
        let buffer = sample as! CMSampleBuffer
        guard let position = CMSampleBufferGetPresentationTimeStamp(buffer) as? Time,
              let duration = CMSampleBufferGetDuration(buffer) as? Time else { return nil }
        return (position, duration)
    }
}
