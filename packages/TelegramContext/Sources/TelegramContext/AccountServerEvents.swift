import Postbox
import SwiftSignalKit
import TelegramCore

func observeServer(loggedOut: Signal<Bool, NoError>, notices: Signal<[(text: String, isDropAuth: Bool)], NoError>, hasNewTerms: Signal<Bool, NoError>, logOut: @escaping () -> Void,
                   showTerms: @escaping () -> Void, showNotice: @escaping (_ text: String, _ logOut: (() -> Void)?) -> Void, ended: @escaping () -> Void) -> Disposable {
    let subscriptions = DisposableSet()
    subscriptions.add((hasNewTerms |> deliverOnMainQueue).start(next: { if $0 { showTerms() } }))
    subscriptions.add((loggedOut |> deliverOnMainQueue).start(next: { value in
        guard value else { return }
        logOut()
        ended()
    }))
    subscriptions.add((notices |> deliverOnMainQueue).start(next: { notices in
        for notice in notices { showNotice(notice.text, notice.isDropAuth ? logOut : nil) }
    }))
    return subscriptions
}

public extension AccountContextCore {
    func followServer(showTerms: @escaping () -> Void, showNotice: @escaping (_ text: String, _ logOut: (() -> Void)?) -> Void, ended: @escaping () -> Void = {}) -> Disposable {
        let id = account.id, manager = sharedContext.accountManager, subscriptions = DisposableSet()
        subscriptions.add(observeServer(loggedOut: account.loggedOut, notices: account.stateManager.displayAlerts, hasNewTerms: account.stateManager.termsOfServiceUpdate |> map { $0 != nil },
                                        logOut: { _ = logoutFromAccount(id: id, accountManager: manager, alreadyLoggedOutRemotely: false).start() },
                                        showTerms: showTerms, showNotice: showNotice, ended: ended))
        subscriptions.add(engine.peers.managedUpdatedRecentPeers().start())
        account.importableContacts.set(.single([:]))
        return subscriptions
    }
}
