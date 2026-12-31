import Foundation

public struct PlatformH264EncoderConfiguration: Equatable {
    public let width: Int
    public let height: Int
    public let frameRate: Double
    public let keyFrameInterval: Int
    public let bitRate: Int
    public let timescale: Int32
    public let cancellation: PlatformMovieCancellation?

    public init(width: Int, height: Int, frameRate: Double, keyFrameInterval: Int, bitRate: Int, timescale: Int32, cancellation: PlatformMovieCancellation? = nil) {
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.keyFrameInterval = keyFrameInterval
        self.bitRate = bitRate
        self.timescale = timescale
        self.cancellation = cancellation
    }

    public static func size(nearest width: Int, _ height: Int) -> (width: Int, height: Int) {
        let shortest = 16, short = Double(min(width, height)), long = Double(max(width, height))
        let scale = min(max(1, Double(shortest) / short), 2160 / short, 3840 / long)
        func edge(_ length: Int) -> Int { max(shortest, Int((Double(length) * scale / 2).rounded()) * 2) }
        return (edge(width), edge(height))
    }
}

public struct PlatformH264Frame: Equatable {
    public let data: Data
    public let decoderConfiguration: Data?
    public let presentationTime: Int64
    public let duration: Int64?
    public let isKeyFrame: Bool

    public init(data: Data, decoderConfiguration: Data?, presentationTime: Int64, duration: Int64?, isKeyFrame: Bool) {
        self.data = data
        self.decoderConfiguration = decoderConfiguration
        self.presentationTime = presentationTime
        self.duration = duration
        self.isKeyFrame = isKeyFrame
    }
}

public enum PlatformH264Output: Equatable {
    case frame(PlatformH264Frame)
    case dropped
    case failed
}

public protocol PlatformVideoBuffer: AnyObject {
    var presentationTime: Double { get }
}

public protocol PlatformH264Encoder: AnyObject {
    func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer?
    func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool
    func finish()
    func invalidate()
}
