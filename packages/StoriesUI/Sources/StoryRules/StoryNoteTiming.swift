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
        start = StoryEdit.moveNote([start, trimStart, trimEnd, seconds, story.lowerBound, story.upperBound], count: 1)[0]
    }

    package func overlap(from lower: Double, to upper: Double) -> StoryNoteOverlap? {
        let range = StoryEdit.overlap([start, end, lower, upper])
        return range.count == 2 ? StoryNoteOverlap(start: range[0], end: range[1]) : nil
    }
}

package struct StoryNoteSegment {
    package let start, end: Double
    package let showsNote: Bool

    package static func around(note noteStart: Double, _ noteEnd: Double, from start: Double, to end: Double) -> [Self] {
        let parts = StoryEdit.segments([noteStart, noteEnd, start, end])
        guard parts.count <= 9, parts.count.isMultiple(of: 3) else { return [] }
        return stride(from: 0, to: parts.count, by: 3).map { Self(start: parts[$0], end: parts[$0 + 1], showsNote: parts[$0 + 2] == 1) }
    }
}
