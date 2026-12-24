public struct PlatformSampleTime: Hashable, Sendable {
    public let value: Int64
    public let timescale: Int32
    public let epoch: Int64

    public init(value: Int64, timescale: Int32, epoch: Int64 = 0) {
        self.value = value
        self.timescale = timescale
        self.epoch = epoch
    }
}

public protocol PlatformVideoSamples: AnyObject {
    func makeVideoSample(pixelBuffer: AnyObject, position: PlatformSampleTime, duration: PlatformSampleTime, offset: PlatformSampleTime) -> AnyObject?
    func videoSampleTiming(of sample: AnyObject) -> (position: PlatformSampleTime, duration: PlatformSampleTime)?
}
