import Foundation
import TelegramRust

public final class PortableSoundQueue: PlatformPCMSource {
    private enum Command: UInt64 { case append, render, follow, tick, drop, flush, hold, pause, forget, measure, silent, close, open }
    private enum Flag {
        static let open: UInt64 = 1, room: UInt64 = 2, align: UInt64 = 4, driving: UInt64 = 8
        static let follow: UInt64 = 16, notify: UInt64 = 32, release: UInt64 = 64, hold: UInt64 = 128, drop: UInt64 = 256
    }
    private typealias Answer = (flags: UInt64, value: UInt64, filled: Int)

    public let format: PlatformPCMFormat
    private let onRoom: ((PortableSoundQueue) -> Void)?
    var onGain: (() -> Void)?
    var onFlush: (() -> Void)?
    var onFailure: (() -> Void)?
    private let clock: PortableMediaClock
    private let now: () -> Double
    private let lock = NSLock()
    private var queue: UInt64
    private var failed: (Command, UInt32)?
    private var flags: UInt64
    private var wire = [UInt8](repeating: 0, count: 24)
    private var input = [UInt8](repeating: 0, count: 40)
    private var muted: Bool
    private var level: Float

    init?(_ format: PlatformPCMFormat, clock: PortableMediaClock, muted: Bool, volume: Float, now: @escaping () -> Double,
         onRoom: ((PortableSoundQueue) -> Void)?) {
        (self.format, self.clock, self.muted, level, self.now, self.onRoom) = (format, clock, muted, volume, now, onRoom)
        guard format.sampleRate > 0, format.channels > 0, format.channels <= Int.max / 2 else {
            NSLog("PortableSoundQueue: invalid PCM format; no audio source was created.")
            return nil
        }
        var start: [UInt8] = []
        for value in [UInt64(format.sampleRate), UInt64(format.bytesPerFrame)] { start.append(littleEndian: value) }
        let made = Self.request(.open, status: \.state) {
            telegram_sound_queue_open(0, start, start.count)
        }
        guard made.state == TELEGRAM_RUST_DONE, made.id != 0 else {
            NSLog("PortableSoundQueue: Rust open failed (status %u); no audio source was created.", made.state)
            return nil
        }
        queue = made.id
        flags = Flag.open | Flag.room | Flag.align
    }

    deinit { if queue != 0 { _ = loom_bridge_free(queue) } }

    public var hasRoom: Bool { lock.withLock { flags & Flag.room != 0 } }
    var gain: Float { lock.withLock { muted ? 0 : level } }
    var hasFailed: Bool { lock.withLock { queue == 0 } }
    public var isMuted: Bool {
        get { lock.withLock { muted } }
        set { lock.withLock { muted = newValue }; onGain?() }
    }
    public var volume: Float {
        get { lock.withLock { level } }
        set { lock.withLock { level = newValue }; onGain?() }
    }

    public func append(_ data: Data, at seconds: Double) {
        let size = format.bytesPerFrame
        guard size > 0, data.count >= size else { return }
        transact { _ = step(.append, seconds.bitPattern, sound: data) }
    }

    public func flush() {
        transact {
            let rate = clock.requestedRate
            let time = flags & Flag.driving != 0 && rate > 0 ? now() : 0
            if let result = step(.flush, rate.bitPattern, time.bitPattern) {
                if result.flags & Flag.hold != 0 { clock.setHeld(true) }
            }
        }
        onFlush?()
        onRoom?(self)
    }

    public func render(into bytes: inout [UInt8], count: Int) -> Int {
        let space = max(0, min(count, bytes.count)), size = format.bytesPerFrame
        var isFilled = false
        let (filled, changed): (Int, Bool) = transact {
            let rate = clock.requestedRate
            guard flags & Flag.open != 0, rate > 0, size > 0 else { return (0, false) }
            let time = now()
            let played = flags & Flag.align != 0 ? clock.seconds : 0
            guard let result = step(.render, time.bitPattern, rate.bitPattern, played.bitPattern, space: space) else { return (0, false) }
            bytes.replaceSubrange(0 ..< space, with: wire[24 ..< 24 + space])
            isFilled = true
            let notify = result.flags & Flag.notify != 0
            if result.flags & Flag.follow != 0 {
                let resumed = clock.follow(until: Double(bitPattern: result.value)) { estimate in
                    step(.follow, estimate.bitPattern).map { Double(bitPattern: $0.value) }
                }
                if queue == 0 {
                    isFilled = false
                    return (0, false)
                }
                return (result.filled * size, notify || resumed)
            } else if result.flags & Flag.release != 0 { clock.setHeld(false) }
            return (result.filled * size, notify)
        }
        if !isFilled { bytes.replaceSubrange(0 ..< space, with: repeatElement(0, count: space)) }
        if changed { clock.notifyObservers() }
        onRoom?(self)
        return filled
    }

