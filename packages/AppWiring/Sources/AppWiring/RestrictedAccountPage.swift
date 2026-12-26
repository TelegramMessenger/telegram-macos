import InputDataUI
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

public final class RestrictedAccountPage {
    private let context: any AppAccountContext, screen: LoomScreenController, accounts = MetaDisposable()

    public static func isNeeded(for account: Account?) -> Signal<Bool, NoError> {
        guard let account else { return .single(false) }
        return TelegramEngine(account: account).accountData.simBindState() |> map { $0?.restricted == true } |> distinctUntilChanged
    }

    public init?(_ context: any AppAccountContext) {
        let id = context.account.id
        guard let content = context.window.contentHost, let screen = LoomScreens.controller("sessions.restricted", context: context) as? LoomScreenController else { return nil }
        (self.context, self.screen) = (context, screen)
        screen.isEmbeddedPage = true
        screen.loadViewIfNeeded(content.bounds)
        screen.view.autoresizingMask = [.width, .height]
        screen.viewWillAppear(false)
        content.attachSlot(screen.view, below: content.subhosts.first)
        screen.viewDidAppear(false)
        accounts.set((context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { [weak screen] _, accounts in
            screen?.set("alternatives", .list(accounts.filter { $0.account.id != id }.map {
                ["id": .string(String($0.account.id.int64)), "title": .string($0.peer.displayTitle)]
            }))
        }))
    }

    public func hide(_ hidden: Bool) { screen.view.isHidden = hidden }

    deinit {
        accounts.dispose()
        screen.viewWillDisappear(false)
        screen.view.removeFromSuperview()
        screen.viewDidDisappear(false)
    }
}
