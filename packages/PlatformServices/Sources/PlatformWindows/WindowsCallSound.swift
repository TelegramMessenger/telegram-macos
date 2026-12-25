import Dispatch
import Foundation
import PlatformServices
#if os(Windows)
import PlatformWindowsAudioNative
#endif

public protocol WindowsCallSoundSource: AnyObject {
    func read() -> [Float]?
    func close()
}

public protocol WindowsCallSoundHost: AnyObject {
    var build: Int { get }
    func open() throws -> WindowsCallSoundSource
}

public final class WindowsCallSound: PlatformCallSound {
    static let sampleRate = 48_000
    static let channels = 2
    private static let firstBuildWithProcessLoopback = 19_041

    private let loopback: WindowsCallLoopback
    private let microphone: WindowsMicrophoneHost?

    public init(host: WindowsCallSoundHost, microphone: WindowsMicrophoneHost?) {
        (loopback, self.microphone) = (WindowsCallLoopback(host), microphone)
    }

    public init(microphone: WindowsMicrophoneHost? = nil) {
        (loopback, self.microphone) = (.ofThisProcess, microphone)
    }

    public var isSupported: Bool { loopback.host.build >= Self.firstBuildWithProcessLoopback }

    public func makeTap(queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        guard isSupported else { throw PlatformCallSoundError.unsupported }
        return WindowsCallTap(WindowsCallListener(loopback: loopback, microphone: microphone.map(WindowsCallVoice.init), queue: queue, includesMicrophone: includesMicrophone, handler: handler))
    }
}

private final class WindowsCallTap: PlatformCallTap {
    let sampleRate = Double(WindowsCallSound.sampleRate)
    private let listener: WindowsCallListener

    init(_ listener: WindowsCallListener) { self.listener = listener }
    deinit { listener.stop() }

    func start() throws { try listener.start() }
    func stop() { listener.stop() }
}

private final class WindowsCallLoopback {
    private final class Member {
        let listener: WindowsCallListener
        var hasStarted = false
        var error: Error?

        init(_ listener: WindowsCallListener) { self.listener = listener }
    }

    #if os(Windows)
    static let ofThisProcess = WindowsCallLoopback(SystemWindowsCallSoundHost())
    #else
    static let ofThisProcess = WindowsCallLoopback(UnavailableWindowsCallSoundHost())
    #endif
    private static let pauses = 0.2 ... 3.2

    let host: WindowsCallSoundHost
    private let condition = NSCondition()
    private var members: [Member] = []
    private var isOpen = false
    private var hasThread = false

    init(_ host: WindowsCallSoundHost) { self.host = host }

    func add(_ listener: WindowsCallListener) throws {
        let member = Member(listener)
        condition.lock()
        defer { condition.unlock() }
        members.append(member)
        member.hasStarted = isOpen
        condition.broadcast()
        if !hasThread {
            hasThread = true
            let thread = Thread { self.listen() }
            thread.name = "org.telegram.PlatformWindows.call-sound"
            thread.qualityOfService = .userInteractive
            thread.start()
        }
        while !member.hasStarted, members.contains(where: { $0 === member }) { condition.wait() }
        if let error = member.error { throw error }
    }

    func remove(_ listener: WindowsCallListener) {
        condition.withLock {
            members.removeAll { $0.listener === listener }
            condition.broadcast()
        }
    }

    private func listen() {
        var pause = Self.pauses.lowerBound
        while isNeeded() {
            do {
                let source = try host.open()
                condition.withLock {
                    isOpen = true
                    members.forEach { $0.hasStarted = true }
                    condition.broadcast()
                }
                while staysOpen(), let sound = source.read() {
                    if !sound.isEmpty { pause = Self.pauses.lowerBound }
                    currentMembers().forEach { $0.listener.send(sound) }
                }
                condition.withLock { isOpen = false }
                currentMembers().forEach { $0.listener.closeMicrophone() }
                source.close()
            } catch {
                condition.withLock {
                    members.filter { !$0.hasStarted }.forEach { $0.error = error }
                    members.removeAll { $0.error != nil }
                    condition.broadcast()
                }
            }
            pauseIfLost(pause)
            pause = min(pause * 2, Self.pauses.upperBound)
        }
    }

    private func isNeeded() -> Bool {
        condition.withLock {
            hasThread = !members.isEmpty
            return hasThread
        }
    }

    private func staysOpen() -> Bool {
        condition.withLock {
            isOpen = !members.isEmpty
            return isOpen
        }
    }

    private func currentMembers() -> [Member] { condition.withLock { members } }

    private func pauseIfLost(_ seconds: Double) {
        let end = Date(timeIntervalSinceNow: seconds)
        condition.lock()
        defer { condition.unlock() }
        while !members.isEmpty, members.allSatisfy(\.hasStarted), condition.wait(until: end) {}
    }
}

private final class WindowsCallListener {
    private enum Phase {
        case idle, running, stopped
    }

    private static let maximumWaitingChunks = 500
    private static let longestUnansweredTime = 0.25
    private static let usedTapError = Int32(bitPattern: 0x8000_000E)

    private let loopback: WindowsCallLoopback
    private let microphone: WindowsCallVoice?
    private let queue: DispatchQueue
    private let includesMicrophone: () -> Bool
    private let handler: ([PlatformCallStream]) -> Void
    private let condition = NSCondition()
    private var phase = Phase.idle
    private var waitingChunks = 0
    private var answeredAt = 0.0
    private var handlerThread: Thread?

    init(loopback: WindowsCallLoopback, microphone: WindowsCallVoice?, queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) {
        (self.loopback, self.microphone, self.queue, self.includesMicrophone, self.handler) = (loopback, microphone, queue, includesMicrophone, handler)
    }

