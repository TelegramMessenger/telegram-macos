import Dispatch
import Foundation
import PlatformServices
import TelegramRust

public protocol WindowsNativeSound: AnyObject {
    func open(_ rate: Int, _ channels: Int) -> UInt32
    func prepare(_ stream: UInt32) -> Bool
    func need(_ stream: UInt32, _ speed: Double, _ gain: Float) -> Int
    func write(_ stream: UInt32, _ bytes: [UInt8], _ count: Int) -> Bool
    func reset(_ stream: UInt32)
    func interrupt(_ stream: UInt32)
    func close(_ stream: UInt32)
    func watch(_ id: UInt32, _ changed: SoundWants) -> Bool
    func unwatch(_ id: UInt32)
}

public final class WindowsAudio: DesktopAudio {
    private let native: WindowsNativeSound
    private let queue: DispatchQueue?

    public init(native: WindowsNativeSound, pumpQueue: DispatchQueue? = nil, now: @escaping () -> Double = { PlatformClock.now }) {
        (self.native, queue) = (native, pumpQueue)
        super.init(now: now, watch: SoundListeners.watch(native.watch, native.unwatch))
    }

    public convenience init() { self.init(native: SystemWindowsSound()) }

    public override func device(for format: PlatformPCMFormat) -> DesktopSoundDevice? {
        let stream = native.open(format.sampleRate, format.channels)
        guard stream != 0 else { return nil }
        return WindowsSoundDevice(native, stream, queue ?? DispatchQueue(label: "org.telegram.PlatformWindows.audio-output", qos: .userInteractive))
    }
}

private final class WindowsSoundDevice: DesktopSoundDevice {
    private let native: WindowsNativeSound
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var stream: UInt32
    private var input: [UInt8] = []
    private var wants: () -> Bool = { false }
    private var round = 0
    private var isWanted = false
    private var hasFailed = false
    private var speed = 1.0
    private var gain: Float = 1

    init(_ native: WindowsNativeSound, _ stream: UInt32, _ queue: DispatchQueue) {
        (self.native, self.stream, self.queue) = (native, stream, queue)
    }

    deinit { close() }

    private var id: UInt32 { lock.withLock { stream } }
    var isLive: Bool { lock.withLock { !hasFailed } }

    func open(_ wants: @escaping () -> Bool) -> Bool {
        self.wants = wants
        return true
    }

    func run(_ source: PlatformPCMSource) -> Bool { restart() }

    private func restart() -> Bool {
        guard native.prepare(id) else { return false }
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
        let (stream, started, speed, gain) = lock.withLock { (self.stream, round, self.speed, self.gain) }
        let count = native.need(stream, speed, gain)
        if count > 0 {
            if input.count < count { input = [UInt8](repeating: 0, count: count) }
            _ = source.render(into: &input, count: count)
        }
        guard lock.withLock({ round == started }), !native.write(stream, input, count) else { return }
        lock.withLock { if round == started { hasFailed = true } }
    }

    func interrupt() {
        lock.withLock { round += 1 }
        native.interrupt(id)
    }

    func pause() { lock.withLock { isWanted = false } }

    func reset(_ reposition: () -> Void) {
        native.reset(id)
        reposition()
        if lock.withLock({ isWanted }), !restart() { lock.withLock { hasFailed = true } }
    }

    func setSpeed(_ speed: Double) { lock.withLock { self.speed = speed } }
    func setVolume(_ gain: Float) { lock.withLock { self.gain = gain } }

    func close() {
        let closing: UInt32 = lock.withLock {
            defer { stream = 0 }
            return stream
        }
        if closing != 0 { native.close(closing) }
    }
}

private final class SystemWindowsSound: WindowsNativeSound {
    func open(_ rate: Int, _ channels: Int) -> UInt32 { telegram_windows_sound_open(UInt32(rate), UInt32(channels)) }
    func prepare(_ stream: UInt32) -> Bool { telegram_windows_sound_prepare(stream) }
    func need(_ stream: UInt32, _ speed: Double, _ gain: Float) -> Int { telegram_windows_sound_need(stream, speed, gain) }

    func write(_ stream: UInt32, _ bytes: [UInt8], _ count: Int) -> Bool {
        var none: [UInt8] = []
        return telegram_windows_sound_write(UInt64(stream), bytes, count, &none, 0) == TELEGRAM_RUST_DONE
    }

    func reset(_ stream: UInt32) { telegram_windows_sound_reset(stream) }
    func interrupt(_ stream: UInt32) { telegram_windows_sound_interrupt(stream) }
    func close(_ stream: UInt32) { telegram_windows_sound_close(stream) }
    func watch(_ id: UInt32, _ changed: SoundWants) -> Bool { telegram_windows_sound_watch(id, changed) }
    func unwatch(_ id: UInt32) { telegram_windows_sound_unwatch(id) }
}
