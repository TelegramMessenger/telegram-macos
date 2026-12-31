import Foundation
import PlatformServices

public struct LinuxNativeSound {
    public typealias Wants = SoundWants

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
    public let close: (UInt32) -> Void
    public let watch: (UInt32, Wants) -> Int32
    public let unwatch: (UInt32) -> Void

    public init(served: @escaping () -> Bool, open: @escaping (UInt32, UInt32, UInt32, Wants) -> Int32, need: @escaping (UInt32) -> Int, put: @escaping (UInt32, [UInt8], Int) -> Int,
                run: @escaping (UInt32, Bool) -> Void, flush: @escaping (UInt32) -> Void, gain: @escaping (UInt32, Float) -> Void,
                speed: @escaping (UInt32, Double) -> Void, state: @escaping (UInt32) -> Int32,
                close: @escaping (UInt32) -> Void, watch: @escaping (UInt32, Wants) -> Int32, unwatch: @escaping (UInt32) -> Void) {
        self.served = served
        (self.open, self.need, self.put, self.run, self.flush, self.gain, self.speed) = (open, need, put, run, flush, gain, speed)
        (self.state, self.close, self.watch, self.unwatch) = (state, close, watch, unwatch)
    }
}

public final class LinuxAudio: DesktopAudio {
    private let native: LinuxNativeSound

    public init(native: LinuxNativeSound) {
        self.native = native
        super.init(watch: SoundListeners.watch({ native.watch($0, $1) == LinuxNativeSound.live }, native.unwatch),
                   connect: { DispatchQueue.global().async(execute: $0) })
    }

    @discardableResult
    public static func install(_ native: LinuxNativeSound) -> Bool {
        Platform.installAudio(LinuxAudio(native: native))
    }

    public override func device(for format: PlatformPCMFormat) -> DesktopSoundDevice? { native.served() ? LinuxSoundDevice(native, format) : nil }
}

private final class LinuxSoundDevice: DesktopSoundDevice {
    private let native: LinuxNativeSound
    private let format: PlatformPCMFormat
    private let lock = NSLock()
    private var opened: UInt32?

    init(_ native: LinuxNativeSound, _ format: PlatformPCMFormat) { (self.native, self.format) = (native, format) }

    private var id: UInt32? { lock.withLock { opened } }
    var isLive: Bool { id.map(native.state) == LinuxNativeSound.live }

    func open(_ wants: @escaping () -> Bool) -> Bool {
        let id = SoundListeners.register { _ = wants() }
        guard native.open(id, UInt32(format.sampleRate), UInt32(format.channels), SoundListeners.call) == LinuxNativeSound.live else {
            SoundListeners.unregister(id)
            return false
        }
        lock.withLock { opened = id }
        return true
    }

    func run(_ source: PlatformPCMSource) -> Bool {
        fill(from: source)
        id.map { native.run($0, true) }
        return isLive
    }

    func fill(from source: PlatformPCMSource) {
        guard let id else { return }
        for _ in 0 ..< 16 {
            let count = native.need(id)
            guard count > 0 else { return }
            var bytes = [UInt8](repeating: 0, count: count)
            _ = source.render(into: &bytes, count: count)
            guard native.put(id, bytes, count) >= 0 else { return }
        }
    }

    func interrupt() {}
    func pause() { id.map { native.run($0, false) } }

    func reset(_ reposition: () -> Void) {
        id.map(native.flush)
        reposition()
    }

    func setSpeed(_ speed: Double) { id.map { native.speed($0, speed) } }
    func setVolume(_ gain: Float) { id.map { native.gain($0, gain) } }

    func close() {
        let closing: UInt32? = lock.withLock {
            defer { opened = nil }
            return opened
        }
        guard let closing else { return }
        native.close(closing)
        SoundListeners.unregister(closing)
    }
}
