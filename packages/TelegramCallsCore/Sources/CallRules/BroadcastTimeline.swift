import TelegramRust

public struct BroadcastLivePosition {
    public static let partDurationMs: Int64 = 1000

    package let edgeMs, positionMs, partMs: Int64

    package init(reportedMs: Int64, isStream: Bool, stallCount: Int, windowMs: Int64, liveSyncDurationCount: Double, liveSyncOnStallIncrease: Double) {
        let edge = TelegramBroadcastEdge(reported: reportedMs, stalls: Int64(stallCount), window: windowMs, count: liveSyncDurationCount, increase: liveSyncOnStallIncrease)
        let anchor = BroadcastClock.fill(telegram_broadcast_live, isStream ? 1 : 0, edge, TelegramBroadcastAnchor())
        (self.edgeMs, self.positionMs, self.partMs) = (anchor.edge, anchor.position, anchor.part)
    }
}

final class BroadcastClock {
    let id: UInt64

    init(startBufferMs: Int = 0, resumeBufferMs: Int = 0) {
        var buffers = (Int64(startBufferMs), Int64(resumeBufferMs))
        guard let id = telegram_broadcast_open(0, &buffers, 16).object else { preconditionFailure() }
        self.id = id
    }

    deinit { _ = loom_bridge_free(self.id) }

    static func fill<Input: BitwiseCopyable, Output: BitwiseCopyable>(_ call: (UInt64, UnsafeRawPointer, Int, UnsafeMutableRawPointer, Int) -> UInt32, _ id: UInt64, _ input: Input, _ output: Output) -> Output {
        var input = input, output = output
        let status = call(id, &input, MemoryLayout<Input>.size, &output, MemoryLayout<Output>.size)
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

    package var queue: [Int64] { self.list(TelegramBroadcastListQueue) }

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

    package func bitsPerSecond(level: Int) -> Double { BroadcastClock.fill(telegram_broadcast_bitrate, self.clock.id, UInt64(level), 0.0) }

    package func bufferedAheadMs(now: Double) -> Int { Int(self.take(TelegramBroadcastStepLook, time: now).buffered) }

    package func positionMs(now: Double) -> Int64? {
        let playhead = self.take(TelegramBroadcastStepLook, time: now)
        return playhead.flags & 1 != 0 ? playhead.position : nil
    }

    package func advance(now: Double) -> [Event] {
        let events: [TelegramBroadcastEvent] = self.list(TelegramBroadcastListEvents, time: now)
        return events.map { event in
            switch event.kind {
            case 0: return .announce(timestampMs: event.timestamp, hostTime: event.host_time)
            case 3: return .stall
            default: return .play(timestampMs: event.timestamp, hostTime: event.host_time, offsetMs: Int(event.offset), announced: event.kind == 2)
            }
        }
    }

    package func removeAll() -> [Int64] { self.list(TelegramBroadcastListRemoval) }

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
        let call = TelegramBroadcastCall(
            step: step,
            timestamp: timestampMs,
            duration: durationMs,
            flags: flags,
            time: time,
            level: level,
            byte_count: byteCount,
            offset: offsetMs
        )
        return BroadcastClock.fill(telegram_broadcast_step, self.clock.id, call, TelegramBroadcastPlayhead())
    }

    private func list<Item>(_ list: TelegramBroadcastList, time: Double = 0) -> [Item] {
        var call = (list, time)
        guard let bytes = telegram_broadcast_list(self.clock.id, &call, 16).bytes else { preconditionFailure() }
        return bytes.withUnsafeBytes { Array($0.bindMemory(to: Item.self)) }
    }
}

package final class BroadcastStreamTimeline {
    private let clock = BroadcastClock()

    package init() {}

    package func offset(timestampMs: Int64, audioDurationSeconds: Double?) -> Double {
        let part = TelegramBroadcastPart(timestamp: timestampMs, duration: audioDurationSeconds ?? 0, has_audio: audioDurationSeconds == nil ? 0 : 1)
        return BroadcastClock.fill(telegram_broadcast_offset, self.clock.id, part, 0.0)
    }
}
