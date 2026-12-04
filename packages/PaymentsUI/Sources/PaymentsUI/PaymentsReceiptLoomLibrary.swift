import AppAnalytics
import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

struct PaymentsReceiptDetails {
    struct Shipping {
        let title: String
        let prices: [BotPaymentPrice]
    }

    let invoice: BotPaymentInvoice
    let info: BotPaymentRequestedInfo?
    let shippingOption: Shipping?
    let credentialsTitle: String
    let tipAmount: Int64?
}

enum PaymentsReceiptLoomLibrary {
    static func make(context: any AccountContextProtocol, messageId: MessageId, invoice: TelegramMediaInvoice, analyticsContext: AnalyticsContext?) -> (LoomLibraries, LoomMediaImages) {
        let libraries = LoomLibraries([LoomTelegramLibraries.paymentsReceipt])
        let images = images(account: context.account, invoice: invoice)
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        var links: [String: Any] = [:]

        func publish(botTitle: String, receipt: PaymentsReceiptDetails?, update: (Value) -> Void) {
            let (value, detectedLinks) = record(invoice: invoice, botTitle: botTitle, receipt: receipt, context: context)
            links = detectedLinks
            update(value)
        }

        libraries.implementSource("paymentsReceipt.state") { args, call, update in
            guard args[0].isTruthy else { return {} }
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.analyticsContext = origin
                screen.hostModal?.analyticsContext = origin
            }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            publish(botTitle: "", receipt: nil, update: update)
            return loadReceipt(context: context, messageId: messageId, origin: origin) { receipt, peer in
                let details = PaymentsReceiptDetails(
                    invoice: receipt.invoice,
                    info: receipt.info,
                    shippingOption: receipt.shippingOption.map { .init(title: $0.title, prices: $0.prices) },
                    credentialsTitle: receipt.credentialsTitle,
                    tipAmount: receipt.tipAmount
                )
                publish(botTitle: peer?.displayTitle ?? "", receipt: details, update: update)
            }
        }
        libraries.implementAction("paymentsReceipt.openLink") { args, _ in
            guard let link = links[args[0].text] else { return }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            LinkHooks.shared.globalLinkExecutor().processURL(link)
        }
        libraries.linkValue = { links[$0] }
        return (libraries, images)
    }

    static func loadReceipt(context: any AccountContextProtocol, messageId: MessageId, origin: AnalyticsContext, update: @escaping (BotPaymentReceipt, Peer?) -> Void) -> () -> Void {
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let receipt: Signal<BotPaymentReceipt, NoError> = context.engine.payments.requestBotPaymentReceipt(messageId: messageId) |> take(1) |> `catch` { _ in .complete() }
        let receiptAndPeer = receipt |> mapToSignal { value -> Signal<(BotPaymentReceipt, Peer?), NoError> in
            let peerOrigin = origin.restricting(peerId: value.botPaymentId)
            let delivery = peerOrigin.beginPresentation()
            defer { delivery.end() }
            return peerOrigin.preservingPresentation(context.account.postbox.transaction { $0.getPeer(value.botPaymentId) }) |> map { (value, $0) }
        }
        let disposable = origin.preservingPresentation(receiptAndPeer |> deliverOnMainQueue).start(next: { receipt, peer in
            update(receipt, peer)
        })
        return { disposable.dispose() }
    }

    static func images(account: Account, invoice: TelegramMediaInvoice) -> LoomMediaImages {
        let images = LoomMediaImages()
        if let photo = invoice.photo {
            let item = LoomMediaImages.Item(media: photo, dimensions: nil, signal: { scale in
                let image = chatMessageWebFilePhoto(account: account, photo: photo, scale: scale)
                let fetch = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: photo.resource))
                return Signal { subscriber in
                    let loads = DisposableSet()
                    loads.add(image.start(next: subscriber.putNext, completed: subscriber.putCompletion))
                    loads.add(fetch.start())
                    return loads
                }
            })
            images.update([photoKey(photo): item])
        }
        return images
    }

    private static func photoKey(_ photo: TelegramMediaWebFile) -> String {
        "invoice-\(photo.resource.id.hashValue)"
    }

    static func record(invoice: TelegramMediaInvoice, botTitle: String, receipt: PaymentsReceiptDetails?, context: any AccountContextProtocol) -> (Value, [String: Any]) {
        var links: [String: Any] = [:]
        let executor = LinkHooks.shared.globalLinkExecutor()
        let spans = [
            (invoice.title + "\n", "medium", "text"),
            (invoice.description + "\n", "regular", "text"),
            (botTitle, "regular", "secondary"),
        ].flatMap { text, weight, color -> [Value] in
            let attributed = NSMutableAttributedString(string: text)
            LinkHooks.shared.detectLinks(attributed, [.Links])
            let string = attributed.string as NSString
            var spans: [Value] = []
            attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length)) { link, range, _ in
                var span: [String: Value] = ["text": .string(string.substring(with: range)), "weight": .string(weight), "color": .string(color)]
                if let link, let url = executor.resolveLink(link), !url.isEmpty {
                    links[url] = link
                    span["link"] = .string(url)
                }
                spans.append(.record(span))
            }
            return spans
        }

        let photo: Value = invoice.photo.map { photo in
            let size = photo.dimensions?.size ?? CGSize(width: 200, height: 200)
            return .record(["image": .string(LoomMediaImages.name(photoKey(photo))), "width": .double(Double(size.width)), "height": .double(Double(size.height))])
        } ?? .null

        return (.record([
            "spans": .list(spans),
            "photo": photo,
            "receipt": receipt.map { receiptRecord($0, context: context) } ?? .null,
        ]), links)
    }

    private static func receiptRecord(_ receipt: PaymentsReceiptDetails, context: any AccountContextProtocol) -> Value {
        let fields = receipt.invoice.requestedFields
        let info = receipt.info
        var details: [Value] = []

        func append(_ id: String, _ titleKey: String, _ value: String) {
            details.append(.record(["id": .string(id), "titleKey": .string(titleKey), "value": .string(value)]))
        }

        append("checkout_payment_method", "Checkout.PaymentMethod", receipt.credentialsTitle)
        if fields.contains(.shippingAddress) {
            let address = info?.shippingAddress.map {
                [$0.city, $0.streetLine1, $0.streetLine2, $0.state].filter { !$0.isEmpty }.joined(separator: ", ")
            }
            append("checkout_shipping_info", "Checkout.ShippingAddress", address ?? "")
        }
        if let shipping = receipt.shippingOption {
            append("checkout_flex_shipping", "Checkout.ShippingMethod", shipping.title)
        }
        if fields.contains(.name) {
            append("checkout_name", "Checkout.Name", info?.name ?? "")
        }
        if fields.contains(.email) {
            append("checkout_email", "Checkout.Email", info?.email ?? "")
        }
        if fields.contains(.phone) {
            let phone = info?.phone ?? ""
            append("checkout_phone_number", "Checkout.Phone", AppActions.perform(.paymentsFormatPhoneNumber, context, phone) ?? phone)
        }

        let prices = receipt.invoice.prices + (receipt.shippingOption?.prices ?? [])
        return .record([
            "currency": .string(receipt.invoice.currency),
            "prices": .list(prices.map { .record(["label": .string($0.label), "amount": .int(Int($0.amount))]) }),
            "tip": receipt.tipAmount.map { .int(Int($0)) } ?? .null,
            "details": .list(details),
        ])
    }
}
