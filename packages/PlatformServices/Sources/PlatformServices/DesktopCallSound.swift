import Dispatch
import Foundation
import TelegramRust

public protocol DesktopCallSoundSource: AnyObject {
    func read() -> [Float]?
    func close()
}

public typealias DesktopCallMicrophoneSession = (sampleRate: Int, stop: () -> Void)

public typealias DesktopCallMicrophoneOpener = (DispatchQueue, ClosedRange<Int>, @escaping (PlatformMicrophoneEvent) -> Void) -> DesktopCallMicrophoneSession?

public final class DesktopCallSound: PlatformCallSound {
    public static let sampleRate = 48_000
    public static let channels = 2

    private let loopback: DesktopCallLoopback

    public init(name: String, usedTapError: Int32, isSupported: @escaping () -> Bool, open: @escaping () throws -> DesktopCallSoundSource) {
        loopback = DesktopCallLoopback(name: name, usedTapError: usedTapError, isSupported: isSupported, open: open)
    }

    public var isSupported: Bool { loopback.isSupported() }

    public func makeTap(queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        try makeTap(openMicrophone: nil, queue: queue, includesMicrophone: includesMicrophone, handler: handler)
    }

    public func makeTap(openMicrophone: DesktopCallMicrophoneOpener?, queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        guard isSupported else { throw PlatformCallSoundError.unsupported }
        let voice = openMicrophone.map { DesktopCallVoice(queueLabel: "\(loopback.name).call-microphone", open: $0) }
        return DesktopCallTap(DesktopCallListener(loopback: loopback, microphone: voice, queue: queue, includesMicrophone: includesMicrophone, handler: handler))
    }
}

private final class DesktopCallTap: PlatformCallTap {
    let sampleRate = Double(DesktopCallSound.sampleRate)
    private let listener: DesktopCallListener

    init(_ listener: DesktopCallListener) { self.listener = listener }
    deinit { listener.stop() }

    func start() throws { try listener.start() }
    func stop() { listener.stop() }
}

private final class DesktopCallLoopback {
    private final class Member {
        let listener: DesktopCallListener
        var hasStarted = false
        var error: Error?

        init(_ listener: DesktopCallListener) { self.listener = listener }
    }

    private static let pauses = 0.2 ... 3.2

    let name: String
    let usedTapError: Int32
    let isSupported: () -> Bool
    private let open: () throws -> DesktopCallSoundSource
    private let condition = NSCondition()
    private var members: [Member] = []
    private var isOpen = false
    private var hasThread = false

    init(name: String, usedTapError: Int32, isSupported: @escaping () -> Bool, open: @escaping () throws -> DesktopCallSoundSource) {
        (self.name, self.usedTapError, self.isSupported, self.open) = (name, usedTapError, isSupported, open)
    }

    func add(_ listener: DesktopCallListener) throws {
        let member = Member(listener)
        condition.lock()
        defer { condition.unlock() }
        members.append(member)
        member.hasStarted = isOpen
        condition.broadcast()
        if !hasThread {
            hasThread = true
            let thread = Thread { self.listen() }
            thread.name = "\(name).call-sound"
            thread.qualityOfService = .userInteractive
            thread.start()
        }
        while !member.hasStarted, members.contains(where: { $0 === member }) { condition.wait() }
        if let error = member.error { throw error }
    }

    func remove(_ listener: DesktopCallListener) {
        condition.withLock {
            members.removeAll { $0.listener === listener }
            condition.broadcast()
        }
    }

