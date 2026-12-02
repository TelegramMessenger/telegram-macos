import AppAnalytics
import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public func Star_PurschaseInApp(context: any AccountContextProtocol, invoice: TelegramMediaInvoice?, source: BotPaymentInvoiceSource, type: StarPurchaseType = .bot, completion: @escaping (StarPurchaseCompletionStatus) -> Void = { _ in }) -> ModalViewController? {
    Star_PurschaseInApp(context: context, invoice: invoice, source: source, type: type, analyticsContext: nil, completion: completion)
}

public func Star_PurschaseInApp(context: any AccountContextProtocol, invoice: TelegramMediaInvoice?, source: BotPaymentInvoiceSource, type: StarPurchaseType = .bot, analyticsContext: AnalyticsContext?, completion: @escaping (StarPurchaseCompletionStatus) -> Void = { _ in }) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let capabilities = StarPurchaseLoomLibrary.make(context: context, invoice: invoice, source: source, type: type, analyticsContext: analyticsContext, completion: completion) else { return nil }
    return LoomScreens.make(.bundled(id: "stars.purchase", bundle: .module), environment: environment, account: context,
                            libraries: capabilities.libraries, images: capabilities.images, modal: capabilities.modal, onResult: capabilities.onResult) as? ModalViewController
}
