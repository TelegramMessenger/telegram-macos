import TelegramRust

public struct BroadcastLivePosition {
    public static let partDurationMs: Int64 = 1000
}

package final class BroadcastClock {
    package let id: UInt64

    package init(_ kind: TelegramBroadcastKind = TelegramBroadcastClock) {
        guard let id = telegram_broadcast_open(kind.rawValue, [], 0).object else { preconditionFailure() }
        self.id = id
    }

    deinit { _ = loom_bridge_free(self.id) }

    package static func fill<Output>(_ output: Output, _ ask: (inout Output, Int) -> UInt32) -> Output {
        var output = output
        let status = ask(&output, MemoryLayout<Output>.size)
        precondition(status == TELEGRAM_RUST_DONE)
        return output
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