    private func listen() {
        var pause = Self.pauses.lowerBound
        while isNeeded() {
            do {
                let source = try open()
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

private final class DesktopCallListener {
    private enum Phase {
        case idle, running, stopped
    }

    private static let maximumWaitingChunks = 500
    private static let longestUnansweredTime = 0.25

    private let loopback: DesktopCallLoopback
    private let microphone: DesktopCallVoice?
    private let queue: DispatchQueue
    private let includesMicrophone: () -> Bool
    private let handler: ([PlatformCallStream]) -> Void
    private let condition = NSCondition()
    private var phase = Phase.idle
    private var waitingChunks = 0
    private var answeredAt = 0.0
    private var handlerThread: Thread?

    init(loopback: DesktopCallLoopback, microphone: DesktopCallVoice?, queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) {
        (self.loopback, self.microphone, self.queue, self.includesMicrophone, self.handler) = (loopback, microphone, queue, includesMicrophone, handler)
    }

    private var isRunning: Bool { condition.withLock { phase == .running } }

    func start() throws {
        let isFirst: Bool = condition.withLock {
            guard phase == .idle else { return false }
            phase = .running
            return true
        }
        guard isFirst else { throw PlatformCallSoundError.coreAudio("start a call tap that was already used", loopback.usedTapError) }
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
        let hasMicrophone = includesMicrophone(), frames = sound.count / DesktopCallSound.channels, now = ProcessInfo.processInfo.systemUptime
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
        let cleaned = clean(sound, count: frames * DesktopCallSound.channels)
        queue.async { self.deliver(cleaned, voice) }
    }

    private func clean(_ sound: [Float], count: Int) -> [Float] {
        let prefix = sound.count == count ? sound : Array(sound.prefix(count))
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
        var streams = [PlatformCallStream(samples: sound, channels: DesktopCallSound.channels, isRemote: true)]
        if hasMicrophone, let voice { streams.insert(PlatformCallStream(samples: voice, channels: 1, isRemote: false), at: 0) }
        handler(streams)
    }
}

private final class DesktopCallVoice {
    private static let maximumFramesInAdvance = DesktopCallSound.sampleRate / 10
    private static let framesBeforeOpeningAgain = DesktopCallSound.sampleRate / 2
    private static let sampleRates = 8_000 ... 192_000

    private let openMicrophone: DesktopCallMicrophoneOpener
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var isWanted = false
    private var isChanging = false
    private var session: DesktopCallMicrophoneSession?
    private var activeToken: UInt64 = 0
    private var nextToken: UInt64 = 0
    private var resampler: VoiceResampler?
    private var waiting: [Float] = []
    private var framesToRest = 0
    private var (mutes, mutesAtOpening) = (0, 0)

    init(queueLabel: String, open: @escaping DesktopCallMicrophoneOpener) {
        queue = DispatchQueue(label: queueLabel, qos: .userInteractive)
        openMicrophone = open
    }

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
            guard session != nil, activeToken != 0, mutes == mutesAtOpening else { return nil }
            let taken = waiting.prefix(frames)
            waiting = Array(waiting.dropFirst(frames).suffix(Self.maximumFramesInAdvance))
            return taken + [Float](repeating: 0, count: frames - taken.count)
        }
    }

    private func changeIfNeeded() {
        let isNeeded: Bool = lock.withLock {
            guard !isChanging, session == nil ? isWanted && framesToRest == 0 : mutes != mutesAtOpening else { return false }
            isChanging = true
            return true
        }
        if isNeeded { queue.async { self.change() } }
    }

    private func change() {
        let (current, isWanted, openingMutes, token): (DesktopCallMicrophoneSession?, Bool, Int, UInt64) = lock.withLock {
            nextToken &+= 1
            if nextToken == 0 { nextToken = 1 }
            let old = session
            (session, activeToken, waiting) = (nil, 0, [])
            return (old, self.isWanted, self.mutes, nextToken)
        }
        current?.stop()
        let opened = current == nil && isWanted ? open(token: token) : nil
        var stale: DesktopCallMicrophoneSession?
        lock.withLock {
            if let opened, self.isWanted, self.mutes == openingMutes {
                (session, activeToken, waiting, mutesAtOpening, isChanging) = (opened, token, [], openingMutes, false)
            } else {
                stale = opened
                (session, activeToken, waiting, mutesAtOpening, isChanging) = (nil, 0, [], openingMutes, false)
                if self.isWanted, current == nil, opened == nil { framesToRest = Self.framesBeforeOpeningAgain }
            }
        }
        stale?.stop()
        changeIfNeeded()
    }

    private func open(token: UInt64) -> DesktopCallMicrophoneSession? {
        guard let opened = openMicrophone(queue, Self.sampleRates, { [weak self] event in self?.hear(token, event) }) else { return nil }
        resampler = VoiceResampler(from: opened.sampleRate)
        return opened
    }

    private func hear(_ token: UInt64, _ event: PlatformMicrophoneEvent) {
        guard lock.withLock({ activeToken == token && mutes == mutesAtOpening }) else { return }
        switch event {
        case let .sound(bytes):
            let heard = stride(from: 0, to: bytes.count & ~1, by: 2).map {
                Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32_768
            }
            let sound = resampler?.write(heard) ?? heard[...]
            lock.withLock {
                guard activeToken == token, mutes == mutesAtOpening else { return }
                waiting = Array((waiting + sound).suffix(DesktopCallSound.sampleRate))
            }
        case .routeChanged: break
        case .lost:
            let lost: DesktopCallMicrophoneSession? = lock.withLock {
                guard activeToken == token else { return nil }
                let current = session
                (session, activeToken, waiting, framesToRest) = (nil, 0, [], Self.framesBeforeOpeningAgain)
                return current
            }
            lost?.stop()
        }
    }
}

private final class VoiceResampler {
    private let id: UInt64
    private let inputRate: Int

    init?(from inputRate: Int) {
        let output = UInt32(DesktopCallSound.sampleRate)
        guard let input = UInt32(exactly: inputRate), input != output, let id = telegram_media_mix_resample_open(0, [input, output], 8).object else { return nil }
        (self.id, self.inputRate) = (id, inputRate)
    }

    deinit { _ = loom_bridge_free(id) }

    func write(_ sound: [Float]) -> ArraySlice<Float> {
        var result = [Float](repeating: 0, count: sound.count * DesktopCallSound.sampleRate / inputRate + 2)
        guard telegram_media_mix_resample_write(id, sound, sound.count * 4, &result, result.count * 4) == TELEGRAM_RUST_DONE else { return [] }
        return result.dropFirst().prefix(Int(result[0].bitPattern))
    }
}
