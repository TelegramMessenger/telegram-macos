import Foundation
import TelegramRust

public enum RichRevealKey<Segment: Hashable>: Hashable {
    case main
    case segment(Segment)
}

public enum ChatLoomDrawnRichTextReveal {
    public struct Keyframe: Equatable {
        public let time: Double
        public let count: Int

        public init(time: Double, count: Int) {
            self.time = time
            self.count = count
        }
    }

    public struct Track {
        public let keyframes: [Keyframe]
        public let thinking: Bool

        public init(keyframes: [Keyframe], thinking: Bool) {
            self.keyframes = keyframes
            self.thinking = thinking
        }
    }

    public struct Stream {
        public let start: Double
        public let initialCount: Int
        public let initialLength: Int
        public var observations: [(time: Double, length: Int)]
        public var finalized: (time: Double, length: Int)?
        public var latest: Int
        public let noAnimate: Bool

        public init(
            start: Double,
            initialCount: Int,
            initialLength: Int,
            observations: [(time: Double, length: Int)],
            finalized: (time: Double, length: Int)? = nil,
            latest: Int,
            noAnimate: Bool
        ) {
            self.start = start
            self.initialCount = initialCount
            self.initialLength = initialLength
            self.observations = observations
            self.finalized = finalized
            self.latest = latest
            self.noAnimate = noAnimate
        }
    }

    public static let frame: Double = 1.0 / 60.0
    public static let horizon: Double = 10
    public static let fullCount = Int(Int32.max)
    public static let freedLifetime: Double = 300

    public static func simulate(_ stream: Stream, now: Double) -> (samples: [Keyframe], complete: Bool) {
        if stream.noAnimate { return ([Keyframe(time: 0, count: stream.latest)], true) }
        let count = stream.observations.count
        var input = [UInt64](repeating: 0, count: 8 + count * 2)
        input[0] = now.bitPattern
        input[1] = stream.start.bitPattern
        input[2] = UInt64(bitPattern: Int64(stream.initialCount))
        input[3] = UInt64(bitPattern: Int64(stream.initialLength))
        input[4] = UInt64(bitPattern: Int64(stream.latest))
        if let finalized = stream.finalized {
            input[5] = 1
            input[6] = finalized.time.bitPattern
            input[7] = UInt64(bitPattern: Int64(finalized.length))
        }
        for index in 0 ..< count {
            input[8 + index * 2] = stream.observations[index].time.bitPattern
            input[9 + index * 2] = UInt64(bitPattern: Int64(stream.observations[index].length))
        }
        var out = [UInt64](repeating: 0, count: 2 + 210 * 2)
        if telegram_rich_reveal_simulate(0, input, input.count * 8, &out, out.count * 8) != TELEGRAM_RUST_DONE {
            out = [UInt64](repeating: 0, count: 2 + 610 * 2)
            guard telegram_rich_reveal_simulate(0, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else {
                return ([Keyframe(time: 0, count: stream.latest)], true)
            }
        }
        let sampleCount = Int(out[1])
        let samples = (0 ..< sampleCount).map { index -> Keyframe in
            let at = 2 + index * 2
            return Keyframe(time: Double(bitPattern: out[at]), count: Int(Int64(bitPattern: out[at + 1])))
        }
        return (samples, out[0] != 0)
    }

    public static func topIndex(_ id: String) -> Int? {
        guard id.hasPrefix("rt") else { return nil }
        let rest = id.dropFirst(2)
        guard let dot = rest.firstIndex(of: ".") else { return nil }
        return Int(rest[rest.startIndex ..< dot])
    }

    public static func observed<Segment>(_ previous: [RichRevealKey<Segment>: Stream], _ updated: [RichRevealKey<Segment>: Stream]) -> Bool {
        guard previous.count == updated.count else { return true }
        for (key, stream) in updated {
            guard let old = previous[key] else { return true }
            if old.observations.count != stream.observations.count || old.latest != stream.latest
                || (old.finalized == nil) != (stream.finalized == nil) || old.noAnimate != stream.noAnimate {
                return true
            }
        }
        return false
    }
}
