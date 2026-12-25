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

public final class WindowsAudio: PlatformAudio {
    private let host: WindowsAudioHost
    private let pumpQueue: DispatchQueue?

    public init(host: WindowsAudioHost) {
        self.host = host
        self.pumpQueue = nil
    }

    init(host: WindowsAudioHost, pumpQueue: DispatchQueue?) {
        self.host = host
        self.pumpQueue = pumpQueue
    }

    public convenience init() {
        #if os(Windows)
        self.init(host: SystemWindowsAudioHost())
        #else
        self.init(host: UnavailableWindowsAudioHost())
        #endif
    }

    public func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
        guard format.sampleRate > 0, (1 ... 2).contains(format.channels) else { return nil }
        guard let device = host.openOutput(format) else { return nil }
        return WindowsPCMOutput(format: format, speed: speed, gain: gain, source: source, device: device, pumpQueue: pumpQueue)
    }

    public func makeOutputClock() -> PlatformMediaClock {
        PortableMediaClock(now: host.monotonicTime)
    }

    public func makeHostClock() -> PlatformMediaClock {
        PortableMediaClock(now: host.monotonicTime)
    }

    public func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? {
        guard let source = host.defaultOutputSource else { return nil }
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

public final class WindowsPCMOutput: PlatformPCMOutput {
    private enum Phase {
        case stopped
        case running
        case closed
    }

    private final class PumpState {
        let format: PlatformPCMFormat
        let source: PlatformPCMSource
        let device: WindowsAudioOutputDevice
        let processor: WindowsPCMProcessor
        let pumpQueue: DispatchQueue
        let condition = NSCondition()

        var phase = Phase.stopped
        var starting = false
        var pumpActive = false
        var pumpThread: Thread?
        var deviceClosed = false
        var currentSpeed: Double
        var currentGain: Float

        init(format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource, device: WindowsAudioOutputDevice, pumpQueue: DispatchQueue?) {
            self.format = format
            self.source = source
            self.device = device
            self.pumpQueue = pumpQueue ?? DispatchQueue(label: "org.telegram.PlatformWindows.audio-output", qos: .userInteractive)
            processor = WindowsPCMProcessor(format: format)
            currentSpeed = WindowsPCMProcessor.sanitizeSpeed(speed)
            currentGain = WindowsPCMProcessor.sanitizeGain(gain)
        }

        var isRunning: Bool {
            condition.lock()
            defer { condition.unlock() }
            return phase == .running
        }

        func start() -> Bool {
            condition.lock()
            while (starting || (pumpActive && phase != .running)) && pumpThread !== Thread.current {
                condition.wait()
            }
            guard phase != .closed else {
                condition.unlock()
                return false
            }
            if phase == .running {
                condition.unlock()
                return true
            }
            starting = true
            condition.unlock()

            let ready = device.prepareToStart()

            condition.lock()
            starting = false
            guard ready, phase != .closed else {
                condition.broadcast()
                condition.unlock()
                return false
            }
            phase = .running
            pumpActive = true
            condition.broadcast()
            condition.unlock()

            pumpQueue.async { [self] in
                self.runPump()
            }
            return true
        }

        func stop() {
            _ = pauseAndWait()
        }

        func close() {
            condition.lock()
            let wasClosed = phase == .closed
            phase = .closed
            condition.unlock()

            if !wasClosed {
                device.interrupt()
            }

            waitForPumpExit()

            condition.lock()
            let shouldClose = !deviceClosed && pumpThread !== Thread.current
            if shouldClose {
                deviceClosed = true
            }
            condition.unlock()

            if shouldClose {
                device.close()
            }
        }

        func setSpeed(_ speed: Double) {
            let sanitized = WindowsPCMProcessor.sanitizeSpeed(speed)
            condition.lock()
            currentSpeed = sanitized
            condition.unlock()
        }

        func setVolume(_ gain: Float) {
            let sanitized = WindowsPCMProcessor.sanitizeGain(gain)
            condition.lock()
            currentGain = sanitized
            condition.unlock()
        }

        func reset(_ reposition: () -> Void) {
            let wasRunning = pauseAndWait()
            processor.reset()
            reposition()
            if wasRunning {
                _ = start()
            }
        }

        private func pauseAndWait() -> Bool {
            condition.lock()
            let wasRunning = phase == .running
            if wasRunning {
                phase = .stopped
            }
            condition.unlock()

            if wasRunning {
                device.interrupt()
            }
            waitForPumpExit()
            return wasRunning
        }

        private func waitForPumpExit() {
            condition.lock()
            while (starting || pumpActive) && pumpThread !== Thread.current {
                condition.wait()
            }
            condition.unlock()
        }

        private func runPump() {
            condition.lock()
            pumpThread = Thread.current
            condition.unlock()

            defer {
                var closeAfterExit = false
                condition.lock()
                pumpThread = nil
                pumpActive = false
                if phase == .closed && !deviceClosed {
                    deviceClosed = true
                    closeAfterExit = true
                }
                condition.broadcast()
                condition.unlock()
                if closeAfterExit {
                    device.close()
                }
            }

            let chunkFrames = max(1, device.bufferFrames)
            let chunkBytes = chunkFrames * format.bytesPerFrame
            var buffer = [UInt8](repeating: 0, count: chunkBytes)

            while true {
                condition.lock()
                let active = phase == .running
                let speed = currentSpeed
                let gain = currentGain
                condition.unlock()
                guard active else { break }

                processor.render(into: &buffer, count: chunkBytes, speed: speed, gain: gain, source: source)

                condition.lock()
                let stillRunning = phase == .running
                condition.unlock()
                guard stillRunning else { break }

                if !device.write(buffer, count: chunkBytes) {
                    condition.lock()
                    if phase == .running {
                        phase = .stopped
                    }
                    condition.unlock()
                    break
                }
            }
        }
    }

    private let state: PumpState

    init(format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource, device: WindowsAudioOutputDevice, pumpQueue: DispatchQueue? = nil) {
        state = PumpState(format: format, speed: speed, gain: gain, source: source, device: device, pumpQueue: pumpQueue)
    }

    deinit {
        state.close()
    }

    public var isRunning: Bool { state.isRunning }
    public func start() -> Bool { state.start() }
    public func stop() { state.stop() }
    public func close() { state.close() }
    public func setSpeed(_ speed: Double) { state.setSpeed(speed) }
    public func setVolume(_ gain: Float) { state.setVolume(gain) }
    public func reset(_ reposition: () -> Void) { state.reset(reposition) }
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
