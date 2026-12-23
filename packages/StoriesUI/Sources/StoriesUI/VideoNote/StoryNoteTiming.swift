import Foundation

struct StoryNoteOverlap: Equatable {
    let start: Double
    let end: Double
}

struct StoryNoteTiming<DualVideo: Codable & Equatable>: Codable, Equatable {
    var start: Double
    let duration: Double
    var trimStart: Double = 0
    var trimEnd: Double
    var placement: StoryNotePlacement?
    var dualVideo: DualVideo?

    var isValid: Bool {
        return start.isFinite && duration.isFinite && trimStart.isFinite && trimEnd.isFinite
            && start >= 0 && trimStart >= 0 && trimEnd <= duration && trimEnd > trimStart
    }

    var end: Double { start + trimEnd - trimStart }

    func noteTime(at position: Double) -> Double? {
        guard isValid, position >= start, position < end else { return nil }
        return position - start + trimStart
    }

    func overlap(from lower: Double, to upper: Double) -> StoryNoteOverlap? {
        let overlap = StoryNoteOverlap(start: max(lower, start), end: min(upper, end))
        return overlap.end > overlap.start ? overlap : nil
    }
}

struct StoryNoteSegment<Time: Comparable>: Equatable {
    let start: Time
    let end: Time
    let showsNote: Bool

    static func around(note noteStart: Time, _ noteEnd: Time, from start: Time, to end: Time) -> [Self] {
        return [
            Self(start: start, end: noteStart, showsNote: false),
            Self(start: noteStart, end: noteEnd, showsNote: true),
            Self(start: noteEnd, end: end, showsNote: false),
        ].filter { $0.end > $0.start }
    }
}
