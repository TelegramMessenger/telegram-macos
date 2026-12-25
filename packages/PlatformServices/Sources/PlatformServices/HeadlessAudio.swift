import Foundation

public final class HeadlessMediaClock: PlatformMediaClock {
    private let now: () -> Double
    private let lock = NSLock()
    private var anchorSeconds = 0.0
    private var anchorTime: Double
    private var speed = 0.0

    public init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        self.anchorTime = now()
    }

    public var nativeClock: AnyObject { self }
    public var seconds: Double { lock.withLock { current() } }
    public var rate: Double { lock.withLock { speed } }

    public func setRate(_ rate: Double) -> Bool {
        lock.withLock { anchor(current(), rate: rate) }
        return true
    }

    public func setTime(_ seconds: Double) {
        lock.withLock { anchor(seconds, rate: speed) }
    }

    public func setRate(_ rate: Double, anchoredAt seconds: Double) -> Bool {
        lock.withLock { anchor(seconds, rate: rate) }
        return true
    }

    private func current() -> Double {
        anchorSeconds + (now() - anchorTime) * speed
    }

    private func anchor(_ seconds: Double, rate: Double) {
        anchorSeconds = seconds
        anchorTime = now()
        speed = rate
    }
}

public final class HeadlessPCMOutput: PlatformPCMOutput {
    public let format: PlatformPCMFormat
    private let lock = NSLock()
    private let source: PlatformPCMSource
    private let canStart: () -> Bool
    private var running = false
    private var closed = false
    private var currentSpeed: Double
    private var currentGain: Float
    private var bytes: [UInt8] = []
    private var lastFilled = 0
    private var resetCount = 0

    init(format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource, canStart: @escaping () -> Bool) {
        self.format = format
        self.currentSpeed = speed
        self.currentGain = gain
        self.source = source
        self.canStart = canStart
    }

    public var isRunning: Bool { lock.withLock { running } }
    public var isClosed: Bool { lock.withLock { closed } }
    public var speed: Double { lock.withLock { currentSpeed } }
    public var gain: Float { lock.withLock { currentGain } }
    public var filled: Int { lock.withLock { lastFilled } }
    public var resets: Int { lock.withLock { resetCount } }

    public func start() -> Bool {
        let starts = canStart()
        return lock.withLock {
            running = !closed && starts
            return running
        }
    }

    public func stop() {
        lock.withLock { running = false }
    }

    public func close() {
        lock.withLock {
            running = false
            closed = true
        }
    }

    public func setSpeed(_ speed: Double) {
        lock.withLock { currentSpeed = speed }
    }

    public func setVolume(_ gain: Float) {
        lock.withLock { currentGain = gain }
    }

    public func reset(_ reposition: () -> Void) {
        lock.withLock {
            resetCount += 1
            reposition()
        }
    }

    public func render(frames: Int) -> [UInt8] {
        lock.withLock {
            guard running, frames > 0 else { return [] }
            let count = frames * format.bytesPerFrame
            if bytes.count < count { bytes = [UInt8](repeating: 0, count: count) }
            lastFilled = source.render(into: &bytes, count: count)
            return Array(bytes[0 ..< count])
        }
    }
}

public final class UnavailableAudio: PlatformAudio {
    public init() {}
    public func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? { nil }
    public func makeOutputClock() -> PlatformMediaClock { HeadlessMediaClock() }
    public func makeHostClock() -> PlatformMediaClock { HeadlessMediaClock() }
    public func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? { nil }
}

public final class HeadlessAudio: PlatformAudio {
    private let lock = NSLock()
    private var state = (outputs: [HeadlessPCMOutput](), opens: true, starts: true)
    public var outputs: [HeadlessPCMOutput] { lock.withLock { state.outputs } }
    public var opens: Bool {
        get { lock.withLock { state.opens } }
        set { lock.withLock { state.opens = newValue } }
    }
    public var starts: Bool {
        get { lock.withLock { state.starts } }
        set { lock.withLock { state.starts = newValue } }
    }
    private let now: () -> Double

    public init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    public func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
        guard opens else { return nil }
        let output = HeadlessPCMOutput(format: format, speed: speed, gain: gain, source: source) { [weak self] in self?.starts ?? false }
        lock.withLock { state.outputs = state.outputs.filter { !$0.isClosed } + [output] }
        return output
    }

    public func makeOutputClock() -> PlatformMediaClock { HeadlessMediaClock(now: now) }
    public func makeHostClock() -> PlatformMediaClock { HeadlessMediaClock(now: now) }

    public func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? { nil }
}
