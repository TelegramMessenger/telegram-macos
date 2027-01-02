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

    public func ticks(in scale: Int32) -> Int64? {
        guard scale > 0 else { return nil }
        let from = Int64(timescale), to = Int64(scale)
        let whole = (ticks / from).multipliedReportingOverflow(by: to)
        let sum = whole.partialValue.addingReportingOverflow((ticks % from * to + from / 2) / from)
        return whole.overflow || sum.overflow ? nil : sum.partialValue
    }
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
