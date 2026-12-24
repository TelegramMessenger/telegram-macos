public protocol PlatformVideoSamples: AnyObject {
    func makeVideoSample<Time, Sample: AnyObject>(pixelBuffer: AnyObject, position: Time, duration: Time, offset: Time, as type: Sample.Type) -> Sample?
    func videoSampleTiming<Time>(of sample: AnyObject, as type: Time.Type) -> (position: Time, duration: Time)?
}
