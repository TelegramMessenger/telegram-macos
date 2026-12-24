import CoreMedia
import CoreVideo
import PlatformServices

func coreMediaTime<Time>(_ time: Time) -> CMTime? {
    if let value = time as? CMTime { return value }
    guard let value = time as? PlatformMediaTime else { return nil }
    let specialFlags = PlatformMediaTime.positiveInfinityFlag | PlatformMediaTime.negativeInfinityFlag | PlatformMediaTime.indefiniteFlag
    if value.flags == 0 || (value.timescale <= 0 && (value.flags & specialFlags) == 0) {
        return .invalid
    }
    return CMTime(value: value.value, timescale: value.timescale, flags: CMTimeFlags(rawValue: value.flags), epoch: value.epoch)
}

private func platformSampleTime<Time>(_ time: CMTime, as type: Time.Type) -> Time? {
    if let value = time as? Time { return value }
    if type == PlatformMediaTime.self {
        return PlatformMediaTime(value: time.value, timescale: time.timescale, flags: time.flags.rawValue, epoch: time.epoch) as? Time
    }
    return nil
}

extension MacPlatform: PlatformVideoSamples {
    public func makeVideoSample<Time, Sample: AnyObject>(pixelBuffer: AnyObject, position: Time, duration: Time, offset: Time, as type: Sample.Type) -> Sample? {
        guard type == CMSampleBuffer.self, CFGetTypeID(pixelBuffer) == CVPixelBufferGetTypeID(),
              let position = coreMediaTime(position), let duration = coreMediaTime(duration), let offset = coreMediaTime(offset) else { return nil }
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
        guard let position = platformSampleTime(CMSampleBufferGetPresentationTimeStamp(buffer), as: type),
              let duration = platformSampleTime(CMSampleBufferGetDuration(buffer), as: type) else { return nil }
        return (position, duration)
    }
}
