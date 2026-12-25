import Foundation
import PlatformServices

public struct LinuxNativeSound {
    public typealias Wants = @convention(c) (UInt32) -> Void

    public static let live: Int32 = 0

    public let served: () -> Bool
    public let open: (UInt32, UInt32, UInt32, Wants) -> Int32
    public let need: (UInt32) -> Int
    public let put: (UInt32, [UInt8], Int) -> Int
    public let run: (UInt32, Bool) -> Void
    public let flush: (UInt32) -> Void
    public let gain: (UInt32, Float) -> Void
    public let speed: (UInt32, Double) -> Void
    public let state: (UInt32) -> Int32
    public let played: (UInt32) -> Double
    public let close: (UInt32) -> Void
    public let watch: (UInt32, Wants) -> Int32
    public let unwatch: (UInt32) -> Void
    public let devices: (inout [UInt8]) -> Int

    public init(served: @escaping () -> Bool, open: @escaping (UInt32, UInt32, UInt32, Wants) -> Int32, need: @escaping (UInt32) -> Int, put: @escaping (UInt32, [UInt8], Int) -> Int,
                run: @escaping (UInt32, Bool) -> Void, flush: @escaping (UInt32) -> Void, gain: @escaping (UInt32, Float) -> Void,
                speed: @escaping (UInt32, Double) -> Void, state: @escaping (UInt32) -> Int32, played: @escaping (UInt32) -> Double,
                close: @escaping (UInt32) -> Void, watch: @escaping (UInt32, Wants) -> Int32, unwatch: @escaping (UInt32) -> Void,
                devices: @escaping (inout [UInt8]) -> Int) {
        self.served = served
        (self.open, self.need, self.put, self.run, self.flush, self.gain, self.speed) = (open, need, put, run, flush, gain, speed)
        (self.state, self.played, self.close, self.watch, self.unwatch, self.devices) = (state, played, close, watch, unwatch, devices)
    }
}

public struct LinuxOutputDevice: Equatable {
    public let name: String
    public let description: String
    public let isDefault: Bool

    public init(name: String, description: String, isDefault: Bool) {
        (self.name, self.description, self.isDefault) = (name, description, isDefault)
    }
}

private final class LinuxWatch: @unchecked Sendable {
    private let native: LinuxNativeSound
    let changed: () -> Void
    private let lock = NSLock()
    private var id: UInt32?
    private var cancelled = false

    init(native: LinuxNativeSound, changed: @escaping () -> Void) {
        (self.native, self.changed) = (native, changed)
    }

    func connect() {
        DispatchQueue.global().async { [self] in
            let new = LinuxAudio.register(watcher: changed)
            guard native.watch(new, LinuxAudio.changed) == LinuxNativeSound.live else { return LinuxAudio.unregister(new) }
            end(lock.withLock {
                guard !cancelled else { return new }
                defer { id = new }
                return id
            })
        }
    }

    func cancel() {
        end(lock.withLock {
            cancelled = true
            defer { id = nil }
            return id
        })
    }

    private func end(_ id: UInt32?) {
        guard let id else { return }
        native.unwatch(id)
        LinuxAudio.unregister(id)
    }
}

public final class LinuxAudio: PlatformAudio {
    private static let registry = NSLock()
    private static var last: UInt32 = 0
    private static var pumps: [UInt32: () -> Void] = [:]
    private static var watchers: [UInt32: () -> Void] = [:]

    static let wants: LinuxNativeSound.Wants = { id in LinuxAudio.registry.withLock { LinuxAudio.pumps[id] }?() }
    static let changed: LinuxNativeSound.Wants = { id in LinuxAudio.registry.withLock { LinuxAudio.watchers[id] }?() }

    static func register(pump: @escaping () -> Void) -> UInt32 {
        registry.withLock {
            last += 1
            pumps[last] = pump
            return last
        }
    }

    static func register(watcher: @escaping () -> Void) -> UInt32 {
        registry.withLock {
            last += 1
            watchers[last] = watcher
            return last
        }
    }

    static func unregister(_ id: UInt32) {
        registry.withLock {
            pumps[id] = nil
            watchers[id] = nil
        }
    }

    let native: LinuxNativeSound
    private let lock = NSLock()
    private var watches: [ObjectIdentifier: LinuxWatch] = [:]

    public init(native: LinuxNativeSound) {
        self.native = native
    }

    @discardableResult
    public static func install(_ native: LinuxNativeSound) -> Bool {
        Platform.installAudio(LinuxAudio(native: native))
    }

