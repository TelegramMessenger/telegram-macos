import AppAnalytics
import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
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

        libraries.implementSource("paymentsReceipt.state") { args, call, update in
            guard args[0].isTruthy else { return {} }
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.analyticsContext = origin
                screen.hostModal?.analyticsContext = origin
            }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            update(record(invoice: invoice, botTitle: "", receipt: nil))
            return loadReceipt(context: context, messageId: messageId, origin: origin) { receipt, peer in
                let details = PaymentsReceiptDetails(
                    invoice: receipt.invoice,
                    info: receipt.info,
                    shippingOption: receipt.shippingOption.map { .init(title: $0.title, prices: $0.prices) },
                    credentialsTitle: receipt.credentialsTitle,
                    tipAmount: receipt.tipAmount
                )
                update(record(invoice: invoice, botTitle: peer?.displayTitle ?? "", receipt: details))
            }
        }
        libraries.implementSource("paymentsReceipt.preview") { args, _, update in
            guard let lines = args[0].asList else { return {} }
            let (value, detectedLinks) = PaymentsReceiptLoomLibrary.linkRuns(lines)
            links = detectedLinks
            update(value)
            return {}
        }
        libraries.implement("paymentsReceipt.formatPhone") { args in
            let number = args[0].text
            return .string(AppActions.perform(.paymentsFormatPhoneNumber, context, number) ?? number)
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
            let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: value.botPaymentId))
            return peerOrigin.preservingPresentation(peer) |> map { (value, $0?._asPeer()) }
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

    static func linkRuns(_ lines: [Value]) -> (Value, [String: Any]) {
        var links: [String: Any] = [:]
        let executor = LinkHooks.shared.globalLinkExecutor()
        let runs = lines.map { line -> Value in
            let attributed = NSMutableAttributedString(string: line.text)
            LinkHooks.shared.detectLinks(attributed, [.Links])
            let string = attributed.string as NSString
            var runs: [Value] = []
            attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length)) { link, range, _ in
                var run: [String: Value] = ["text": .string(string.substring(with: range))]
                if let link, let url = executor.resolveLink(link), !url.isEmpty {
                    links[url] = link
                    run["link"] = .string(url)
                }
                runs.append(.record(run))
            }
            return .list(runs)
        }
        return (.list(runs), links)
    }

    static func record(invoice: TelegramMediaInvoice, botTitle: String, receipt: PaymentsReceiptDetails?) -> Value {
        let photo: Value = invoice.photo.map { photo in
            let size = photo.dimensions?.size
            return .record([
                "image": .string(LoomMediaImages.name(photoKey(photo))),
                "width": size.map { .double(Double($0.width)) } ?? .null,
                "height": size.map { .double(Double($0.height)) } ?? .null,
            ])
        } ?? .null

        return .record([
            "title": .string(invoice.title),
            "description": .string(invoice.description),
            "botTitle": .string(botTitle),
            "photo": photo,
            "receipt": receipt.map(receiptRecord) ?? .null,
        ])
    }

    private static func receiptRecord(_ receipt: PaymentsReceiptDetails) -> Value {
        func prices(_ prices: [BotPaymentPrice]) -> Value {
            .list(prices.map { .record(["label": .string($0.label), "amount": .int(Int($0.amount))]) })
        }
        let fields = receipt.invoice.requestedFields
        let info = receipt.info.map { info in
            Value.record([
                "address": info.shippingAddress.map { address in
                    .record([
                        "city": .string(address.city), "streetLine1": .string(address.streetLine1),
                        "streetLine2": .string(address.streetLine2), "state": .string(address.state),
                    ])
                } ?? .null,
                "name": info.name.map(Value.string) ?? .null,
                "email": info.email.map(Value.string) ?? .null,
                "phone": info.phone.map(Value.string) ?? .null,
            ])
        }
        return .record([
            "currency": .string(receipt.invoice.currency),
            "prices": prices(receipt.invoice.prices),
            "shipping": receipt.shippingOption.map { .record(["title": .string($0.title), "prices": prices($0.prices)]) } ?? .null,
            "tip": receipt.tipAmount.map { .int(Int($0)) } ?? .null,
            "credentialsTitle": .string(receipt.credentialsTitle),
            "requested": .record([
                "address": .bool(fields.contains(.shippingAddress)), "name": .bool(fields.contains(.name)),
                "email": .bool(fields.contains(.email)), "phone": .bool(fields.contains(.phone)),
            ]),
            "info": info ?? .null,
        ])
    }
}
