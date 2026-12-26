import Foundation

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
    public static let sampleEvery = 3
    public static let horizon: Double = 10
    public static let durationMultiplier: Double = 10.0
    public static let fullCount = Int(Int32.max)
    public static let freedLifetime: Double = 300

    public static func simulate(_ stream: Stream, now: Double) -> (samples: [Keyframe], complete: Bool) {
        if stream.noAnimate { return ([Keyframe(time: 0, count: stream.latest)], true) }
        let controller = TextRevealController(initialRevealedCount: stream.initialCount, initialLength: stream.initialLength, durationMultiplier: durationMultiplier)
        var index = 0
        var finalizedApplied = false
        func apply(_ t: Double) {
            while index < stream.observations.count, stream.observations[index].time <= t {
                controller.observeUpdate(latestLength: stream.observations[index].length, at: stream.observations[index].time)
                index += 1
            }
            if !finalizedApplied, let finalized = stream.finalized, finalized.time <= t {
                controller.finalize(finalLength: finalized.length)
                finalizedApplied = true
            }
        }
        var t = stream.start
        var guardCount = 0
        while t < now, guardCount < 1_000_000 {
            apply(t)
            _ = controller.tick(now: t)
            t += frame
            guardCount += 1
        }
        t = max(t, now)
        var samples: [Keyframe] = []
        var step = 0
        while true {
            apply(t)
            let (count, complete) = controller.tick(now: t)
            let caughtUp = count >= controller.latestLength
            if step % sampleEvery == 0 || complete || caughtUp {
                samples.append(Keyframe(time: max(0, t - now), count: count))
            }
            if complete { return (samples, true) }
            if caughtUp, stream.finalized == nil { return (samples, false) }
            if t - now >= horizon { return (samples, false) }
            t += frame
            step += 1
        }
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