    @discardableResult
    func hold() -> Bool {
        transact {
            guard flags & Flag.open != 0, step(.hold, now().bitPattern) != nil else { return false }
            clock.setHeld(true)
            return true
        }
    }
    func pause() { transact { _ = step(.pause) } }
    func forget() { transact { _ = step(.forget) } }
    func measureAgain() { transact { _ = step(.measure) } }
    func close() { transact { _ = step(.close) } }

    func playSilently() {
        let changed = transact {
            guard let result = step(.silent), result.flags & Flag.release != 0 else { return false }
            clock.setHeld(false)
            return true
        }
        if changed { clock.notifyObservers() }
    }

    func tick() {
        let changed: Bool = transact {
            let rate = clock.requestedRate
            guard flags & Flag.open != 0, rate > 0, let result = step(.tick, now().bitPattern, rate.bitPattern) else { return false }
            if result.flags & Flag.release != 0 { clock.setHeld(false) }
            if result.flags & Flag.drop != 0 { _ = step(.drop, clock.seconds.bitPattern) }
            return queue != 0 && result.flags & Flag.notify != 0
        }
        if changed { clock.notifyObservers() }
        onRoom?(self)
    }

    private func transact<T>(_ action: () -> T) -> T {
        let (result, failure) = lock.withLock {
            let result = action()
            defer { failed = nil }
            return (result, failed)
        }
        if let (action, state) = failure {
            NSLog("PortableSoundQueue: Rust %@ failed (status %u); audio source closed.", String(describing: action), state)
            if let onFailure { onFailure() }
            else { clock.setHeld(false); clock.notifyObservers() }
            onRoom?(self)
        }
        return result
    }

    private static func request<T>(_ command: Command, status: (T) -> UInt32, send: () -> T) -> T {
        let result = send()
        guard status(result) == TELEGRAM_RUST_REFUSED else { return result }
        NSLog("PortableSoundQueue: Rust %@ refused; retrying once.", String(describing: command))
        return send()
    }

    private static func word(_ input: [UInt8], _ at: Int) -> UInt64 {
        (0 ..< 8).reduce(0) { $0 | UInt64(input[at + $1]) << ($1 * 8) }
    }

    private func step(_ command: Command, _ a: UInt64 = 0, _ b: UInt64 = 0, _ c: UInt64 = 0, _ d: UInt64 = 0,
                      sound: Data? = nil, space: Int = 0) -> Answer? {
        guard queue != 0 else { return nil }
        let count = 24 + space
        if command == .render, wire.count > 16_384, wire.count / 4 > count {
            wire = [UInt8](repeating: 0, count: count)
        }
        if wire.count < count { wire.append(contentsOf: repeatElement(0, count: count - wire.count)) }
        for (index, value) in [command.rawValue, a, b, c, d].enumerated() {
            for i in 0 ..< 8 { input[index * 8 + i] = UInt8(truncatingIfNeeded: value >> (i * 8)) }
        }
        if let sound { input.append(contentsOf: sound) }
        defer { if sound != nil { input.removeSubrange(40...) } }
        let state = Self.request(command, status: { $0 }) {
            telegram_sound_queue_step(queue, input, input.count, &wire, count)
        }
        guard state == TELEGRAM_RUST_DONE else {
            failed = (command, state)
            _ = loom_bridge_free(queue)
            (queue, flags) = (0, 0)
            return nil
        }
        flags = Self.word(wire, 0)
        return (flags, Self.word(wire, 8), Int(Self.word(wire, 16)))
    }
}
