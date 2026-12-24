import Foundation

public struct PlatformPCMFormat: Equatable {
    public let sampleRate: Int
    public let channels: Int

    public init(sampleRate: Int, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    public var bytesPerFrame: Int { channels * MemoryLayout<Int16>.size }
}

public protocol PlatformPCMSource: AnyObject {
    func render(into bytes: inout [UInt8], count: Int) -> Int
}

public protocol PlatformMediaClock: AnyObject {
    var seconds: Double { get }
    var rate: Double { get }
    var nativeClock: AnyObject { get }
    @discardableResult func setRate(_ rate: Double) -> Bool
    func setTime(_ seconds: Double)
    @discardableResult func setRate(_ rate: Double, anchoredAt seconds: Double) -> Bool
    var time: PlatformVideoTime? { get }
    func ticks(in timescale: Int32) -> Int64?
    func attach(_ timer: DispatchSourceTimer, firingAt time: PlatformVideoTime) -> PlatformObservation?
}

public extension PlatformMediaClock {
    var time: PlatformVideoTime? { PlatformVideoTime(seconds: seconds, timescale: 1_000_000_000) }
    func ticks(in timescale: Int32) -> Int64? { Int64(exactly: (seconds * Double(timescale)).rounded(.towardZero)) }
    func attach(_ timer: DispatchSourceTimer, firingAt time: PlatformVideoTime) -> PlatformObservation? { nil }
}

public protocol PlatformPCMOutput: AnyObject {
    var isRunning: Bool { get }
    func start() -> Bool
    func stop()
    func close()
    func setSpeed(_ speed: Double)
    func setVolume(_ gain: Float)
    func reset(_ reposition: () -> Void)
}

public extension PlatformPCMOutput {
    func reset(_ reposition: () -> Void) {
        reposition()
    }
}

public protocol PlatformAudio: AnyObject {
    func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput?
    func makeOutputClock() -> PlatformMediaClock
    func makeHostClock() -> PlatformMediaClock
    func clock(following nativeClock: AnyObject) -> PlatformMediaClock?
    func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation?
}

public extension PlatformAudio {
    func clock(following nativeClock: AnyObject) -> PlatformMediaClock? { nativeClock as? PlatformMediaClock }
}
