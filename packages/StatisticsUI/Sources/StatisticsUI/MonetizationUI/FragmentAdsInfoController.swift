import ChatModeTypes
import InputDataUI
import LoomApp
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

public extension AppAction {
    static var monetizationAdMenuItems: AppAction<(EngineMessage, any ChatInteractionProtocol), Signal<[ContextMenuItem], NoError>> { .init("monetization.adMenuItems") }
}

public final class SponsoredAdMenu: LoomScreenLibrary {
    private weak var context: (any AccountContextProtocol)?
    private let message: EngineMessage
    private weak var interactions: (any ChatInteractionProtocol)?
    private let disposable = MetaDisposable()

    public init(context: any AccountContextProtocol, message: EngineMessage, interactions: any ChatInteractionProtocol) {
        self.context = context
        self.message = message
        self.interactions = interactions
    }

    deinit { disposable.dispose() }

    public func show(_ call: LoomCall) {
        guard let context, let interactions, let screen = call.ownerScreen, screen.account === context,
              let host = screen.hostModal, let anchor = screen.platformView?.popoverLocation("more") else { return }
        let items = (AppActions.perform(.monetizationAdMenuItems, context, (message, interactions)) ?? .single([])) |> take(1) |> deliverOnMainQueue
        disposable.set(items.start(next: { [weak screen, weak host] items in
            guard let view = screen?.platformView, let anchor = anchor(), let host, let window = host.modal?.window,
                  LoomModals.controllers(in: window).last === host else { return }
            view.showMenu(items, event: view.centeredMenuEvent(in: anchor))
        }))
    }
}
