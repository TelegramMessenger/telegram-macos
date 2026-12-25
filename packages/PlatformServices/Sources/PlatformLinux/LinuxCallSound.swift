import Dispatch
import Foundation
import PlatformServices

public protocol LinuxCallSoundSource: AnyObject {
    func read() -> [Float]?
    func close()
}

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
    public static let sampleRate = 48_000
    public static let channels = 2

    private let loopback: LinuxCallLoopback
    private let microphone: LinuxMicrophoneBus?

    public init(host: LinuxCallSoundHost, microphone: LinuxMicrophoneBus? = LinuxCaptureDevices.hostMicrophone) {
        (loopback, self.microphone) = (LinuxCallLoopback(host), microphone)
    }

    public convenience init(native: LinuxNativeCallSound, microphone: LinuxMicrophoneBus? = LinuxCaptureDevices.hostMicrophone) {
        self.init(host: LinuxNativeCallSoundHost(native: native), microphone: microphone)
    }

    public var isSupported: Bool { loopback.host.isServed }

    public func makeTap(queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        guard isSupported else { throw PlatformCallSoundError.unsupported }
        return LinuxCallTap(LinuxCallListener(loopback: loopback, microphone: microphone.map(LinuxCallVoice.init), queue: queue, includesMicrophone: includesMicrophone, handler: handler))
    }
}

private final class LinuxCallTap: PlatformCallTap {
    let sampleRate = Double(LinuxCallSound.sampleRate)
    private let listener: LinuxCallListener

    init(_ listener: LinuxCallListener) { self.listener = listener }
    deinit { listener.stop() }

    func start() throws { try listener.start() }
    func stop() { listener.stop() }
}

private final class LinuxCallLoopback {
    private final class Member {
        let listener: LinuxCallListener
        var hasStarted = false
        var error: Error?

        init(_ listener: LinuxCallListener) { self.listener = listener }
    }

    private static let pauses = 0.2 ... 3.2

    let host: LinuxCallSoundHost
    private let condition = NSCondition()
    private var members: [Member] = []
    private var isOpen = false
    private var hasThread = false

    init(_ host: LinuxCallSoundHost) { self.host = host }

    func add(_ listener: LinuxCallListener) throws {
        let member = Member(listener)
        condition.lock()
        defer { condition.unlock() }
        members.append(member)
        member.hasStarted = isOpen
        condition.broadcast()
        if !hasThread {
            hasThread = true
            let thread = Thread { self.listen() }
            thread.name = "org.telegram.PlatformLinux.call-sound"
            thread.qualityOfService = .userInteractive
            thread.start()
        }
        while !member.hasStarted, members.contains(where: { $0 === member }) { condition.wait() }
        if let error = member.error { throw error }
    }

