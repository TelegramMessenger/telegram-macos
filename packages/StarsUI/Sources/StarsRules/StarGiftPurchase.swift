import SwiftSignalKit

package func starGiftPurchaseSignal<T, E>(count: Int, session: StarPurchaseSession, closesSessionOnCompletion: Bool = true, finished: @escaping () -> Void = {}, make: @escaping () -> Signal<T, E>) -> Signal<T, E>? {
    guard count > 0, let id = session.begin() else { return nil }
    let purchase = (1 ..< count).reduce(make()) { sent, _ in sent |> then(make()) } |> take(count)
    return Signal { subscriber in
        _ = purchase.startStandalone(next: { subscriber.putNext($0) }, error: { error in
            session.finish(id)
            finished()
            subscriber.putError(error)
        }, completed: {
            session.finish(id, paid: closesSessionOnCompletion)
            finished()
            subscriber.putCompletion()
        })
        return EmptyDisposable
    }
}
