import Foundation
import SwiftSignalKit

private let globalStoryDisposable = MetaDisposable()

public func SetOpenStoryDisposable(_ disposable: Disposable?) {
    globalStoryDisposable.set(disposable)
}

public func trackStoryOpening(_ signal: Signal<Never, NoError>, update: @escaping (Bool) -> Void) {
    let show = DispatchWorkItem { update(true) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: show)
    let finish = { show.cancel(); update(false) }
    let disposable = (signal |> deliverOnMainQueue).start(completed: finish)
    SetOpenStoryDisposable(ActionDisposable {
        disposable.dispose()
        Queue.mainQueue().async(finish)
    })
}
