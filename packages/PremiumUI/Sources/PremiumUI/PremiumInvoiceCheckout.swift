import AppAnalytics
import FeatureNavigation
import InputDataUI
import LoomCore
import SceneEffects
import SwiftSignalKit
import TelegramContext

func premiumInvoiceCheckout(context: any AccountContextProtocol, slug: String, analyticsContext: AnalyticsContext, call: LoomCall, paid: @escaping () -> Void) {
    let presentation = analyticsContext.beginPresentation()
    defer { presentation.end() }
    let invoice = context.engine.payments.fetchBotPaymentInvoice(source: .slug(slug)) |> take(1) |> deliverOnMainQueue
    let shown = analyticsContext.preservingPresentation(invoice) |> map { invoice -> Void in
        LoomScreens.present("payments.checkout", context: context, state: ["slug": .string(slug)], native: ["invoice": invoice, "analyticsContext": analyticsContext], onResult: { result in
            if result == "paid" { PlayConfetti(for: context.hostWindow); paid() }
        })
    }
    call.complete(shown, error: { _ in .string("invoiceMissing") })
}
