import Dispatch
import Foundation
import PlatformServices
#if os(Windows)
import PlatformWindowsAudioNative
#endif

public protocol WindowsAudioOutputDevice: AnyObject {
    var bufferFrames: Int { get }
    func prepareToStart() -> Bool
    func write(_ bytes: [UInt8], count: Int) -> Bool
    func interrupt()
    func close()
}

public protocol WindowsAudioDefaultSource: AnyObject {
    func defaultOutputIdentifier() -> String?
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation?
}

public protocol WindowsAudioHost: AnyObject {
    func openOutput(_ format: PlatformPCMFormat) -> WindowsAudioOutputDevice?
    func monotonicTime() -> Double
    var defaultOutputSource: WindowsAudioDefaultSource? { get }
}

public final class WindowsAudio: DesktopAudio {
    private let host: WindowsAudioHost
    private let queue: DispatchQueue?

    public convenience init(host: WindowsAudioHost) { self.init(host: host, pumpQueue: nil) }

    init(host: WindowsAudioHost, pumpQueue: DispatchQueue?) {
        (self.host, queue) = (host, pumpQueue)
        super.init(now: host.monotonicTime, watch: { changed in host.defaultOutputSource.flatMap { WindowsAudio.watch($0, changed) } })
    }

    public convenience init() {
        #if os(Windows)
        self.init(host: SystemWindowsAudioHost())
        #else
        self.init(host: UnavailableWindowsAudioHost())
        #endif
    }

    public override func device(for format: PlatformPCMFormat) -> DesktopSoundDevice? {
        host.openOutput(format).map { WindowsSoundDevice($0, format, queue ?? DispatchQueue(label: "org.telegram.PlatformWindows.audio-output", qos: .userInteractive)) }
    }

    private static func watch(_ source: WindowsAudioDefaultSource, _ changed: @escaping () -> Void) -> PlatformObservation? {
        let lock = NSLock()
        var currentID = source.defaultOutputIdentifier()
        var active = true
        let raw = source.observeChanges {
            let nextID = source.defaultOutputIdentifier()
            let shouldNotify: Bool = lock.withLock {
                guard active, nextID != currentID else { return false }
                currentID = nextID
                return true
            }
            if shouldNotify { changed() }
        }
        guard let raw else { return nil }
        return PlatformBlockObservation {
            lock.withLock { active = false }
            raw.cancel()
        }
    }
}

private final class WindowsSoundDevice: DesktopSoundDevice {
    private let device: WindowsAudioOutputDevice
    private let bytes: Int
    private let processor: WindowsPCMProcessor
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var wants: () -> Bool = { false }
    private var round = 0
    private var isWanted = false
    private var hasFailed = false
    private var speed = 1.0
    private var gain: Float = 1

    init(_ device: WindowsAudioOutputDevice, _ format: PlatformPCMFormat, _ queue: DispatchQueue) {
        (self.device, bytes, processor, self.queue) = (device, max(1, device.bufferFrames) * format.bytesPerFrame, WindowsPCMProcessor(format: format), queue)
    }

    var isLive: Bool { lock.withLock { !hasFailed } }

    func open(_ wants: @escaping () -> Bool) -> Bool {
        self.wants = wants
        return true
    }

    func run(_ source: PlatformPCMSource) -> Bool { restart() }

    private func restart() -> Bool {
        guard device.prepareToStart() else { return false }
        let started: Int = lock.withLock {
            isWanted = true
            round += 1
            return round
        }
        queue.async { [self] in
            while lock.withLock({ round == started }), wants() {}
        }
        return true
    }

    func fill(from source: PlatformPCMSource) {
        let (started, speed, gain) = lock.withLock { (round, self.speed, self.gain) }
        var buffer = [UInt8](repeating: 0, count: bytes)
        processor.render(into: &buffer, count: bytes, speed: speed, gain: gain, source: source)
        guard lock.withLock({ round == started }), !device.write(buffer, count: bytes) else { return }
        lock.withLock { if round == started { hasFailed = true } }
    }

    func interrupt() {
        lock.withLock { round += 1 }
        device.interrupt()
    }

