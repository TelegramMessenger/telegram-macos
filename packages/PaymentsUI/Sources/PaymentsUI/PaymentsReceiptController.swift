import AppAnalytics
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public func PaymentsReceiptController(context: any AccountContextProtocol, messageId: MessageId, invoice: TelegramMediaInvoice, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let (libraries, images) = PaymentsReceiptLoomLibrary.make(context: context, messageId: messageId, invoice: invoice, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "payments.receipt", bundle: .module), environment: environment, account: context, libraries: libraries, images: images) as? ModalViewController
}
