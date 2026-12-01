import Foundation
import SwiftSignalKit

func starGiftPurchaseSignal<T, E>(count: Int, session: StarPurchaseSession, closesSessionOnCompletion: Bool = true, make: @escaping () -> Signal<T, E>) -> Signal<T, E>? {
    guard count > 0, let id = session.begin() else {
        return nil
    }
    var combined = make()
    for _ in 1 ..< count {
        combined = combined |> then(make())
    }
    let purchase = combined |> take(count)
    return Signal { subscriber in
        let disposable = purchase.start(next: { value in
            subscriber.putNext(value)
        }, error: { error in
            session.finish(id)
            subscriber.putError(error)
        }, completed: {
            session.finish(id, paid: closesSessionOnCompletion)
            subscriber.putCompletion()
        })
        return ActionDisposable {
            disposable.dispose()
            session.finish(id)
        }
    }
}
