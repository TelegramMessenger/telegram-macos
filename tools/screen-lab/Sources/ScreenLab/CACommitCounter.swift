import Foundation

enum CACommitCounter {
    private typealias Counter = @convention(c) () -> UInt32
    private static let counter: Counter? = dlopen(nil, RTLD_NOW)
        .flatMap { dlsym($0, "CAGetTransactionCounter") }
        .map { unsafeBitCast($0, to: Counter.self) }

    static var isAvailable: Bool { counter != nil }

    static func read() -> UInt32? { counter?() }

    static func commits(since start: UInt32?) -> Int? {
        guard let counter, let start else { return nil }
        return Int(counter() &- start)
    }
}
