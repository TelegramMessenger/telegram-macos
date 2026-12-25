import Dispatch
import Foundation
import PlatformServices
#if os(Windows)
import PlatformWindowsAudioNative
#endif

public protocol WindowsCallSoundSource: DesktopCallSoundSource {}

public protocol WindowsCallSoundHost: AnyObject {
    var build: Int { get }
    func open() throws -> WindowsCallSoundSource
}

public final class WindowsCallSound: PlatformCallSound {
    static let sampleRate = DesktopCallSound.sampleRate
    static let channels = DesktopCallSound.channels
    private static let firstBuildWithProcessLoopback = 19_041
    private static let ofThisProcess = makeSound(host: defaultHost)

    private let sound: DesktopCallSound
    private let microphone: WindowsMicrophoneHost?

    public init(host: WindowsCallSoundHost, microphone: WindowsMicrophoneHost?) {
        sound = Self.makeSound(host: host)
        self.microphone = microphone
    }

    public init(microphone: WindowsMicrophoneHost? = nil) {
        sound = Self.ofThisProcess
        self.microphone = microphone
    }

    public var isSupported: Bool { sound.isSupported }

    public func makeTap(queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        try sound.makeTap(openMicrophone: microphone.map { host in
            { queue, sampleRates, handler in
                guard let opened = try? WindowsMicrophone.start(host, uniqueID: nil, on: queue, handler) else { return nil }
                guard sampleRates.contains(opened.sampleRate) else {
                    opened.stop()
                    return nil
                }
                return (opened.sampleRate, opened.stop)
            }
        }, queue: queue, includesMicrophone: includesMicrophone, handler: handler)
    }

    private static func makeSound(host: WindowsCallSoundHost) -> DesktopCallSound {
        DesktopCallSound(name: "org.telegram.PlatformWindows", usedTapError: Int32(bitPattern: 0x8000_000E), isSupported: { host.build >= firstBuildWithProcessLoopback }, open: { try host.open() })
    }

    #if os(Windows)
    private static let defaultHost: WindowsCallSoundHost = SystemWindowsCallSoundHost()
    #else
    private static let defaultHost: WindowsCallSoundHost = UnavailableWindowsCallSoundHost()
    #endif
}

#if os(Windows)
private final class SystemWindowsCallSoundHost: WindowsCallSoundHost {
    var build: Int { ProcessInfo.processInfo.operatingSystemVersion.patchVersion }

    func open() throws -> WindowsCallSoundSource {
        var error: Int32 = 0
        guard let sound = platform_windows_call_sound_open(&error) else { throw PlatformCallSoundError.coreAudio("listen to the sound of this app", error) }
        return SystemWindowsCallSoundSource(sound)
    }
}

private final class SystemWindowsCallSoundSource: WindowsCallSoundSource {
    private static let waitMilliseconds: Int32 = 100
    private var samples = [Float](repeating: 0, count: WindowsCallSound.sampleRate / 10 * WindowsCallSound.channels)
    private var sound: OpaquePointer?

    init(_ sound: OpaquePointer) { self.sound = sound }

    func read() -> [Float]? {
        let frames = platform_windows_call_sound_read(sound, &samples, Int32(samples.count), Self.waitMilliseconds)
        return frames < 0 ? nil : Array(samples.prefix(Int(frames) * WindowsCallSound.channels))
    }

    func close() {
        platform_windows_call_sound_close(sound)
        sound = nil
    }
}
#else
private final class UnavailableWindowsCallSoundHost: WindowsCallSoundHost {
    let build = 0
    func open() throws -> WindowsCallSoundSource { throw PlatformCallSoundError.unsupported }
}
#endif
