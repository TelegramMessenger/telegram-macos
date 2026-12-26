import ChatCore
import ChatMessageContent
import SceneEffects
import WalletUI
import WalletContext
import InputDataUI
import TelegramContext

func installChatInputUIHooks() {
    guard #available(macOS 10.15, *) else { return }
    AppActions.register(.chatInputPresentWalletSend) { context, input in
        let (chatInteraction, recipient, flyIntoChat, region) = input
        let peerId = switch recipient {
        case let .peer(user): user.id
        case .address: chatInteraction.peerId
        }
        let origin = chatInteraction.captureAnalyticsContext().restricting(peerId: peerId)
        guard let walletContext = (context as! AccountContext).walletContext else {
            return
        }
        let presentation = origin.beginPresentation()
        var acceptedTransferAnimation = false
        let willStart: ((String) -> Void)? = !flyIntoChat ? nil : { [weak chatInteraction] id in
            let presentation = origin.beginPresentation()
            withExtendedLifetime(presentation) { chatInteraction?.walletTransferAnimation?.prepare(id: id) }
        }
        let animation: ((String, DiamondFlight?) -> Bool)? = !flyIntoChat ? nil : { [weak chatInteraction] id, source in
            let presentation = origin.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            acceptedTransferAnimation = chatInteraction?.walletTransferAnimation?.receive(id: id, source: source) ?? false
            return acceptedTransferAnimation
        }
        let completed: () -> Void = { [weak chatInteraction] in
            let presentation = origin.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            if !acceptedTransferAnimation {
                chatInteraction?.scrollToLatest(true)
            }
        }
        let modal: ModalPresentable?
        switch recipient {
        case let .peer(peer):
            modal = LoomScreens.modal("wallet.send", context: context, native: ["wallet": walletContext, "peer": peer, "animation": animation as Any, "willStart": willStart as Any, "completed": completed])
        case let .address(address):
            modal = LoomScreens.modal(WalletLoomScreens.transferScreen(address), context: context, state: ["initialAddress": .string(address)], native: ["wallet": walletContext])
        }
        guard let controller = modal else {
            presentation.end()
            return
        }
        controller.analyticsContext = origin
        (controller as? LoomScreenModal)?.screen.analyticsContext = origin
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            presentation.end()
        }
        LoomScreens.present(controller, for: context.window, source: region.map { .region($0) } ?? .automatic)
    }
}
