import TelegramRust

public struct BroadcastLivePosition {
    public static let partDurationMs: Int64 = 1000

    package let edgeMs, positionMs, partMs: Int64

    package init(reportedMs: Int64, isStream: Bool, stallCount: Int, windowMs: Int64, liveSyncDurationCount: Double, liveSyncOnStallIncrease: Double) {
        var edge = TelegramBroadcastEdge(reported: reportedMs, stalls: Int64(stallCount), window: windowMs, count: liveSyncDurationCount, increase: liveSyncOnStallIncrease)
        let anchor = BroadcastClock.fill(TelegramBroadcastAnchor()) { telegram_broadcast_live(isStream ? 1 : 0, &edge, MemoryLayout<TelegramBroadcastEdge>.size, &$0, $1) }
        (self.edgeMs, self.positionMs, self.partMs) = (anchor.edge, anchor.position, anchor.part)
    }
}

final class BroadcastClock {
    let id: UInt64

    init(startBufferMs: Int = 0, resumeBufferMs: Int = 0) {
        guard let id = telegram_broadcast_open(0, [Int64(startBufferMs), Int64(resumeBufferMs)], 16).object else { preconditionFailure() }
        self.id = id
    }

    deinit { _ = loom_bridge_free(self.id) }

    static func fill<Output>(_ output: Output, _ ask: (inout Output, Int) -> UInt32) -> Output {
        var output = output
        let status = ask(&output, MemoryLayout<Output>.size)
        precondition(status == TELEGRAM_RUST_DONE)
        return output
    }
}

package final class BroadcastListenerTimeline {
    package enum Event {
        case play(timestampMs: Int64, hostTime: Double, offsetMs: Int, announced: Bool)
        case announce(timestampMs: Int64, hostTime: Double)
        case stall
    }

    private let clock: BroadcastClock

    package var queue: [Int64] { self.list(TelegramBroadcastListQueue).map(\.timestamp) }

    package var nextWakeTime: Double? {
        let playhead = self.take(TelegramBroadcastStepLook)
        return playhead.flags & 2 != 0 ? playhead.wake : nil
    }

    package init(startBufferMs: Int, resumeBufferMs: Int) {
        self.clock = BroadcastClock(startBufferMs: startBufferMs, resumeBufferMs: resumeBufferMs)
    }

    package func append(timestampMs: Int64, audioDurationMs: Int?, hasVideo: Bool, readyTime: Double) {
        self.take(
            TelegramBroadcastStepAppend,
            timestampMs: timestampMs,
            durationMs: Int64(audioDurationMs ?? 0),
            flags: (audioDurationMs == nil ? 0 : 1) | (hasVideo ? 2 : 0),
            time: readyTime
        )
    }

    package func begin(offsetMs: Int64) {
        self.take(TelegramBroadcastStepBegin, offsetMs: offsetMs)
    }

    package func observe(level: Int, bytes: Int64) {
        self.take(TelegramBroadcastStepObserve, level: UInt64(level), byteCount: bytes)
    }

    package func bitsPerSecond(level: Int) -> Double { BroadcastClock.fill(0.0) { telegram_broadcast_bitrate(self.clock.id, [UInt64(level)], 8, &$0, $1) } }

    package func bufferedAheadMs(now: Double) -> Int { Int(self.take(TelegramBroadcastStepLook, time: now).buffered) }

    package func positionMs(now: Double) -> Int64? {
        let playhead = self.take(TelegramBroadcastStepLook, time: now)
        return playhead.flags & 1 != 0 ? playhead.position : nil
    }

    package func advance(now: Double) -> [Event] {
        self.list(TelegramBroadcastListEvents, time: now).map { event in
            switch event.kind {
            case TelegramBroadcastAnnounce: return .announce(timestampMs: event.timestamp, hostTime: event.host_time)
            case TelegramBroadcastStall: return .stall
            default: return .play(timestampMs: event.timestamp, hostTime: event.host_time, offsetMs: Int(event.offset), announced: event.kind == TelegramBroadcastPlayAnnounced)
            }
        }
    }

    package func removeAll() -> [Int64] { self.list(TelegramBroadcastListRemoval).map(\.timestamp) }

    @discardableResult
    private func take(
        _ step: TelegramBroadcastStep,
        timestampMs: Int64 = 0,
        durationMs: Int64 = 0,
        flags: UInt64 = 0,
        time: Double = 0,
        level: UInt64 = 0,
        byteCount: Int64 = 0,
        offsetMs: Int64 = 0
    ) -> TelegramBroadcastPlayhead {
        var call = TelegramBroadcastCall(
            step: step,
            timestamp: timestampMs,
            duration: durationMs,
            flags: flags,
            time: time,
            level: level,
            byte_count: byteCount,
            offset: offsetMs
        )
        return BroadcastClock.fill(TelegramBroadcastPlayhead()) { telegram_broadcast_step(self.clock.id, &call, MemoryLayout<TelegramBroadcastCall>.size, &$0, $1) }
    }

    private func list(_ list: TelegramBroadcastList, time: Double = 0) -> ArraySlice<TelegramBroadcastEvent> {
        var query = TelegramBroadcastQuery(list: list, time: time)
        var events = [TelegramBroadcastEvent](repeating: TelegramBroadcastEvent(), count: Int(self.take(TelegramBroadcastStepLook).room))
        let status = telegram_broadcast_list(self.clock.id, &query, MemoryLayout<TelegramBroadcastQuery>.size, &events, events.count * MemoryLayout<TelegramBroadcastEvent>.size)
        precondition(status == TELEGRAM_RUST_DONE)
        return events.prefix { $0.kind != TelegramBroadcastNothing }
    }
}

package final class BroadcastStreamTimeline {
    private let clock = BroadcastClock()

    package init() {}

    package func offset(timestampMs: Int64, audioDurationSeconds: Double?) -> Double {
        var part = TelegramBroadcastPart(timestamp: timestampMs, duration: audioDurationSeconds ?? 0, has_audio: audioDurationSeconds == nil ? 0 : 1)
        return BroadcastClock.fill(0.0) { telegram_broadcast_offset(self.clock.id, &part, MemoryLayout<TelegramBroadcastPart>.size, &$0, $1) }
    }
}
