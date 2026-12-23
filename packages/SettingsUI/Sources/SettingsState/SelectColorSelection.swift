package enum SelectColorSelection {
    package static func value<T>(_ input: String, current: T?, saved: T?, key: (T?) -> String, change: () -> T?) -> T? {
        if input == key(current) { return current }
        return input == key(saved) ? saved : change()
    }

    package static func gift<T>(_ input: String, current: T?, available: [T], id: KeyPath<T, Int64>) -> T? {
        if let current, String(current[keyPath: id]) == input { return current }
        return available.first { String($0[keyPath: id]) == input }
    }
}
