import Foundation
import SwiftSignalKit

public final class LatestValue<Value> {
    private let lock = NSLock()
    private var subscribers: Bag<Subscriber<Value, NoError>>?
    private var current: Value?
    private var revision = 0
    private var delivered = 0
    private var isClosed = false

    public init(_ value: Value? = nil) { current = value }

    public func locked<Result>(_ body: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public func publish(closing: Bool = false, _ next: (Value?) -> Value?) {
        lock.lock()
        let previous = current
        guard let value = next(previous) else { return lock.unlock() }
        (current, isClosed) = (value, closing || isClosed)
        revision += 1
        let revision = self.revision
        let targets = subscribers?.copyItems() ?? []
        lock.unlock()
        withExtendedLifetime(previous) {}

        guard !targets.isEmpty else { return }
        Queue.mainQueue().async { [self] in
            guard revision > delivered else { return }
            delivered = revision
            for target in targets {
                guard delivered == revision, closing || !locked({ isClosed }) else { return }
                target.putNext(value)
            }
        }
    }

    public func subscribe(_ subscriber: Subscriber<Value, NoError>) -> Disposable {
        let (value, revision, index) = locked { () -> (Value?, Int, Int) in
            let subscribers = self.subscribers ?? Bag()
            self.subscribers = subscribers
            return (current, self.revision, subscribers.add(subscriber))
        }
        if let value {
            Queue.mainQueue().async { [self] in
                if revision >= delivered { subscriber.putNext(value) }
            }
        }
        return ActionDisposable { [weak self] in
            self?.locked { self?.subscribers?.remove(index) }
        }
    }
}
