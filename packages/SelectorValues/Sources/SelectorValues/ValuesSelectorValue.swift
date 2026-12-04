public struct ValuesSelectorValue <T> : Equatable where T : Equatable {
    public let localized: String
    public let value: T
    public init(localized: String, value: T) {
        self.localized = localized
        self.value = value
    }
}

public func ==<T>(lhs: ValuesSelectorValue<T>, rhs: ValuesSelectorValue<T>) -> Bool {
    return lhs.value == rhs.value
}
