import AppAnalytics
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import LoomCore; import LoomAppKit
import TelegramMediaImages

public func PaymentsReceiptController(context: any AccountContextProtocol, messageId: MessageId, invoice: TelegramMediaInvoice, analyticsContext: AnalyticsContext? = nil) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let preview = LoomMediaImages.invoice(context: context, invoice: invoice)
    var state = preview.state
    state["peerId"] = .string(String(messageId.peerId.toInt64()))
    state["messageId"] = .int(Int(messageId.id))
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let modal = LoomScreens.make(.bundled(id: "payments.receipt", bundle: .module), environment: environment, account: context, state: state, libraries: .standard, images: preview.images) as? LoomScreenModal
    modal?.analyticsContext = origin
    modal?.screen.analyticsContext = origin
    return modal
}
