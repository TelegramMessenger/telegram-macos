import Dispatch
import Foundation
import PlatformServices

public protocol LinuxCallSoundSource: DesktopCallSoundSource {}

public protocol LinuxCallSoundHost: AnyObject {
    var isServed: Bool { get }
    func open() throws -> LinuxCallSoundSource
}

public struct LinuxNativeCallSound {
    public let served: () -> Bool
    public let open: (UInt32) -> Int32
    public let read: (UInt32, inout [Float], UInt32) -> Int
    public let close: (UInt32) -> Void

    public init(served: @escaping () -> Bool, open: @escaping (UInt32) -> Int32, read: @escaping (UInt32, inout [Float], UInt32) -> Int, close: @escaping (UInt32) -> Void) {
        (self.served, self.open, self.read, self.close) = (served, open, read, close)
    }
}

public final class LinuxNativeCallSoundHost: LinuxCallSoundHost {
    private static let lock = NSLock()
    private static var last: UInt32 = 0
    private let native: LinuxNativeCallSound

    public init(native: LinuxNativeCallSound) { self.native = native }

    public var isServed: Bool { native.served() }

    public func open() throws -> LinuxCallSoundSource {
        let id: UInt32 = Self.lock.withLock {
            Self.last &+= 1
            if Self.last == 0 { Self.last = 1 }
            return Self.last
        }
        let status = native.open(id)
        guard status == 0 else {
            native.close(id)
            throw PlatformCallSoundError.coreAudio("listen to the sound of this app", status)
        }
        return LinuxNativeCallSoundSource(id: id, native: native)
    }
}

private final class LinuxNativeCallSoundSource: LinuxCallSoundSource {
    private static let waitMilliseconds: UInt32 = 100
    private let id: UInt32
    private let native: LinuxNativeCallSound
    private let lock = NSLock()
    private var samples = [Float](repeating: 0, count: LinuxCallSound.sampleRate / 10 * LinuxCallSound.channels)
    private var isClosed = false

    init(id: UInt32, native: LinuxNativeCallSound) {
        (self.id, self.native) = (id, native)
    }

    deinit { close() }

    func read() -> [Float]? {
        guard !lock.withLock({ isClosed }) else { return nil }
        let frames = native.read(id, &samples, Self.waitMilliseconds)
        guard frames >= 0 else { return nil }
        let count = min(frames * LinuxCallSound.channels, samples.count)
        return count > 0 ? Array(samples.prefix(count)) : []
    }

    func close() {
        let shouldClose: Bool = lock.withLock {
            guard !isClosed else { return false }
            isClosed = true
            return true
        }
        if shouldClose { native.close(id) }
    }
}

public final class LinuxCallSound: PlatformCallSound {
    public static let sampleRate = DesktopCallSound.sampleRate
    public static let channels = DesktopCallSound.channels

    private let sound: DesktopCallSound
    private let microphone: LinuxMicrophoneBus?

    public init(host: LinuxCallSoundHost, microphone: LinuxMicrophoneBus? = LinuxCaptureDevices.hostMicrophone) {
        sound = DesktopCallSound(name: "org.telegram.PlatformLinux", usedTapError: 22, isSupported: { host.isServed }, open: { try host.open() })
        self.microphone = microphone
    }

    public convenience init(native: LinuxNativeCallSound, microphone: LinuxMicrophoneBus? = LinuxCaptureDevices.hostMicrophone) {
        self.init(host: LinuxNativeCallSoundHost(native: native), microphone: microphone)
    }

    public var isSupported: Bool { sound.isSupported }

    public func makeTap(queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        try sound.makeTap(openMicrophone: microphone.map { bus in
            { queue, sampleRates, handler in
                let rate = bus.sampleRate
                guard sampleRates.contains(rate), let observation = try? bus.record(device: nil, { event in queue.async { handler(event) } }) else { return nil }
                return (rate, observation.cancel)
            }
        }, queue: queue, includesMicrophone: includesMicrophone, handler: handler)
    }
}
