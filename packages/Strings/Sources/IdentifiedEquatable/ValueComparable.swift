public protocol ValueComparable: Comparable {
    func isValueLess(than other: Self) -> Bool
}

extension ValueComparable {
    public static func < (lhs: Self, rhs: Self) -> Bool {
        return lhs.isValueLess(than: rhs)
    }
}
