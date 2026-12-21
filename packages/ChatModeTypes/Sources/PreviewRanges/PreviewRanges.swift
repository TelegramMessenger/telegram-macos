package struct PreviewDeletion {
    package let removed: Range<Int>

    package init?(_ range: Range<Int>, utf16Count: Int) {
        removed = range.clamped(to: 0..<utf16Count)
        if removed.isEmpty { return nil }
    }

    package func remap(_ range: Range<Int>) -> Range<Int>? {
        func offset(_ index: Int) -> Int {
            index <= removed.lowerBound ? index : max(removed.lowerBound, index - removed.count)
        }
        let result = offset(range.lowerBound)..<offset(range.upperBound)
        return result.isEmpty ? nil : result
    }
}