    public func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
        guard (4000 ... 192_000).contains(format.sampleRate), (1 ... 2).contains(format.channels), native.served() else { return nil }
        return LinuxPCMOutput(audio: self, format: format, speed: speed, gain: gain, source: source)
    }

    public func makeOutputClock() -> PlatformMediaClock { PortableMediaClock() }

    public func makeHostClock() -> PlatformMediaClock { PortableMediaClock() }

    public func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? {
        let watch = LinuxWatch(native: native, changed: changed)
        lock.withLock { watches[ObjectIdentifier(watch)] = watch }
        watch.connect()
        return PlatformBlockObservation { [weak self] in
            watch.cancel()
            self?.lock.withLock { self?.watches[ObjectIdentifier(watch)] = nil }
        }
    }

    public func devices() -> [LinuxOutputDevice] {
        var names = [UInt8](repeating: 0, count: 16384)
        let count = native.devices(&names)
        guard count > 0 else { return [] }
        return String(decoding: names.prefix(min(count, names.count)), as: UTF8.self).split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { return nil }
            return LinuxOutputDevice(name: String(fields[1]), description: String(fields[2]), isDefault: fields[0] == "*")
        }
    }

    func announce() {
        lock.withLock { Array(watches.values) }.forEach { $0.changed() }
    }

    func renewWatches() {
        lock.withLock { Array(watches.values) }.forEach { $0.connect() }
    }
}

final class LinuxPCMOutput: PlatformPCMOutput {
    private let audio: LinuxAudio
    private let native: LinuxNativeSound
    private let format: PlatformPCMFormat
    private let source: PlatformPCMSource
    private let lock = NSLock()
    private let pumping = NSLock()
    private var id: UInt32 = 0
    private var opened = false
    private var running = false
    private var closed = false
    private var lost = false
    private var speed: Double
    private var gain: Float
    private var bytes: [UInt8] = []

    init(audio: LinuxAudio, format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) {
        self.audio = audio
        self.native = audio.native
        self.format = format
        self.source = source
        self.speed = speed
        self.gain = gain
    }

    deinit {
        guard opened, !closed else { return }
        native.close(id)
        LinuxAudio.unregister(id)
    }

    var isRunning: Bool {
        lock.withLock { running && !closed && !lost } && native.state(id) == LinuxNativeSound.live
    }

    func start() -> Bool {
        let (isClosed, isOpened, wasLost) = lock.withLock { (closed, opened, lost) }
        guard !isClosed, !wasLost else { return false }
        if !isOpened {
            let id = LinuxAudio.register(pump: { [weak self] in self?.pump() })
            guard native.open(id, UInt32(format.sampleRate), UInt32(format.channels), LinuxAudio.wants) == LinuxNativeSound.live else {
                LinuxAudio.unregister(id)
                return false
            }
            let (speed, gain, wasClosed) = lock.withLock { () -> (Double, Float, Bool) in
                (self.id, opened) = (id, true)
                return (self.speed, self.gain, closed)
            }
            guard !wasClosed else {
                native.close(id)
                LinuxAudio.unregister(id)
                return false
            }
            native.speed(id, speed)
            native.gain(id, gain)
        }
        lock.withLock { running = !closed }
        pump()
        native.run(id, true)
        guard isRunning else { return false }
        if !isOpened { audio.renewWatches() }
        return true
    }

    func stop() {
        let isOpened = lock.withLock { () -> Bool in
            running = false
            return opened
        }
        if isOpened { native.run(id, false) }
    }

    func close() {
        let wasOpened = lock.withLock { () -> Bool in
            (running, closed) = (false, true)
            return opened
        }
        guard wasOpened else { return }
        native.close(id)
        pumping.withLock {}
        LinuxAudio.unregister(id)
    }

    func setSpeed(_ speed: Double) {
        let isOpened = lock.withLock { () -> Bool in
            self.speed = speed
            return opened
        }
        if isOpened { native.speed(id, speed) }
    }

    func setVolume(_ gain: Float) {
        let isOpened = lock.withLock { () -> Bool in
            self.gain = gain
            return opened
        }
        if isOpened { native.gain(id, gain) }
    }

    func reset(_ reposition: () -> Void) {
        pumping.withLock {
            if lock.withLock({ opened && !closed && !lost }) { native.flush(id) }
            reposition()
        }
    }

    private func pump() {
        let failed = pumping.withLock { () -> Bool in
            guard lock.withLock({ running && !closed && !lost }) else { return false }
            for _ in 0 ..< 16 {
                let count = native.need(id)
                guard count > 0 else { break }
                if bytes.count < count { bytes = [UInt8](repeating: 0, count: count) }
                _ = source.render(into: &bytes, count: count)
                guard native.put(id, bytes, count) >= 0 else { break }
            }
            return native.state(id) != LinuxNativeSound.live
        }
        if failed { fail() }
    }

    private func fail() {
        let first = lock.withLock { () -> Bool in
            defer { (running, lost) = (false, true) }
            return !lost && !closed
        }
        if first { audio.announce() }
    }
}
