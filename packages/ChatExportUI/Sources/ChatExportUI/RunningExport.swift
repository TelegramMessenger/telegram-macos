
import SwiftSignalKit
import TelegramContext

extension AccountContextProtocol {
    var staysLoggedIn: Signal<Bool, NoError> {
        let id = account.id
        return sharedContext.activeAccounts |> map { $0.accounts.contains { $0.0 == id } } |> distinctUntilChanged |> deliverOnMainQueue
    }
}

final class RunningExport {
    final class Preparation {}

    private(set) var session: AnyObject?

    private let watch = MetaDisposable()

    func claim(_ session: AnyObject, while loggedIn: Signal<Bool, NoError> = .complete(), end: @escaping () -> Void = {}) -> Bool {
        if self.session != nil {
            return false
        }
        self.session = session
        watch.set((loggedIn |> filter { !$0 } |> take(1)).start(next: { [weak self, weak session] _ in
            end()
            if let session { self?.release(session) }
        }))
        return true
    }

    func release(_ session: AnyObject) {
        if self.session === session {
            self.session = nil
            watch.set(nil)
        }
    }
}

let runningExport = RunningExport()
