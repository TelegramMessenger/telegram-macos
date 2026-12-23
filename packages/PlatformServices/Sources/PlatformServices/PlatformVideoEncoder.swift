import Foundation

public struct PlatformVideoTime: Equatable {
    public let ticks: Int64
    public let timescale: Int32

    public init?(ticks: Int64, timescale: Int32) {
        guard ticks >= 0, timescale > 0 else { return nil }
        self.ticks = ticks
        self.timescale = timescale
    }
}

public struct PlatformVideoEncodingTimeline {
    public private(set) var frameCount = 0
    public private(set) var lastTime: PlatformVideoTime?
    public private(set) var endTime: PlatformVideoTime?
    public private(set) var cancelled = false

    public init() {}

    private func isLater(_ lhs: PlatformVideoTime, than rhs: PlatformVideoTime) -> Bool {
        let a = lhs.ticks.multipliedFullWidth(by: Int64(rhs.timescale))
        let b = rhs.ticks.multipliedFullWidth(by: Int64(lhs.timescale))
        return a.high == b.high ? a.low > b.low : a.high > b.high
    }

    public mutating func append(_ time: PlatformVideoTime) -> Bool {
        guard !cancelled, endTime == nil, frameCount < Int.max,
              lastTime.map({ isLater(time, than: $0) }) ?? true else { return false }
        lastTime = time
        frameCount += 1
        return true
    }

    public mutating func finish(_ time: PlatformVideoTime) -> Bool {
        guard !cancelled, endTime == nil, let lastTime, isLater(time, than: lastTime) else { return false }
        endTime = time
        return true
    }

    public mutating func cancel() { cancelled = true }
}

public struct PlatformVideoEncoderConfiguration {
    public enum Codec {
        case h264
        case hevc
    }

    public let output: URL
    public let width: Int
    public let height: Int
    public let codec: Codec
    public let bitRate: Int
    public let keyFrameInterval: Int

    public init?(output: URL, width: Int, height: Int, codec: Codec, bitRate: Int, keyFrameInterval: Int) {
        guard output.isFileURL, (1 ... PlatformVideoFrame.maximumEdge).contains(width),
              (1 ... PlatformVideoFrame.maximumEdge).contains(height), bitRate > 0, keyFrameInterval > 0 else { return nil }
        self.output = output
        self.width = width
        self.height = height
        self.codec = codec
        self.bitRate = bitRate
        self.keyFrameInterval = keyFrameInterval
    }
}

public enum PlatformVideoEncodingFrame {
    case image(PlatformImage, PlatformVideoTime)
    case finished(PlatformVideoTime)
    case failed
}

public protocol PlatformVideoEncoder: AnyObject {
    func start(on queue: DispatchQueue, cancelled: @escaping () -> Bool,
               next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void)
    func cancel()
}

public struct PlatformVideoFileExportRequest {
    public let asset: AnyObject
    public let composition: AnyObject
    public let output: URL
    public let start: Double
    public let end: Double
    public let maximumBytes: Int64

    public init?(asset: AnyObject, composition: AnyObject, output: URL, start: Double, end: Double, maximumBytes: Int64) {
        guard output.isFileURL, start.isFinite, end.isFinite, start >= 0, end > start, maximumBytes > 0 else { return nil }
        self.asset = asset
        self.composition = composition
        self.output = output
        self.start = start
        self.end = end
        self.maximumBytes = maximumBytes
    }
}

public protocol PlatformVideoFileExport: AnyObject {
    var progress: Double { get }
    var duration: Double? { get }
    func start(completed: @escaping (Bool) -> Void)
    func cancel()
}

public protocol PlatformVideoEditSession: AnyObject {
    var duration: Double { get }
    var naturalSize: CGSize { get }
    var transform: AffineTransform { get }
    var nativeAsset: AnyObject { get }
    func composition(size: CGSize, transform: AffineTransform) -> AnyObject?
    func configurePlayback(composition: AnyObject) -> Bool
    func playbackLayer() -> AnyObject?
    func seek(seconds: Double, end: Double)
    func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void)
    func stop()
    func thumbnail(composition: AnyObject, seconds: Double, maximumSize: CGSize) -> PlatformImage?
}
