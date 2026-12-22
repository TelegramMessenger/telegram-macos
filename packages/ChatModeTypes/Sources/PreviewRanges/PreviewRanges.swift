package struct PreviewDeletion {
    package let removed: Range<Int>
    private let sourceBounds: Range<Int>

    package init?(_ range: Range<Int>, utf16Count: Int) {
        sourceBounds = 0..<utf16Count
        removed = range.clamped(to: sourceBounds)
        if removed.isEmpty { return nil }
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
