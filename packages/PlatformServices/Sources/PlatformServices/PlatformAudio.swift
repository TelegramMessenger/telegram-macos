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
}

// Called on the renderer's queue while the main thread may be waiting for it: never wait for the main thread here.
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
    func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation?
}
