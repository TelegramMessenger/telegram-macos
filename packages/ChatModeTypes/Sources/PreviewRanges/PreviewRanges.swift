package struct PreviewEdits {
    package let ranges: [Range<Int>]
    package let indices: [Int]
    private let source: [UInt16]
    private let ends: [Int]

    package static func offsets(location: Int, length: Int) -> Range<Int> {
        let (end, overflow) = location.addingReportingOverflow(max(0, length))
        return location..<(overflow ? Int.max : end)
    }

    package init?(backToFront edits: [(range: Range<Int>, text: String)], in text: inout [UInt16]) {
        var free = 0..<text.count
        var ranges: [Range<Int>] = []
        var indices: [Int] = []
        for (index, edit) in edits.enumerated() {
            let range = edit.range.clamped(to: free)
            guard !range.isEmpty else { continue }
            ranges.append(range)
            indices.append(index)
            free = 0..<range.lowerBound
        }
        guard !ranges.isEmpty else { return nil }
        ranges.reverse()
        indices.reverse()
        let source = text
        var ends: [Int] = []
        var cursor = 0
        text.removeAll(keepingCapacity: true)
        for (index, range) in zip(indices, ranges) {
            text += source[cursor..<range.lowerBound]
            text += edits[index].text.utf16
            ends.append(text.count)
            cursor = range.upperBound
        }
        text += source[cursor...]
        self.ranges = ranges
        self.indices = indices
        self.source = source
        self.ends = ends
    }

    package static func remove(_ ranges: [Range<Int>], from text: inout String) -> PreviewEdits? {
        var units = Array(text.utf16)
        let whole = ranges.filter { ![$0.lowerBound, $0.upperBound].contains { units.indices.contains($0) && UTF16.isTrailSurrogate(units[$0]) } }
        guard let edits = PreviewEdits(backToFront: whole.reversed().map { ($0, "") }, in: &units) else { return nil }
        text = String(decoding: units, as: UTF16.self)
        return edits
    }

    package func original(_ range: Range<Int>) -> String {
        String(decoding: source[range], as: UTF16.self)
    }

    package func remap(_ range: Range<Int>) -> Range<Int>? {
        let mark = range.clamped(to: 0..<source.count)
        let result = offset(mark.lowerBound)..<offset(mark.upperBound)
        return result.isEmpty ? nil : result
    }

    package func remaining(_ range: Range<Int>) -> [Range<Int>] {
        Self.pieces(of: range.clamped(to: 0..<source.count), outside: ranges).map { offset($0.lowerBound)..<offset($0.upperBound) }
    }

    package static func pieces(of range: Range<Int>, outside cuts: [Range<Int>]) -> [Range<Int>] {
        var pieces: [Range<Int>] = []
        var lower = range.lowerBound
        for cut in cuts[position(in: cuts) { $0.upperBound <= lower }...] {
            guard cut.lowerBound < range.upperBound else { break }
            if lower < cut.lowerBound { pieces.append(lower..<cut.lowerBound) }
            lower = cut.upperBound
        }
        if lower < range.upperBound { pieces.append(lower..<range.upperBound) }
        return pieces
    }

    private func offset(_ index: Int) -> Int {
        let next = Self.position(in: ranges) { $0.lowerBound < index }
        return next == 0 ? index : ends[next - 1] + max(0, index - ranges[next - 1].upperBound)
    }

    private static func position(in ranges: [Range<Int>], where isBefore: (Range<Int>) -> Bool) -> Int {
        var candidates = 0..<ranges.count
        while !candidates.isEmpty {
            let middle = candidates.lowerBound + candidates.count / 2
            candidates = isBefore(ranges[middle]) ? middle + 1..<candidates.upperBound : candidates.lowerBound..<middle
        }
        return candidates.lowerBound
    }
}