    private var isRunning: Bool { condition.withLock { phase == .running } }

    func start() throws {
        let isFirst: Bool = condition.withLock {
            guard phase == .idle else { return false }
            phase = .running
            return true
        }
        guard isFirst else { throw PlatformCallSoundError.coreAudio("start a call tap that was already used", Self.usedTapError) }
        try loopback.add(self)
        if !isRunning { loopback.remove(self) }
    }

    func stop() {
        condition.lock()
        phase = .stopped
        while let thread = handlerThread, thread !== Thread.current { condition.wait() }
        condition.unlock()
        loopback.remove(self)
        closeMicrophone()
    }

    func closeMicrophone() { microphone?.setWanted(false) }

    func send(_ sound: [Float]) {
        let hasMicrophone = includesMicrophone(), frames = sound.count / WindowsCallSound.channels, now = ProcessInfo.processInfo.systemUptime
        let (hasRoom, voice): (Bool, [Float]?) = condition.withLock {
            guard phase == .running else { return (false, nil) }
            if now - answeredAt > Self.longestUnansweredTime { closeMicrophone() }
            answeredAt = now
            microphone?.setWanted(hasMicrophone)
            guard frames > 0 else { return (false, nil) }
            let voice = microphone?.take(frames)
            guard waitingChunks < Self.maximumWaitingChunks else { return (false, nil) }
            waitingChunks += 1
            return (true, voice)
        }
        if hasRoom { queue.async { self.deliver(sound, voice) } }
    }

    private func deliver(_ sound: [Float], _ voice: [Float]?) {
        let isWanted: Bool = condition.withLock {
            waitingChunks -= 1
            guard phase == .running else { return false }
            handlerThread = Thread.current
            return true
        }
        guard isWanted else { return }
        defer {
            condition.withLock {
                handlerThread = nil
                condition.broadcast()
            }
        }
        let hasMicrophone = includesMicrophone()
        guard isRunning else { return }
        var streams = [PlatformCallStream(samples: sound, channels: WindowsCallSound.channels, isRemote: true)]
        if hasMicrophone, let voice { streams.insert(PlatformCallStream(samples: voice, channels: 1, isRemote: false), at: 0) }
        handler(streams)
    }
}

private final class WindowsCallVoice {
    private static let maximumFramesInAdvance = WindowsCallSound.sampleRate / 10
    private static let framesBeforeOpeningAgain = WindowsCallSound.sampleRate / 2
    private static let sampleRates = 8_000 ... 192_000

    private let host: WindowsMicrophoneHost
    private let queue = DispatchQueue(label: "org.telegram.PlatformWindows.call-microphone", qos: .userInteractive)
    private let lock = NSLock()
    private var isWanted = false
    private var isChanging = false
    private var microphone: WindowsMicrophone?
    private var resampler = AudioResampler(from: WindowsCallSound.sampleRate, to: WindowsCallSound.sampleRate)
    private var waiting: [Float] = []
    private var framesToRest = 0
    private var (mutes, mutesAtOpening) = (0, 0)

    init(_ host: WindowsMicrophoneHost) { self.host = host }

    func setWanted(_ wanted: Bool) {
        lock.withLock {
            if isWanted, !wanted { (mutes, framesToRest) = (mutes + 1, 0) }
            isWanted = wanted
        }
        changeIfNeeded()
    }

    func take(_ frames: Int) -> [Float]? {
        lock.withLock {
            framesToRest = max(0, framesToRest - frames)
            guard microphone != nil, mutes == mutesAtOpening else { return nil }
            let taken = waiting.prefix(frames)
            waiting = Array(waiting.dropFirst(frames).suffix(Self.maximumFramesInAdvance))
            return taken + [Float](repeating: 0, count: frames - taken.count)
        }
    }

    private func changeIfNeeded() {
        let isNeeded: Bool = lock.withLock {
            guard !isChanging, microphone == nil ? isWanted && framesToRest == 0 : mutes != mutesAtOpening else { return false }
            isChanging = true
            return true
        }
        if isNeeded { queue.async { self.change() } }
    }

    private func change() {
        let (current, isWanted, mutes) = lock.withLock { (microphone, self.isWanted, self.mutes) }
        current?.stop()
        let opened = current == nil && isWanted ? open() : nil
        lock.withLock {
            (microphone, waiting, mutesAtOpening, isChanging) = (opened, [], mutes, false)
            if isWanted, current == nil, opened == nil { framesToRest = Self.framesBeforeOpeningAgain }
        }
        changeIfNeeded()
    }

    private func open() -> WindowsMicrophone? {
        guard let opened = try? WindowsMicrophone.start(host, uniqueID: nil, on: queue, { [weak self] in self?.hear($0) }), Self.sampleRates.contains(opened.sampleRate) else { return nil }
        resampler = AudioResampler(from: opened.sampleRate, to: WindowsCallSound.sampleRate)
        return opened
    }

    private func hear(_ event: PlatformMicrophoneEvent) {
        switch event {
        case let .sound(bytes):
            var sound: [SIMD2<Float>] = []
            resampler.write(stride(from: 0, to: bytes.count & ~1, by: 2).map {
                SIMD2(repeating: Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32_768)
            }, into: &sound)
            lock.withLock { waiting = Array((waiting + sound.map(\.x)).suffix(WindowsCallSound.sampleRate)) }
        case .routeChanged: break
        case .lost: lock.withLock { (microphone, framesToRest) = (nil, Self.framesBeforeOpeningAgain) }
        }
    }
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
