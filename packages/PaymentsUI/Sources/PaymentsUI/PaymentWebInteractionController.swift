import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import InputDataUI

public enum PaymentWebInteractionIntent {
    case addPaymentMethod((BotCheckoutPaymentWebToken) -> Void)
    case externalVerification((Bool) -> Void)
}

public func PaymentWebInteractionController(context: any AccountContextProtocol, url: String, intent: PaymentWebInteractionIntent) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let web = PaymentWebLoomLibrary.make(url: url, intent: intent)
    return makePaymentWebModal(web, environment: environment, account: context)
}

func makePaymentWebModal(_ web: PaymentWebLoomLibrary.Screen, environment: LoomUIEnvironment, account: AnyObject?) -> LoomModalController? {
    LoomScreens.make(
        .bundled(id: "payments.web", bundle: .module),
        environment: environment,
        account: account,
        state: web.state,
        media: web.media,
        modal: { screen, interactions, size in
            PaymentWebModalController(screen, modalInteractions: interactions, size: size, session: web.session)
        },
        meta: web.meta
    ) as? LoomModalController
}

private final class PaymentWebModalController: LoomModalController {
    private let session: PaymentWebSession

    init(_ screen: LoomScreenController, modalInteractions: ModalInteractions?, size: NSSize, session: PaymentWebSession) {
        self.session = session
        super.init(screen, modalInteractions: modalInteractions, size: size)
    }

    override var shouldCloseAllTheSameModals: Bool { true }
    override var headerEdgeOnlyWhenActive: Bool { false }

    override func firstResponder() -> NSResponder? {
        session.webView ?? super.firstResponder()
    }

    override func returnKeyAction() -> KeyHandlerResult {
        .rejected
    }

    override func viewWillDisappear(_ animated: Bool) {
        session.finish()
        super.viewWillDisappear(animated)
    }

    override func measure(size: NSSize) {
        modal?.resize(with: NSSize(width: 380, height: min(size.height - 70, 500)), animated: false)
    }

    override func updateSize(_ animated: Bool) {
        guard let size = modal?.window.contentView?.frame.size else { return }
        measure(size: size)
    }
}
