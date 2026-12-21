public protocol IdentifiedEquatable: Equatable {
    var equalityId: AnyHashable { get }
}

extension IdentifiedEquatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.equalityId == rhs.equalityId
    }
}
