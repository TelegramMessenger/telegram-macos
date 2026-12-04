public protocol ValueEquatable: Equatable {
    func isValueEqual(to other: Self) -> Bool
}

extension ValueEquatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.isValueEqual(to: rhs)
    }
}
