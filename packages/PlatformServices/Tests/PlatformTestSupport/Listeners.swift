import Foundation
import PlatformServices

public final class Listeners<Handler> {
    private let lock = NSLock()
    private var kept: [(id: Int, handler: Handler)] = []
    private var last = 0

    public init() {}

    public var all: [Handler] { lock.withLock { kept.map(\.handler) } }
    public var isEmpty: Bool { count == 0 }
    public var count: Int { lock.withLock { kept.count } }

    public func add(_ handler: Handler) -> PlatformObservation {
        let id = lock.withLock { () -> Int in
            last += 1
            kept.append((last, handler))
            return last
        }
        return PlatformBlockObservation { [weak self] in _ = self?.remove(id) }
    }

    private func remove(_ id: Int) -> Handler? {
        lock.withLock { kept.firstIndex { $0.id == id }.map { kept.remove(at: $0).handler } }
    }
}
