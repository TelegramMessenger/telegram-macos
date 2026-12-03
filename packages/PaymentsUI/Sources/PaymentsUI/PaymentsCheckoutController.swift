import AppAnalytics
import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public enum PaymentCheckoutCompletionStatus: String {
    case paid
    case cancelled
    case failed
}

public func PaymentsCheckoutController(context: any AccountContextProtocol, source: BotPaymentInvoiceSource, invoice: TelegramMediaInvoice, completion: ((PaymentCheckoutCompletionStatus) -> Void)? = nil) -> ModalViewController? {
    PaymentsCheckoutController(context: context, source: source, invoice: invoice, analyticsContext: Analytics.shared.unresolvedContext(), completion: completion)
}

public func PaymentsCheckoutController(context: any AccountContextProtocol, source: BotPaymentInvoiceSource, invoice: TelegramMediaInvoice, analyticsContext: AnalyticsContext, completion: ((PaymentCheckoutCompletionStatus) -> Void)? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let checkout = PaymentsCheckoutLoomLibrary.make(context: context, source: source, invoice: invoice, analyticsContext: analyticsContext, completion: completion)
    let modal = LoomScreens.make(.bundled(id: "payments.checkout", bundle: .module), environment: environment, account: context,
                                 state: checkout.state, libraries: checkout.libraries, images: checkout.images, onResult: checkout.onResult) as? LoomModalController
    modal?.analyticsContext = checkout.analyticsContext
    modal?.screen.analyticsContext = checkout.analyticsContext
    return modal
}
