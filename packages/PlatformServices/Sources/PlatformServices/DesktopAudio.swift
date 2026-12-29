import Foundation

public protocol DesktopSoundDevice: AnyObject {
    var isLive: Bool { get }
    func open(_ wants: @escaping () -> Bool) -> Bool
    func run(_ source: PlatformPCMSource) -> Bool
    func fill(from source: PlatformPCMSource)
    func interrupt()
    func pause()
    func reset(_ reposition: () -> Void)
    func setSpeed(_ speed: Double)
    func setVolume(_ gain: Float)
    func close()
}

open class DesktopAudio: PlatformAudio {
    public typealias Watch = (_ changed: @escaping () -> Void) -> PlatformObservation?

    private let now: () -> Double
    private let watch: Watch
    private let connect: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var watches: [ObjectIdentifier: DesktopOutputWatch] = [:]

    public init(now: @escaping () -> Double = { PlatformClock.now }, watch: @escaping Watch,
                connect: @escaping (@escaping () -> Void) -> Void = { $0() }) {
        (self.now, self.watch, self.connect) = (now, watch, connect)
    }

    open func device(for format: PlatformPCMFormat) -> DesktopSoundDevice? { nil }

    public func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
        guard (4000 ... 192_000).contains(format.sampleRate), (1 ... 2).contains(format.channels), let device = device(for: format) else { return nil }
        return DesktopPCMOutput(DesktopSoundPump(device, source, audio: self, speed: speed, gain: gain))
    }

    public func makeOutputClock() -> PlatformMediaClock { PortableMediaClock(now: now) }

    public func makeHostClock() -> PlatformMediaClock { PortableMediaClock(now: now) }

    public func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? {
        let added = DesktopOutputWatch(changed)
        lock.withLock { watches[ObjectIdentifier(added)] = added }
        connect { [watch] in added.connect(watch) }
        return PlatformBlockObservation { [weak self] in
            added.cancel()
            self?.lock.withLock { self?.watches[ObjectIdentifier(added)] = nil }
        }
    }

    fileprivate func outputOpened() {
        for old in lock.withLock({ Array(watches.values) }) { connect { [watch] in old.connect(watch) } }
    }

    fileprivate func outputLost() {
        lock.withLock { Array(watches.values) }.forEach { $0.changed() }
    }
}

private final class DesktopOutputWatch {
    let changed: () -> Void
    private let lock = NSLock()
    private var connection: PlatformObservation?
    private var isCancelled = false

    init(_ changed: @escaping () -> Void) { self.changed = changed }

    func connect(_ watch: DesktopAudio.Watch) {
        guard let new = watch(changed) else { return }
        let ended: PlatformObservation? = lock.withLock {
            guard !isCancelled else { return new }
            defer { connection = new }
            return connection
        }
        ended?.cancel()
    }

    func cancel() {
        let ended: PlatformObservation? = lock.withLock {
            isCancelled = true
            defer { connection = nil }
            return connection
        }
        ended?.cancel()
    }
}

private final class DesktopPCMOutput: PlatformPCMOutput {
    private let pump: DesktopSoundPump

    init(_ pump: DesktopSoundPump) { self.pump = pump }

    deinit { pump.close() }

    var isRunning: Bool { pump.isRunning }
    func start() -> Bool { pump.start() }
    func stop() { pump.stop() }
    func close() { pump.close() }
    func setSpeed(_ speed: Double) { pump.set(speed: speed) }
    func setVolume(_ gain: Float) { pump.set(gain: gain) }
    func reset(_ reposition: () -> Void) { pump.reset(reposition) }
}

private final class DesktopSoundPump {
    private enum Phase { case stopped, running, lost, closed }

    private let device: DesktopSoundDevice
    private let source: PlatformPCMSource
    private let audio: DesktopAudio
    private let lock = NSLock()
    private let filling = NSRecursiveLock()
    private var phase = Phase.stopped
    private var isOpen = false
    private var speed: Double
    private var gain: Float

    init(_ device: DesktopSoundDevice, _ source: PlatformPCMSource, audio: DesktopAudio, speed: Double, gain: Float) {
        (self.device, self.source, self.audio, self.speed, self.gain) = (device, source, audio, speed, gain)
    }

    var isRunning: Bool { current == .running && device.isLive }
    private var current: Phase { lock.withLock { phase } }

    func start() -> Bool {
        guard let isNew = open() else { return false }
        let isStarted: Bool = filling.withLock {
            let before: Phase = lock.withLock {
                defer { if phase == .stopped { phase = .running } }
                return phase
            }
            return before == .stopped ? device.run(source) : before == .running && device.isLive
        }
        guard isStarted else {
            if device.isLive { _ = leave(.running, for: .stopped) } else { lose() }
            return false
        }
        if isNew { audio.outputOpened() }
        return true
    }

    func stop() {
        guard leave(.running, for: .stopped) else { return }
        device.interrupt()
        filling.withLock {
            if current == .running { _ = device.run(source) } else { device.pause() }
        }
    }

    func close() {
        let isFirst: Bool = lock.withLock {
            defer { phase = .closed }
            return phase != .closed
        }
        guard isFirst else { return }
        device.interrupt()
        filling.withLock { device.close() }
    }

    func reset(_ reposition: () -> Void) {
        if current == .running { device.interrupt() }
        filling.withLock {
            let isPlayable = lock.withLock { isOpen && (phase == .stopped || phase == .running) }
            if isPlayable { device.reset(reposition) } else { reposition() }
        }
        if !device.isLive { lose() }
    }

    func set(speed: Double) {
        lock.withLock {
            self.speed = speed
            if isOpen { device.setSpeed(speed) }
        }
    }

    func set(gain: Float) {
        lock.withLock {
            self.gain = gain
            if isOpen { device.setVolume(gain) }
        }
    }

    private func open() -> Bool? {
        filling.withLock {
            let (phase, wasOpen) = lock.withLock { (self.phase, isOpen) }
            guard phase == .stopped || phase == .running else { return nil }
            guard !wasOpen else { return false }
            guard device.open({ [weak self] in self?.fill() ?? false }) else { return nil }
            lock.withLock {
                isOpen = true
                device.setSpeed(speed)
                device.setVolume(gain)
            }
            guard current != .closed else {
                device.close()
                return nil
            }
            return true
        }
    }

    private func fill() -> Bool {
        let isLive: Bool? = filling.withLock {
            guard current == .running else { return nil }
            device.fill(from: source)
            return device.isLive
        }
        if isLive == false { lose() }
        return isLive == true
    }

    private func lose() {
        if leave(.running, for: .lost) { audio.outputLost() }
    }

    private func leave(_ old: Phase, for new: Phase) -> Bool {
        lock.withLock {
            guard phase == old else { return false }
            phase = new
            return true
        }
    }
}
