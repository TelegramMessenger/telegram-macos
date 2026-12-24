public struct PlatformMediaTime: Sendable, Hashable, Equatable {
    public static let validFlag: UInt32 = 1 << 0
    public static let positiveInfinityFlag: UInt32 = 1 << 2
    public static let negativeInfinityFlag: UInt32 = 1 << 3
    public static let indefiniteFlag: UInt32 = 1 << 4

    public static let zero = PlatformMediaTime(value: 0, timescale: 1)
    public static let invalid = PlatformMediaTime(value: 0, timescale: 0, flags: 0, epoch: 0)

    public let value: Int64
    public let timescale: Int32
    public let flags: UInt32
    public let epoch: Int64

    public init(value: Int64, timescale: Int32, flags: UInt32, epoch: Int64 = 0) {
        self.value = value
        self.timescale = timescale
        self.flags = flags
        self.epoch = epoch
    }

    public init(value: Int64, timescale: Int32, epoch: Int64 = 0) {
        self.init(value: value, timescale: timescale, flags: timescale > 0 ? Self.validFlag : 0, epoch: epoch)
    }

    public var isValid: Bool { (flags & Self.validFlag) != 0 }

    public var isNumeric: Bool {
        isValid && timescale > 0 && (flags & (Self.positiveInfinityFlag | Self.negativeInfinityFlag | Self.indefiniteFlag)) == 0
    }

    public var seconds: Double {
        guard isValid else { return .nan }
        if (flags & Self.positiveInfinityFlag) != 0 { return .infinity }
        if (flags & Self.negativeInfinityFlag) != 0 { return -.infinity }
        guard isNumeric else { return .nan }
        return Double(value) / Double(timescale)
    }
}

public protocol PlatformVideoSamples: AnyObject {
    func makeVideoSample<Time, Sample: AnyObject>(pixelBuffer: AnyObject, position: Time, duration: Time, offset: Time, as type: Sample.Type) -> Sample?
    func videoSampleTiming<Time>(of sample: AnyObject, as type: Time.Type) -> (position: Time, duration: Time)?
}
