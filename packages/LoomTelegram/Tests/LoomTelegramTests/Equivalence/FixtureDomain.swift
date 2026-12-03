import Foundation

enum FixtureDomain {
    static func cases<T: CaseIterable>(_ type: T.Type) -> [T] { Array(type.allCases) }
    static let booleans = [false, true]
    static let strings = ["", "Ada", String(repeating: "Long name ", count: 48), "\u{0645}\u{0631}\u{062D}\u{0628}\u{0627}"]
    static let pluralCounts = [0, 1, 2, 5, 21]
    static let yearBoundary = [Date(timeIntervalSince1970: 1_735_689_540), Date(timeIntervalSince1970: 1_735_689_660), Date(timeIntervalSince1970: 1_735_718_460)]
    static let timeZones = ["UTC", "America/Los_Angeles"]

    static func lists<T>(first: T, others: [T]) -> [[T]] {
        precondition(!others.isEmpty)
        return [[], [first], [first] + others]
    }

    static func product<A, B>(_ first: [A], _ second: [B]) -> [(A, B)] {
        first.flatMap { a in second.map { (a, $0) } }
    }
}
