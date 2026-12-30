import TelegramRust

public enum BroadcastLivePosition {
    public static let partDurationMs: Int64 = 1000
}

final class BroadcastListenerTimeline {
    enum Event: UInt64 { case announce = 1, start, play, stall }
    private enum Step: UInt64 { case append = 1, advance, begin, clear }

    private let id: UInt64
    private(set) var state = TelegramBroadcastState()
    private(set) var bitrates = [Double](repeating: 0, count: 7)

    var playingTimestampMs: Int64? { self.state.flags & 1 != 0 ? self.state.playing : nil }
    var nextWakeTime: Double? { self.state.flags & 1 != 0 ? self.state.wake : nil }

    init(startBufferMs: Int, resumeBufferMs: Int) {
        var buffers = SIMD2(Int64(startBufferMs), Int64(resumeBufferMs)), none: UInt8 = 0
        let made = telegram_broadcast_open(0, &buffers, 16)
        precondition(made.state == TELEGRAM_RUST_DONE)
        self.id = made.id
        self.read(telegram_broadcast_observe(self.id, &none, 0, &self.bitrates, 56))
    }

    deinit { _ = loom_bridge_free(self.id) }

    func append(timestampMs: Int64, audioDurationMs: Int?, hasVideo: Bool, readyTime: Double) {
        self.ask(.append, timestampMs, Int64(audioDurationMs ?? 0), (audioDurationMs == nil ? 0 : 1) | (hasVideo ? 2 : 0), time: readyTime)
    }

    func next(now: Double) -> Event? {
        self.ask(.advance, time: now)
        return Event(rawValue: self.state.event)
    }

    func begin(offsetMs: Int64) { self.ask(.begin, offsetMs) }

    func clear() { self.ask(.clear) }

    func bufferedAheadMs(now: Double) -> Int { Int(self.state.waiting + max(0, self.state.left - self.elapsedMs(now))) }

    func positionMs(now: Double) -> Int64? {
        self.state.flags & 2 != 0 ? self.state.position + min(max(0, self.elapsedMs(now)), self.state.left) : nil
    }

    private func elapsedMs(_ now: Double) -> Int64 { Int64(((now - self.state.start) * 1000).rounded(.down)) }

    func observe(_ kind: BroadcastPartKind, bytes: Int64) {
        var part = SIMD2(Int64(kind.level), bytes)
        self.read(telegram_broadcast_observe(self.id, &part, 16, &self.bitrates, 56))
    }

    func bitrates(video: Bool) -> [Double] { Array(self.bitrates[video ? 1 ..< 4 : 4 ..< 7]) }

    private func ask(_ step: Step, _ timestampMs: Int64 = 0, _ durationMs: Int64 = 0, _ flags: UInt64 = 0, time: Double = 0) {
        var call = TelegramBroadcastCall(step: step.rawValue, timestamp: timestampMs, duration: durationMs, flags: flags, time: time), state = TelegramBroadcastState()
        self.read(telegram_broadcast_step(self.id, &call, MemoryLayout<TelegramBroadcastCall>.size, &state, MemoryLayout<TelegramBroadcastState>.size))
        self.state = state
    }

    private func read(_ status: UInt32) { precondition(status == TELEGRAM_RUST_DONE) }
}

extension BroadcastPartKind {
    var level: Int {
        switch self {
        case .audio: return 0
        case let .video(_, quality): return 1 + quality.rawValue
        case let .unified(quality): return 4 + quality.rawValue
        }
    }
}

public struct BroadcastStreamTimeline {
    private var last = TelegramBroadcastPart()

    public init() {}

    public mutating func offset(timestampMs: Int64, audioDurationSeconds: Double?) -> Double {
        var offset = 0.0
        let status = telegram_broadcast_offset(UInt64(bitPattern: timestampMs), &self.last, MemoryLayout<TelegramBroadcastPart>.size, &offset, MemoryLayout<Double>.size)
        precondition(status == TELEGRAM_RUST_DONE)
        self.last = TelegramBroadcastPart(timestamp: timestampMs, offset: offset, duration: audioDurationSeconds ?? 0, has_audio: audioDurationSeconds == nil ? 0 : 1)
        return offset
    }
}
