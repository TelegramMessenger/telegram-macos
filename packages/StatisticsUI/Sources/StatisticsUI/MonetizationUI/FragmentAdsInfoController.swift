import ChatModeTypes
import InputDataUI
import LoomCore
import LoomAppKit
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext

public extension AppAction where Input == (Message, any ChatInteractionProtocol), Output == Signal<[ContextMenuItem], NoError> {
    static var monetizationAdMenuItems: Self { .init("monetization.adMenuItems") }
}

public final class SponsoredAdMenu: LoomScreenLibrary {
    private weak var context: (any AccountContextProtocol)?
    private let message: Message
    private weak var interactions: (any ChatInteractionProtocol)?
    private let disposable = MetaDisposable()

    public init(context: any AccountContextProtocol, message: Message, interactions: any ChatInteractionProtocol) {
        self.context = context
        self.message = message
        self.interactions = interactions
    }

    deinit { disposable.dispose() }

    public func show(_ call: LoomCall) {
        guard let context, let interactions, let view = call.origin as? LoomView, let anchor = view.activeElement,
              let screen = LoomScreenController.owner(of: view), screen.account === context, let host = screen.hostModal else { return }
        let items = (AppActions.perform(.monetizationAdMenuItems, context, (message, interactions)) ?? .single([])) |> take(1) |> deliverOnMainQueue
        disposable.set(items.start(next: { [weak view, weak host, weak anchor] items in
            guard let view, let anchor, view.activeElement === anchor, let host, let window = host.modal?.window,
                  LoomModals.controllers(in: window).last === host else { return }
            view.showMenu(items)
        }))
    }
}
