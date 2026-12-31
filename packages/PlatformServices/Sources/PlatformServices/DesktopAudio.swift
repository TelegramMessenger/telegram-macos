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

public typealias SoundWants = @convention(c) (UInt32) -> Void

package enum SoundListeners {
    private static let lock = NSLock()
    private static var last: UInt32 = 0
    private static var listeners: [UInt32: () -> Void] = [:]

    package static let call: SoundWants = { id in SoundListeners.lock.withLock { SoundListeners.listeners[id] }?() }

    package static func register(_ listener: @escaping () -> Void) -> UInt32 {
        lock.withLock {
            last += 1
            listeners[last] = listener
            return last
        }
    }

    package static func unregister(_ id: UInt32) { lock.withLock { listeners[id] = nil } }

    package static func watch(_ start: @escaping (UInt32, SoundWants) -> Bool, _ stop: @escaping (UInt32) -> Void) -> DesktopAudio.Watch {
        { changed in
            let id = register(changed)
            guard start(id, call) else {
                unregister(id)
                return nil
            }
            return PlatformBlockObservation {
                stop(id)
                unregister(id)
            }
        }
    }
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

    func connect(_ watch: DesktopAudio.Watch) { if let new = watch(changed) { replace(with: new) } }

    func cancel() { replace(with: nil) }

    private func replace(with new: PlatformObservation?) {
        let ended: PlatformObservation? = lock.withLock {
            guard !isCancelled else { return new }
            isCancelled = new == nil
            defer { connection = new }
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
            transition(from: .stopped, to: .running) ? device.run(source) : isRunning
        }
        guard isStarted else {
            if device.isLive { _ = transition(from: .running, to: .stopped) } else { lose() }
            return false
        }
        if isNew { audio.outputOpened() }
        return true
    }

    func stop() {
        guard transition(from: .running, to: .stopped) else { return }
        device.interrupt()
        filling.withLock {
            if current == .running { _ = device.run(source) } else { device.pause() }
        }
    }

    func close() {
        guard transition(to: .closed) else { return }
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

    func set(speed: Double? = nil, gain: Float? = nil) {
        lock.withLock {
            if let speed { self.speed = speed }
            if let gain { self.gain = gain }
            guard isOpen else { return }
            if let speed { device.setSpeed(speed) }
            if let gain { device.setVolume(gain) }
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
        if transition(from: .running, to: .lost) { audio.outputLost() }
    }

    private func transition(from old: Phase? = nil, to new: Phase) -> Bool {
        lock.withLock {
            guard phase != new, old == nil || phase == old else { return false }
            phase = new
            return true
        }
    }
}
