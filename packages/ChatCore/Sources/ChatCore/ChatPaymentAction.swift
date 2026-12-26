import AppAnalytics
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import Foundation; import LoomCore; import LoomUI; import PlatformServices

public final class ChatPaidMediaPurchase {
    private let active = Atomic(value: false)
    private let request = MetaDisposable()

    public init() {}

    public func open(context: any AccountContextProtocol, messageId: MessageId, image: TelegramMediaImage, photoCount: Int, videoCount: Int, analyticsContext: AnalyticsContext, progress: LoomSpinnerBinding? = nil) {
        guard !active.swap(true) else { return }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let pending = MetaDisposable()
        request.set(pending)
        var receivedInvoice = false
        let invoice = context.engine.payments.fetchBotPaymentInvoice(source: .message(messageId)) |> take(1) |> deliverOnMainQueue
        let signal = withLoomSpinner(invoice, progress: progress, window: context.window) |> afterDisposed { [weak self] in
            Queue.mainQueue().async { if !receivedInvoice { _ = self?.active.swap(false) } }
        }
        pending.set(origin.preservingPresentation(signal).start(next: { [weak self] invoice in
            guard let self else { return }
            receivedInvoice = true
            guard let controller = LoomScreens.modal("stars.purchase", context: context, state: ["photoCount": .int(photoCount), "videoCount": .int(videoCount)], native: ["invoice": invoice, "source": BotPaymentInvoiceSource.message(messageId), "image": image, "analyticsContext": origin]) else {
                _ = self.active.swap(false)
                return
            }
            let lifetime = origin.beginPresentation()
            let onDeinit = controller.onDeinit
            controller.onDeinit = { [weak self] in
                let delivery = origin.beginPresentation()
                defer { delivery.end(); lifetime.end() }
                onDeinit?()
                _ = self?.active.swap(false)
            }
            LoomScreens.present(controller, for: context.window)
        }, error: { [weak self] _ in
            guard let self else { return }
            _ = self.active.swap(false)
            LoomAppUI.toast(L.payments.invoiceNotExists, for: context.window)
        }, completed: { [weak self] in
            if !receivedInvoice { _ = self?.active.swap(false) }
        }))
    }

    deinit {
        request.dispose()
    }
}

func openChatMessagePayment(context: any AccountContextProtocol, messageId: MessageId, invoice: TelegramMediaInvoice, analyticsContext: AnalyticsContext) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: analyticsContext)
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    if let receiptMessageId = invoice.receiptMessageId {
        withChatPresentation(context, receiptMessageId.peerId, inherited: origin) { showPaymentReceipt(receiptMessageId, invoice: invoice, context: context, analyticsContext: $0) }
    } else if invoice.currency == XTR {
        LoomScreens.present("stars.purchase", context: context, native: ["invoice": invoice, "source": BotPaymentInvoiceSource.message(messageId), "analyticsContext": origin])
    } else {
        withChatPresentation(context, messageId.peerId, inherited: origin) { analytics in
            LoomScreens.present("payments.checkout", context: context, native: ["source": BotPaymentInvoiceSource.message(messageId), "invoice": invoice, "analyticsContext": analytics])
        }
    }
}
