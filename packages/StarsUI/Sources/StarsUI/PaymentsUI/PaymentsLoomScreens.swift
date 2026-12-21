import AppAnalytics
import InputDataUI
import TelegramCore
import TelegramMediaImages

public enum PaymentsLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("payments.checkout", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let invoice: TelegramMediaInvoice = args.native("invoice") else { return nil }
            let source: BotPaymentInvoiceSource
            if let slug = args.state["slug"]?.asString { source = .slug(slug) }
            else if let value: BotPaymentInvoiceSource = args.native("source") { source = value }
            else { return nil }
            var origin: AnalyticsContext = args.native("analyticsContext") ?? Analytics.shared.unresolvedContext()
            if case let .message(id) = source { origin = origin.restricting(peerId: id.peerId) }
            let sheet = PaymentSheet(context: context, source: source, analytics: origin)
            let preview = LoomMediaImages.invoice(context: context, invoice: invoice)
            return LoomScreenConfiguration(state: preview.state, libraries: sheet.controls, images: preview.images, configure: { content in
                guard let modal = content as? LoomScreenModal else { return }
                _ = modal.screen.hostObject("paymentSheet") { sheet }
                modal.analyticsContext = sheet.analytics
                modal.screen.analyticsContext = sheet.analytics
                let lifetime = sheet.analytics.beginPresentation(), close = modal.onDeinit
                modal.onDeinit = { close?(); lifetime.end() }
                var deliver = modal.screen.onResult
                modal.screen.onResult = { result in
                    guard ["paid", "cancelled", "failed"].contains(result.text) else { return }
                    let delivery = sheet.analytics.beginPresentation()
                    defer { delivery.end() }
                    let callback = deliver
                    deliver = nil
                    callback?(result)
                }
            })
        }
        LoomScreenRegistry.register("payments.card", bundle: .module)
        LoomScreenRegistry.register("payments.selectmethod", bundle: .module)
        LoomScreenRegistry.register("payments.shippinginfo", bundle: .module)
        LoomScreenRegistry.register("payments.shippingmethod", bundle: .module)
    }
}
