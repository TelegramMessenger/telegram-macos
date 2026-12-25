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

public final class LinuxAudio: DesktopAudio {
    private static let registry = NSLock()
    private static var last: UInt32 = 0
    private static var listeners: [UInt32: () -> Void] = [:]

    static let call: LinuxNativeSound.Wants = { id in LinuxAudio.registry.withLock { LinuxAudio.listeners[id] }?() }

    static func register(_ listener: @escaping () -> Void) -> UInt32 {
        registry.withLock {
            last += 1
            listeners[last] = listener
            return last
        }
    }

    static func unregister(_ id: UInt32) { registry.withLock { listeners[id] = nil } }

    private let native: LinuxNativeSound

    public init(native: LinuxNativeSound) {
        self.native = native
        super.init(watch: { changed in
            let id = LinuxAudio.register(changed)
            guard native.watch(id, LinuxAudio.call) == LinuxNativeSound.live else {
                LinuxAudio.unregister(id)
                return nil
            }
            return PlatformBlockObservation {
                native.unwatch(id)
                LinuxAudio.unregister(id)
            }
        }, connect: { DispatchQueue.global().async(execute: $0) })
    }

    @discardableResult
    public static func install(_ native: LinuxNativeSound) -> Bool {
        Platform.installAudio(LinuxAudio(native: native))
    }

    public override func device(for format: PlatformPCMFormat) -> DesktopSoundDevice? { native.served() ? LinuxSoundDevice(native, format) : nil }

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
        let id = LinuxAudio.register { _ = wants() }
        guard native.open(id, UInt32(format.sampleRate), UInt32(format.channels), LinuxAudio.call) == LinuxNativeSound.live else {
            LinuxAudio.unregister(id)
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
        LinuxAudio.unregister(closing)
    }
}
