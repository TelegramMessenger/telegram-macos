import Postbox
import SwiftSignalKit

public final class Uploads {
    public var changed: ((_ settled: Bool) -> Void)?
    private var shares: [MessageId: Double] = [:]
    private var finished = Set<MessageId>()
    private let disposable = MetaDisposable()

    public init(_ active: Signal<[MessageId: Float], NoError>) {
        disposable.set((active |> deliverOnMainQueue).start(next: { [weak self] active in
            guard let self else { return }
            let old = self.shares
            self.shares = active.mapValues { (Double($0) * 100).rounded(.down) / 100 }
            self.finished.formUnion(Set(old.keys).subtracting(active.keys))
            self.finished.subtract(active.keys)
            if self.shares != old { self.changed?(self.shares.keys != old.keys) }
        }))
    }

    deinit { disposable.dispose() }

    public func share(_ id: MessageId) -> Double { shares[id] ?? (finished.contains(id) ? 1 : 0) }
}
