public struct PlatformSampleTime: Equatable {
    public let value: Int64
    public let timescale: Int32
    public let epoch: Int64

    public init(value: Int64, timescale: Int32, epoch: Int64 = 0) { (self.value, self.timescale, self.epoch) = (value, timescale, epoch) }
}

public protocol PlatformMediaSample: AnyObject {
    var sampleTimes: (position: PlatformSampleTime, duration: PlatformSampleTime) { get }
}

public protocol PlatformVideoSamples: AnyObject {
    func makeVideoSample(pixelBuffer: AnyObject, position: PlatformSampleTime, duration: PlatformSampleTime) -> PlatformMediaSample?
}
