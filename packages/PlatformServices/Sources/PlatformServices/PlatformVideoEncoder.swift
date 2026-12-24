import Foundation

public struct PlatformVideoTime: Equatable {
    public let ticks: Int64
    public let timescale: Int32

    public var seconds: Double { Double(ticks) / Double(timescale) }

    public init?(seconds: Double, timescale: Int32) {
        guard seconds.isFinite, seconds >= 0, timescale > 0,
              let ticks = Int64(exactly: (seconds * Double(timescale)).rounded(.towardZero)) else { return nil }
        self.init(ticks: ticks, timescale: timescale)
    }

    public init?(ticks: Int64, timescale: Int32) {
        guard ticks >= 0, timescale > 0 else { return nil }
        self.ticks = ticks
        self.timescale = timescale
    }

    package func ticks(in scale: Int32) -> Int64? {
        guard scale > 0 else { return nil }
        let from = Int64(timescale), to = Int64(scale)
        let whole = (ticks / from).multipliedReportingOverflow(by: to)
        let sum = whole.partialValue.addingReportingOverflow((ticks % from * to + from / 2) / from)
        return whole.overflow || sum.overflow ? nil : sum.partialValue
    }

    func isLater(than other: PlatformVideoTime) -> Bool {
        let a = ticks.multipliedFullWidth(by: Int64(other.timescale))
        let b = other.ticks.multipliedFullWidth(by: Int64(timescale))
        return a.high == b.high ? a.low > b.low : a.high > b.high
    }
}

public struct PlatformVideoEncodingTimeline {
    public private(set) var frameCount = 0
    public private(set) var lastTime: PlatformVideoTime?
    public private(set) var endTime: PlatformVideoTime?
    public private(set) var cancelled = false

    public init() {}

    public mutating func append(_ time: PlatformVideoTime) -> Bool {
        guard !cancelled, endTime == nil, frameCount < Int.max,
              lastTime.map({ time.isLater(than: $0) }) ?? true else { return false }
        lastTime = time
        frameCount += 1
        return true
    }

    public mutating func finish(_ time: PlatformVideoTime) -> Bool {
        guard !cancelled, endTime == nil, let lastTime, time.isLater(than: lastTime) else { return false }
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
    public let startTime: PlatformVideoTime
    public let endTime: PlatformVideoTime
    public var start: Double { startTime.seconds }
    public var end: Double { endTime.seconds }
    public let maximumBytes: Int64

    public init?(asset: AnyObject, composition: AnyObject, output: URL, start: Double, end: Double, maximumBytes: Int64) {
        guard let startTime = PlatformVideoTime(seconds: start, timescale: 1000),
              let endTime = PlatformVideoTime(seconds: end, timescale: 1000) else { return nil }
        self.init(asset: asset, composition: composition, output: output, startTime: startTime, endTime: endTime, maximumBytes: maximumBytes)
    }

    public init?(asset: AnyObject, composition: AnyObject, output: URL, startTime: PlatformVideoTime, endTime: PlatformVideoTime, maximumBytes: Int64) {
        guard output.isFileURL, endTime.isLater(than: startTime), maximumBytes > 0 else { return nil }
        self.asset = asset
        self.composition = composition
        self.output = output
        self.startTime = startTime
        self.endTime = endTime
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
    func seek(time: PlatformVideoTime, end: PlatformVideoTime)
    func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void)
    func stop()
    func thumbnail(composition: AnyObject, time: PlatformVideoTime, maximumSize: CGSize) -> PlatformImage?
}