    func remove(_ listener: LinuxCallListener) {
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

private final class LinuxCallListener {
    private enum Phase {
        case idle, running, stopped
    }

    private static let maximumWaitingChunks = 500
    private static let longestUnansweredTime = 0.25
    private static let usedTapError: Int32 = 22

    private let loopback: LinuxCallLoopback
    private let microphone: LinuxCallVoice?
    private let queue: DispatchQueue
    private let includesMicrophone: () -> Bool
    private let handler: ([PlatformCallStream]) -> Void
    private let condition = NSCondition()
    private var phase = Phase.idle
    private var waitingChunks = 0
    private var answeredAt = 0.0
    private var handlerThread: Thread?

    init(loopback: LinuxCallLoopback, microphone: LinuxCallVoice?, queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) {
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
        let hasMicrophone = includesMicrophone(), frames = sound.count / LinuxCallSound.channels, now = ProcessInfo.processInfo.systemUptime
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
        guard hasRoom else { return }
        let sampleCount = frames * LinuxCallSound.channels
        let cleaned = clean(sound, count: sampleCount)
        queue.async { self.deliver(cleaned, voice) }
    }

    private func clean(_ sound: [Float], count: Int) -> [Float] {
        let needsTrim = sound.count != count
        let prefix = needsTrim ? Array(sound.prefix(count)) : sound
        guard prefix.contains(where: { !$0.isFinite }) else { return prefix }
        return prefix.map { $0.isFinite ? $0 : 0 }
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
        var streams = [PlatformCallStream(samples: sound, channels: LinuxCallSound.channels, isRemote: true)]
        if hasMicrophone, let voice { streams.insert(PlatformCallStream(samples: voice, channels: 1, isRemote: false), at: 0) }
        handler(streams)
    }
}

private final class LinuxCallVoice {
    private static let maximumFramesInAdvance = LinuxCallSound.sampleRate / 10
    private static let framesBeforeOpeningAgain = LinuxCallSound.sampleRate / 2
    private static let sampleRates = 8_000 ... 192_000

    private let bus: LinuxMicrophoneBus
    private let queue = DispatchQueue(label: "org.telegram.PlatformLinux.call-microphone", qos: .userInteractive)
    private let lock = NSLock()
    private var isWanted = false
    private var isChanging = false
    private var recording: PlatformObservation?
    private var activeToken: UInt64 = 0
    private var nextToken: UInt64 = 0
    private var resampler = AudioResampler(from: LinuxCallSound.sampleRate, to: LinuxCallSound.sampleRate)
    private var waiting: [Float] = []
    private var framesToRest = 0
    private var (mutes, mutesAtOpening) = (0, 0)

    init(_ bus: LinuxMicrophoneBus) { self.bus = bus }

    func setWanted(_ wanted: Bool) {
        lock.withLock {
            if isWanted, !wanted {
                mutes += 1
                framesToRest = 0
                activeToken = 0
                waiting = []
            }
            isWanted = wanted
        }
        changeIfNeeded()
    }

    func take(_ frames: Int) -> [Float]? {
        lock.withLock {
            framesToRest = max(0, framesToRest - frames)
            guard recording != nil, activeToken != 0, mutes == mutesAtOpening else { return nil }
            let taken = waiting.prefix(frames)
            waiting = Array(waiting.dropFirst(frames).suffix(Self.maximumFramesInAdvance))
            return taken + [Float](repeating: 0, count: frames - taken.count)
        }
    }

    private func changeIfNeeded() {
        let isNeeded: Bool = lock.withLock {
            guard !isChanging, recording == nil ? isWanted && framesToRest == 0 : mutes != mutesAtOpening else { return false }
            isChanging = true
            return true
        }
        if isNeeded { queue.async { self.change() } }
    }

    private func change() {
        let (current, isWanted, openingMutes, token): (PlatformObservation?, Bool, Int, UInt64) = lock.withLock {
            nextToken &+= 1
            if nextToken == 0 { nextToken = 1 }
            let old = recording
            (recording, activeToken, waiting) = (nil, 0, [])
            return (old, self.isWanted, self.mutes, nextToken)
        }
        current?.cancel()
        var opened: PlatformObservation?
        if current == nil, isWanted {
            opened = open(token: token)
        }
        var stale: PlatformObservation?
        lock.withLock {
            if let opened, self.isWanted, self.mutes == openingMutes {
                (recording, activeToken, waiting, mutesAtOpening, isChanging) = (opened, token, [], openingMutes, false)
            } else {
                stale = opened
                (recording, activeToken, waiting, mutesAtOpening, isChanging) = (nil, 0, [], openingMutes, false)
                if self.isWanted, current == nil, opened == nil { framesToRest = Self.framesBeforeOpeningAgain }
            }
        }
        stale?.cancel()
        changeIfNeeded()
    }

    private func open(token: UInt64) -> PlatformObservation? {
        let rate = bus.sampleRate
        guard Self.sampleRates.contains(rate) else { return nil }
        resampler = AudioResampler(from: rate, to: LinuxCallSound.sampleRate)
        return try? bus.record(device: nil) { [weak self] event in
            self?.queue.async { [weak self] in self?.hear(token, event) }
        }
    }

    private func hear(_ token: UInt64, _ event: PlatformMicrophoneEvent) {
        guard lock.withLock({ activeToken == token && mutes == mutesAtOpening }) else { return }
        switch event {
        case let .sound(bytes):
            var sound: [SIMD2<Float>] = []
            resampler.write(stride(from: 0, to: bytes.count & ~1, by: 2).map {
                SIMD2(repeating: Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32_768)
            }, into: &sound)
            lock.withLock {
                guard activeToken == token, mutes == mutesAtOpening else { return }
                waiting = Array((waiting + sound.map(\.x)).suffix(LinuxCallSound.sampleRate))
            }
        case .routeChanged: break
        case .lost:
            let lost: PlatformObservation? = lock.withLock {
                guard activeToken == token else { return nil }
                let current = recording
                (recording, activeToken, waiting, framesToRest) = (nil, 0, [], Self.framesBeforeOpeningAgain)
                return current
            }
            lost?.cancel()
        }
    }
}
