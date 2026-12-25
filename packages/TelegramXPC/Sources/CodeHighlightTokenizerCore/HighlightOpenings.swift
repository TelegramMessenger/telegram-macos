struct HighlightOpenings {
    private struct Opening {
        static let anything = Opening(sets: (.all, .all, .all), ends: (true, true, true))
        static let nothing = Opening(sets: (.empty, .empty, .empty), ends: (false, false, false))
        static let end = Opening(sets: (.empty, .empty, .empty), ends: (true, true, true))

        var sets: (ByteSet, ByteSet, ByteSet)
        var ends: (Bool, Bool, Bool)

        static func | (left: Opening, right: Opening) -> Opening {
            Opening(sets: (left.sets.0 | right.sets.0, left.sets.1 | right.sets.1, left.sets.2 | right.sets.2), ends: (left.ends.0 || right.ends.0, left.ends.1 || right.ends.1, left.ends.2 || right.ends.2))
        }

        func after(_ set: ByteSet) -> Opening { Opening(sets: (set, sets.0, sets.1), ends: (false, ends.0, ends.1)) }
    }

    private static let row = 257
    private let masks: [UInt8]
    private let later: Int

    init(_ node: HighlightNode, canStartText: Bool) {
        let masks = Self.masks(node, isAtStart: false)
        self.masks = canStartText ? masks + Self.masks(node, isAtStart: true) : masks
        later = canStartText ? masks.count : 0
    }

    private static func masks(_ node: HighlightNode, isAtStart: Bool) -> [UInt8] {
        var groups: [Opening] = []
        for (index, opening) in openings(node, [.anything], isAtStart, 0).enumerated() {
            if let same = groups.firstIndex(where: { $0.sets.0 == opening.sets.0 }) {
                groups[same] = groups[same] | opening
            } else if groups.count < UInt8.bitWidth {
                groups.append(opening)
            } else {
                groups[index % UInt8.bitWidth] = groups[index % UInt8.bitWidth] | opening
            }
        }
        var masks = [UInt8](repeating: 0, count: row * 3), common = [UInt8](repeating: 0, count: 3)
        for (index, group) in groups.enumerated() {
            for (place, set, isEnd) in [(0, group.sets.0, group.ends.0), (1, group.sets.1, group.ends.1), (2, group.sets.2, group.ends.2)] {
                let isMostly = set.count > 128
                if isMostly { common[place] |= 1 << UInt8(index) }
                (isMostly ? set.inverted : set).forEach { masks[place * row + $0] |= 1 << UInt8(index) }
                if isEnd { masks[place * row + 256] |= 1 << UInt8(index) }
            }
        }
        for place in 0 ..< 3 where common[place] != 0 {
            for index in place * row ..< place * row + 256 { masks[index] ^= common[place] }
        }
        return masks
    }

    var changesAtStart: Bool { later > 0 }

    @inline(__always)
    func skip(_ text: [UInt8], _ start: Int, _ end: Int) -> Int {
        var position = start
        while position < end {
            let first = masks[Int(text[position])]
            if first != 0, first & masks[Self.row + Int(text[position + 1])] & masks[2 * Self.row + Int(text[position + 2])] != 0 { break }
            position += 1
        }
        return position
    }

    @inline(__always)
    func canStart(_ text: [UInt8], _ position: Int, _ end: Int, isAtStart: Bool) -> Bool {
        let base = isAtStart ? later : 0
        let first = position < end ? Int(text[position]) : 256, second = position + 1 < end ? Int(text[position + 1]) : 256, third = position + 2 < end ? Int(text[position + 2]) : 256
        return masks[base + first] & masks[base + Self.row + second] & masks[base + 2 * Self.row + third] != 0
    }

    private static func openings(_ node: HighlightNode, _ follow: [Opening], _ isAtStart: Bool, _ depth: Int) -> [Opening] {
        switch node {
        case let .bytes(set): return [joined(follow).after(set)]
        case let .sequence(items): return items.reversed().reduce(follow) { openings($1, $0, isAtStart, depth) }
        case let .choice(items, _): return items.flatMap { openings($0, follow, isAtStart, depth) }
        case let .group(_, body), let .whole(body): return openings(body, follow, isAtStart, depth)
        case let .loop(body, least, most, _):
            guard most > 0 else { return follow }
            guard depth < 3 else { return [.anything] }
            let leaving = least > 0 ? [] : follow
            if most == 1 { return openings(body, follow, isAtStart, depth + 1) + leaving }
            var next = joined(follow)
            if case let .bytes(set) = body {
                for _ in 0 ..< 2 { next = next | next.after(set) }
                return [next.after(set)] + leaving
            }
            next = next | joined(openings(body, [.anything], isAtStart, depth + 1))
            return openings(body, [next], isAtStart, depth + 1) + leaving
        case .reference: return [.anything]
        case .textEnd: return [.end]
        case .lineEnd: return follow.map { Opening(sets: ($0.sets.0 & .separators, $0.sets.1, $0.sets.2), ends: $0.ends) }
        case .textStart: return isAtStart ? follow : []
        case let .look(.bytes(set), isNegative):
            return follow.map { Opening(sets: ($0.sets.0 & (isNegative ? set.inverted : set), $0.sets.1, $0.sets.2), ends: (isNegative && $0.ends.0, $0.ends.1, $0.ends.2)) }
        case .look, .lineStart, .wordEdge, .wordInside: return follow
        }
    }

    private static func joined(_ openings: [Opening]) -> Opening { openings.count == 1 ? openings[0] : openings.reduce(.nothing, |) }
}
