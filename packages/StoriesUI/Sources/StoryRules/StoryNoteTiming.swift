import Foundation

package struct StoryNoteOverlap: Equatable {
    package let start: Double
    package let end: Double
}

package struct StoryNoteTiming<DualVideo: Codable & Equatable>: Codable, Equatable {
    package var start: Double
    package let duration: Double
    package var trimStart: Double = 0
    package var trimEnd: Double
    package var placement: StoryNotePlacement?
    package var dualVideo: DualVideo?

    package init(start: Double, duration: Double, trimStart: Double = 0, trimEnd: Double, placement: StoryNotePlacement? = nil, dualVideo: DualVideo? = nil) {
        (self.start, self.duration, self.trimStart, self.trimEnd, self.placement, self.dualVideo) = (start, duration, trimStart, trimEnd, placement, dualVideo)
    }

    package var isValid: Bool {
        return start.isFinite && duration.isFinite && trimStart.isFinite && trimEnd.isFinite
            && start >= 0 && trimStart >= 0 && trimEnd <= duration && trimEnd > trimStart
    }

    package var end: Double { start + trimEnd - trimStart }
    package func covers(_ position: Double) -> Bool { position >= start && position < end }
    package func trackTime(at time: Double) -> Double { min(trimEnd, max(trimStart, time - start + trimStart)) }

    package func noteTime(at position: Double) -> Double? {
        guard isValid, covers(position) else { return nil }
        return position - start + trimStart
    }

    package mutating func move(by seconds: Double, in story: ClosedRange<Double>) {
        start = min(max(story.lowerBound, story.upperBound - (trimEnd - trimStart)), max(story.lowerBound, start + seconds))
    }

    package func overlap(from lower: Double, to upper: Double) -> StoryNoteOverlap? {
        let overlap = StoryNoteOverlap(start: max(lower, start), end: min(upper, end))
        return overlap.end > overlap.start ? overlap : nil
    }
}

package struct StoryNoteSegment<Time: Comparable>: Equatable {
    package let start: Time
    package let end: Time
    package let showsNote: Bool

    package static func around(note noteStart: Time, _ noteEnd: Time, from start: Time, to end: Time) -> [Self] {
        return [
            Self(start: start, end: noteStart, showsNote: false),
            Self(start: noteStart, end: noteEnd, showsNote: true),
            Self(start: noteEnd, end: end, showsNote: false),
        ].filter { $0.end > $0.start }
    }
}
