import Foundation

public struct PlatformH264EncoderConfiguration: Equatable {
    public let width: Int32
    public let height: Int32
    public let expectedFrameRate: Float
    public let maxKeyFrameInterval: Int
    public let averageBitRate: Int?
    public let profileLevel: String?
    public let entropyMode: String?
    public let timescale: Int32

    public init(
        width: Int32,
        height: Int32,
        expectedFrameRate: Float,
        maxKeyFrameInterval: Int,
        averageBitRate: Int? = nil,
        profileLevel: String? = nil,
        entropyMode: String? = nil,
        timescale: Int32 = 90000
    ) {
        self.width = width
        self.height = height
        self.expectedFrameRate = expectedFrameRate
        self.maxKeyFrameInterval = maxKeyFrameInterval
        self.averageBitRate = averageBitRate
        self.profileLevel = profileLevel
        self.entropyMode = entropyMode
        self.timescale = timescale
    }
}

public struct PlatformH264EncodedFrame: Equatable {
    public let data: Data
    public let extradata: Data?
    public let pts: Int64
    public let dts: Int64
    public let duration: Int64
    public let isKeyframe: Bool

    public init(data: Data, extradata: Data?, pts: Int64, dts: Int64, duration: Int64, isKeyframe: Bool) {
        self.data = data
        self.extradata = extradata
        self.pts = pts
        self.dts = dts
        self.duration = duration
        self.isKeyframe = isKeyframe
    }
}

public enum PlatformH264EncodeResult: Equatable {
    case frame(PlatformH264EncodedFrame)
    case dropped
    case failed
}

public protocol PlatformH264Encoder: AnyObject {
    func encode(sampleBuffer: AnyObject, defaultFrameDuration: Double, output: @escaping (PlatformH264EncodeResult) -> Void) -> Bool
    func samplePresentationSeconds(of sampleBuffer: AnyObject) -> Double?
    func sampleEndSeconds(of sampleBuffer: AnyObject) -> Double?
    func completeFrames()
    func invalidate()
}
