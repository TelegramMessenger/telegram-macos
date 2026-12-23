import Foundation

final class WidgetHelperCondition {
    private let lock = NSLock()
    private var round = DispatchGroup()

    init() { round.enter() }

    deinit { round.leave() }

    func withLock<T>(_ body: () -> T) -> T { lock.withLock(body) }

    func broadcast() {
        round.leave()
        round = DispatchGroup()
        round.enter()
    }

    func wait(until deadline: DispatchTime) -> Bool {
        let round = self.round
        lock.unlock()
        defer { lock.lock() }
        return round.wait(timeout: deadline) == .success
    }
}
