package struct PreviewDeletion {
    package let removed: Range<Int>
    private let sourceBounds: Range<Int>

    package static func offsets(location: Int, length: Int) -> Range<Int> {
        let (end, overflow) = location.addingReportingOverflow(max(0, length))
        return location..<(overflow ? Int.max : end)
    }

    package init?(_ range: Range<Int>, utf16Count: Int) {
        sourceBounds = 0..<utf16Count
        removed = range.clamped(to: sourceBounds)
        if removed.isEmpty { return nil }
    }

    package static func remove(_ range: Range<Int>, from text: inout String) -> Self? {
        guard let edit = Self(range, utf16Count: text.utf16.count),
              let start = text.utf16.index(text.startIndex, offsetBy: edit.removed.lowerBound).samePosition(in: text.unicodeScalars),
              let end = text.utf16.index(start, offsetBy: edit.removed.count).samePosition(in: text.unicodeScalars) else { return nil }
        text.unicodeScalars.removeSubrange(start..<end)
        return edit
    }

    package func remap(_ range: Range<Int>) -> Range<Int>? {
        func offset(_ index: Int) -> Int {
            index <= removed.lowerBound ? index : max(removed.lowerBound, index - removed.count)
        }
        let mark = range.clamped(to: sourceBounds)
        let result = offset(mark.lowerBound)..<offset(mark.upperBound)
        return result.isEmpty ? nil : result
    }
}