    func pause() { lock.withLock { isWanted = false } }

    func reset(_ reposition: () -> Void) {
        processor.reset()
        reposition()
        if lock.withLock({ isWanted }), !restart() { lock.withLock { hasFailed = true } }
    }

    func setSpeed(_ speed: Double) { lock.withLock { self.speed = speed } }
    func setVolume(_ gain: Float) { lock.withLock { self.gain = gain } }
    func close() { device.close() }
}

private final class UnavailableWindowsAudioHost: WindowsAudioHost {
    func openOutput(_ format: PlatformPCMFormat) -> WindowsAudioOutputDevice? { nil }
    func monotonicTime() -> Double { ProcessInfo.processInfo.systemUptime }
    var defaultOutputSource: WindowsAudioDefaultSource? { nil }
}

#if os(Windows)
private final class SystemWindowsAudioHost: WindowsAudioHost {
    private let defaultSource = SystemWindowsAudioDefaultSource()

    func openOutput(_ format: PlatformPCMFormat) -> WindowsAudioOutputDevice? {
        SystemWindowsWaveOutDevice(format: format)
    }

    func monotonicTime() -> Double {
        let value = platform_windows_audio_monotonic_time()
        return value >= 0 ? value : ProcessInfo.processInfo.systemUptime
    }

    var defaultOutputSource: WindowsAudioDefaultSource? { defaultSource }
}

private final class SystemWindowsWaveOutDevice: WindowsAudioOutputDevice {
    let bufferFrames: Int
    private let lock = NSLock()
    private var stream: OpaquePointer?

    init?(format: PlatformPCMFormat) {
        let frames = max(256, format.sampleRate / 50)
        guard let opened = platform_windows_audio_open(Int32(format.sampleRate), Int32(format.channels), Int32(frames)) else {
            return nil
        }
        bufferFrames = frames
        stream = opened
    }

    deinit {
        close()
    }

    func prepareToStart() -> Bool {
        guard let stream = lock.withLock({ self.stream }) else { return false }
        return platform_windows_audio_prepare(stream) != 0
    }

    func write(_ bytes: [UInt8], count: Int) -> Bool {
        guard let stream = lock.withLock({ self.stream }) else { return false }
        return platform_windows_audio_write(stream, bytes, Int32(min(count, bytes.count))) != 0
    }

    func interrupt() {
        lock.lock()
        if let stream {
            platform_windows_audio_interrupt(stream)
        }
        lock.unlock()
    }

    func close() {
        let closing = lock.withLock { () -> OpaquePointer? in
            defer { stream = nil }
            return stream
        }
        if let closing {
            platform_windows_audio_close(closing)
        }
    }
}

private final class SystemWindowsAudioDefaultSource: WindowsAudioDefaultSource {
    private final class WatchRunner {
        private let lock = NSLock()
        private var watch: OpaquePointer?

        init(watch: OpaquePointer) {
            self.watch = watch
        }

        func run(_ handler: @escaping () -> Void) {
            while let current = lock.withLock({ watch }), platform_windows_audio_watch_wait(current) != 0 {
                handler()
            }
            let closing = lock.withLock { () -> OpaquePointer? in
                defer { watch = nil }
                return watch
            }
            if let closing {
                platform_windows_audio_watch_close(closing)
            }
        }

        func cancel() {
            lock.lock()
            if let current = watch {
                platform_windows_audio_watch_cancel(current)
            }
            lock.unlock()
        }
    }

    func defaultOutputIdentifier() -> String? {
        var units = [UInt16](repeating: 0, count: 2048)
        let count = platform_windows_audio_default_id(&units, Int32(units.count))
        guard count > 0 else { return nil }
        return String(decoding: units.prefix(Int(count)), as: UTF16.self)
    }

    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation? {
        guard let watch = platform_windows_audio_watch_open() else { return nil }
        let runner = WatchRunner(watch: watch)
        DispatchQueue.global(qos: .utility).async {
            runner.run(handler)
        }
        return PlatformBlockObservation {
            runner.cancel()
        }
    }
}
#endif
