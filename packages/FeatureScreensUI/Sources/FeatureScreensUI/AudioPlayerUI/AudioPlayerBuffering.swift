import RangeSet

func audioPlayerBufferingRanges(_ ranges: RangeSet<Int64>, size: Int64) -> [[Double]] {
    guard size > 0 else { return [] }
    let result = ranges.ranges.compactMap { range -> [Double]? in
        let lower = max(0, min(size, range.lowerBound)), upper = max(0, min(size, range.upperBound))
        return lower < upper ? [Double(lower) / Double(size), Double(upper) / Double(size)] : nil
    }
    return result == [[0, 1]] ? [] : result
}
