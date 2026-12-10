import AppKit
import AppAnalytics
import InlineStickerLayer
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SceneEffects
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

enum StarPurchaseLoomLibrary {
    struct Capabilities {
        let libraries: LoomLibraries
        let images: LoomPeerAvatars
        let onResult: (Value) -> Void
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
    }

    static func make(context: any AccountContextProtocol, invoice: TelegramMediaInvoice?, source: BotPaymentInvoiceSource, type: StarPurchaseType, analyticsContext: AnalyticsContext?, completion: @escaping (StarPurchaseCompletionStatus) -> Void) -> Capabilities? {
        guard let request = Request(invoice: invoice, type: type) else { return nil }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let checkout = Checkout(context: context, source: source, request: request, origin: origin, completion: completion)
        let images = artwork(context: context, request: request)
        let libraries = LoomLibraries([LoomTelegramLibraries.starPurchase])
        libraries.implementSource("starPurchase.checkout") { _, call, update in
            checkout.observe(call: call, images: images, update: update)
        }
        libraries.implementAction("starPurchase.topUp") { args, call in
            checkout.topUp(event: args[0].text, call: call)
        }
        libraries.implementAction("starPurchase.pay") { args, call in
            checkout.pay(event: args[0].text, call: call)
        }
        libraries.implementAction("starPurchase.dismiss") { _, _ in
            checkout.dismiss()
        }
        libraries.implementAction("starPurchase.celebrate") { _, call in
            PlayConfetti(for: checkout.window(call), stars: true)
        }
        let analytics = checkout.analyticsOrigin
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, size in
            screen.analyticsContext = analytics
            screen.onClose = { [weak screen] in
                screen?.handle("closed")
            }
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            modal.analyticsContext = analytics
            return modal
        }
        return Capabilities(libraries: libraries, images: images, onResult: checkout.deliver, modal: modal)
    }

    private struct Request {
        let count: Int64
        let title: String
        let invoice: TelegramMediaInvoice?
        let type: StarPurchaseType

        init?(invoice: TelegramMediaInvoice?, type: StarPurchaseType) {
            self.invoice = invoice
            self.type = type
            if let invoice {
                count = invoice.totalAmount
                title = invoice.title
            } else if case let .subscription(invite) = type, let pricing = invite.subscriptionPricing {
                count = pricing.amount.value
                title = invite.title
            } else {
                return nil
            }
        }

        func value(peer: EnginePeer, balance: StarsAmount, localizationRevision: Int = 0) -> Value {
            let kind: String
            let photos: Int
            let videos: Int
            switch type {
            case .bot:
                kind = "bot"
                (photos, videos) = (0, 0)
            case let .paidMedia(_, count):
                kind = "paidMedia"
                (photos, videos) = (count.photoCount, count.videoCount)
            case .subscription:
                kind = "subscription"
                (photos, videos) = (0, 0)
            case .botSubscription:
                kind = "botSubscription"
                (photos, videos) = (0, 0)
            }
            return .record([
                "kind": .string(kind),
                "item": .string(title),
                "merchant": merchantData(peer),
                "localizationRevision": .int(localizationRevision),
                "count": .int(Int(count)),
                "photos": .int(photos),
                "videos": .int(videos),
                "balance": .int(Int(balance.value)),
                "balanceNanos": .int(Int(balance.nanos)),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "invoiceHasPhoto": .bool(invoice?.photo != nil),
                "badgeSize": kind == "botSubscription" ? {
                    let size = StarPurchaseLoomLibrary.badgeSize("\(count)")
                    return .record(["width": .double(Double(size.width)), "height": .double(Double(size.height))])
                }() : .null,
            ])
        }

        private func merchantData(_ peer: EnginePeer) -> Value {
            switch peer {
            case let .user(user):
                return .record([
                    "kind": .string("user"),
                    "isAnonymous": .bool(user.id.isAnonymousSavedMessages),
                    "firstName": user.firstName.map(Value.string) ?? .null,
                    "lastName": user.lastName.map(Value.string) ?? .null,
                    "phone": user.phone.map(Value.string) ?? .null,
                ])
            case let .legacyGroup(group):
                return .record(["title": .string(group.title)])
            case let .channel(channel):
                return .record(["title": .string(channel.title)])
            case let .community(community):
                return .record(["title": .string(community.title)])
            case .secretChat:
                return .null
            }
        }
    }

    private static func badgeLayout(_ text: String) -> (TextNodeLayout, TextNode, NSSize) {
        let attr = NSAttributedString.initialize(string: text, color: .white, font: .avatar(.small))
        let layout = TextNode.layoutText(maybeNode: nil, attr, nil, 1, .middle, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
        let size = NSMakeSize(layout.0.size.width + 16, layout.0.size.height + 7)
        return (layout.0, layout.1, NSMakeSize(max(size.width, size.height), size.height))
    }

    private static func badgeSize(_ text: String) -> NSSize {
        badgeLayout(text).2
    }

    private static func badgeImage(_ text: String, scale: CGFloat) -> CGImage? {
        let (layout, node, size) = badgeLayout(text)
        return generateImage(size, scale: scale, rotatedContext: { size, ctx in
            let rect = NSRect(origin: .zero, size: size)
            ctx.clear(rect)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
            ctx.setFillColor(theme.colors.background.cgColor)
            ctx.fillPath()
            let inner = rect.insetBy(dx: 2, dy: 2)
            ctx.addPath(CGPath(roundedRect: inner, cornerWidth: inner.height / 2, cornerHeight: inner.height / 2, transform: nil))
            ctx.setFillColor(NSColor(0xFFAC04).cgColor)
            ctx.fillPath()
            node.draw(NSMakeRect(round((size.width - layout.size.width) / 2), round((size.height - layout.size.height) / 2), layout.size.width, layout.size.height), in: ctx, backingScaleFactor: scale, backgroundColor: .clear)
        })
    }

    private static func artwork(context: any AccountContextProtocol, request: Request) -> LoomPeerAvatars {
        let account = context.account
        let icons = LoomImagePipeline()
        icons.register("emoji:starsPurchaseBalance") { _, size, _, update in
            let file = starsBundleStickerFile("star_currency_new")
            var sticker: InlineStickerItemLayer? = InlineStickerItemLayer(account: account, inlinePacksContext: nil, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown), size: size, playPolicy: .onceEnd, textColor: theme.colors.text, contentDidUpdate: { image in
                update(image, false)
            })
            sticker?.isPlayable = true
            return { sticker?.isPlayable = false; sticker = nil }
        }
        icons.register("starsPurchaseBadge:") { name, _, scale, update in
            update(badgeImage(String(name.dropFirst("starsPurchaseBadge:".count)), scale: scale), true)
            return nil
        }
        icons.register("emoji:starsPurchasePay") { _, size, scale, update in
            guard size.width > 0, size.height > 0, let icon = NSImage(named: XTR_ICON)?.precomposed(theme.colors.underSelectedColor) else {
                update(nil, true)
                return nil
            }
            let iconSize = NSMakeSize(CGFloat(icon.width) / System.backingScale, CGFloat(icon.height) / System.backingScale)
            update(generateImage(size, contextGenerator: { size, ctx in
                ctx.clear(NSRect(origin: .zero, size: size))
                ctx.draw(icon, in: NSMakeRect(floorToScreenPixels(scale, (size.width - iconSize.width) / 2), floorToScreenPixels(scale, (size.height - iconSize.height) / 2), iconSize.width, iconSize.height))
            }, scale: scale), true)
            return nil
        }
        let media = LoomMediaImages(fallback: icons)
        if case let .paidMedia(image, _) = request.type {
            media.update(["starsPurchase": .init(media: image, dimensions: image.representationForDisplayAtSize(PixelDimensions(100, 100))?.dimensions.size, usesSharedCache: false, signal: { scale in
                chatMessagePhoto(account: account, imageReference: .standalone(media: image), scale: scale)
            })])
        } else if let photo = request.invoice?.photo, let invoice = request.invoice {
            media.update(["starsPurchase": .init(media: invoice, dimensions: photo.dimensions?.size, signal: { scale in
                Signal { subscriber in
                    let fetch = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: photo.resource)).start()
                    let image = chatMessageWebFilePhoto(account: account, photo: photo, scale: scale).start(next: subscriber.putNext, completed: subscriber.putCompletion)
                    return ActionDisposable {
                        image.dispose()
                        fetch.dispose()
                    }
                }
            })])
        }
        return LoomPeerAvatars(account: account, fallback: media)
    }

    private final class Checkout {
        private let context: any AccountContextProtocol
        private let source: BotPaymentInvoiceSource
        private let request: Request
        private let origin: AnalyticsContext
        private let completion: (StarPurchaseCompletionStatus) -> Void
        private let session = StarPurchaseSession()
        private let data = MetaDisposable()
        private var peer: EnginePeer?
        private var balance: StarsAmount?
        private var formId: Int64?
        private var delivered = false
        private weak var localization: TelegramLocalization?
        private var localizationRevision = 0

        var analyticsOrigin: AnalyticsContext { origin }

        init(context: any AccountContextProtocol, source: BotPaymentInvoiceSource, request: Request, origin: AnalyticsContext, completion: @escaping (StarPurchaseCompletionStatus) -> Void) {
            self.context = context
            self.source = source
            self.request = request
            if case let .message(id) = source {
                self.origin = origin.restricting(peerId: id.peerId)
            } else {
                self.origin = origin
            }
            self.completion = completion
        }

        deinit {
            data.dispose()
        }

        func observe(call: LoomCall, images: LoomPeerAvatars, update: @escaping (Value) -> Void) -> () -> Void {
            guard session.isOpen else { return {} }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let subscriptions = DisposableSet()
            data.set(subscriptions)
            var unavailable = false
            let publish = { [weak self] in
                guard let self, self.session.isOpen, !unavailable else { return }
                guard let peer = self.peer, let balance = self.balance, self.formId != nil else {
                    update(.null)
                    return
                }
                images.update([peer._asPeer()])
                let localization = appCurrentLanguage
                if self.localization !== localization {
                    self.localization = localization
                    self.localizationRevision += 1
                }
                update(self.request.value(peer: peer, balance: balance, localizationRevision: self.localizationRevision))
            }
            let fail = { [weak self] in
                guard self?.session.isOpen == true else { return }
                unavailable = true
                update(.record(["unavailable": .bool(true)]))
            }
            let stars = context.starsContext
            stars.load(force: true)
            subscriptions.add(origin.preservingPresentation(stars.state |> deliverOnMainQueue).start(next: { [weak self] state in
                self?.balance = state?.balance
                publish()
            }))

            if case let .subscription(invite) = request.type {
                let photo = invite.photoRepresentation.map { [$0] } ?? []
                peer = EnginePeer(TelegramUser(id: .init(0), accessHash: nil, firstName: invite.title, lastName: nil, username: nil, phone: nil, photo: photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: invite.nameColor.map { .preset($0) }, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
                formId = invite.subscriptionFormId
                if formId == nil { fail() } else { publish() }
            } else {
                var receivedForm = false
                let form = context.engine.payments.fetchBotPaymentForm(source: source, themeParams: nil)
                subscriptions.add(origin.preservingPresentation(form |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak subscriptions] value in
                    guard let self, self.session.isOpen else { return }
                    receivedForm = true
                    self.formId = value.id
                    let merchant: PeerId?
                    if let paymentBot = value.paymentBotId {
                        merchant = paymentBot
                    } else if case let .message(messageId) = self.source {
                        merchant = messageId.peerId
                    } else {
                        merchant = nil
                    }
                    guard let merchant else { fail(); return }
                    let peerOrigin = self.origin.restricting(peerId: merchant)
                    let peer = self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: merchant))
                    subscriptions?.add(peerOrigin.preservingPresentation(peer |> deliverOnMainQueue).start(next: { [weak self] peer in
                        self?.peer = peer
                        publish()
                    }))
                }, error: { _ in fail() }, completed: {
                    if !receivedForm { fail() }
                }))
            }
            return { subscriptions.dispose() }
        }

        func window(_ call: LoomCall) -> Window {
            ((call.origin as? NSView)?.window as? Window) ?? context.window
        }

        private func merchantOrigin(_ peer: EnginePeer) -> AnalyticsContext {
            if case .subscription = request.type { return origin }
            return origin.restricting(peerId: peer.id)
        }

        func topUp(event: String, call: LoomCall) {
            guard let peer, let balance, request.count > balance.value, let attempt = session.begin() else {
                call.send(event, [])
                return
            }
            let sourceValue: Star_ListScreenSource
            if case .starsChatSubscription = source {
                sourceValue = .purchaseSubscribe(peer, request.count)
            } else {
                sourceValue = .purchase(peer, request.count)
            }
            let origin = merchantOrigin(peer)
            let presentation = origin.beginPresentation()
            guard let topUp = Star_ListScreen(context: context, source: sourceValue, analyticsContext: origin) else {
                presentation.end()
                _ = session.finish(attempt)
                return
            }
            topUp.analyticsContext = origin
            topUp.screen.analyticsContext = origin
            let onDeinit = topUp.onDeinit
            topUp.onDeinit = { [weak self] in
                let delivery = origin.beginPresentation()
                defer { delivery.end(); presentation.end() }
                onDeinit?()
                if self?.session.finish(attempt) == true { call.send(event, []) }
            }
            guard session.isCurrent(attempt) else { return }
            showModal(with: topUp, for: window(call))
        }

        func pay(event: String, call: LoomCall) {
            guard let peer, let balance, request.count <= balance.value, let formId, let attempt = session.begin() else {
                call.send(event, [.record(["status": .string("idle")])])
                return
            }
            guard session.markPaying(attempt) else {
                call.send(event, [.record(["status": .string("idle")])])
                return
            }

            let screen = (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))
            let reply: (Value) -> Void = { result in
                if let screen {
                    screen.handle(event, [result])
                } else {
                    call.send(event, [result])
                }
            }
            let origin = merchantOrigin(peer)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let progress = showModalProgress(signal: Signal<Never, NoError>.never(), for: window(call)).start()
            let payment = context.engine.payments.sendStarsPaymentForm(formId: formId, source: source)
            let fail = { (reason: String, message: String) in
                guard self.session.finish(attempt) else { return }
                let detached = !self.session.isOpen
                reply(.record(["status": .string("failed"), "reason": .string(reason), "message": .string(message)]))
                if detached { self.completion(.failed) }
            }
            var receivedResult = false
            _ = origin.preservingPresentation(payment |> take(1) |> deliverOnMainQueue).startStandalone(next: { result in
                receivedResult = true
                progress.dispose()
                switch result {
                case let .done(receipt, destination, _):
                    guard self.session.finish(attempt, paid: true) else { return }
                    var resultOrigin = origin
                    if let receipt { resultOrigin = resultOrigin.restricting(peerId: receipt.peerId) }
                    if let destination { resultOrigin = resultOrigin.restricting(peerId: destination) }
                    let delivery = resultOrigin.beginPresentation()
                    defer { delivery.end() }
                    self.context.starsContext.load(force: true)
                    self.context.starsSubscriptionsContext.load(force: true)
                    reply(.record([
                        "status": .string("paid"),
                        "receiptPeer": receipt.map { .string(String($0.peerId.toInt64())) } ?? .null,
                        "receiptNamespace": receipt.map { .int(Int($0.namespace)) } ?? .null,
                        "receiptId": receipt.map { .int(Int($0.id)) } ?? .null,
                        "destination": destination.map { .string(String($0.toInt64())) } ?? .null,
                    ]))
                case .externalVerificationRequired:
                    fail("paymentFailed", "")
                }
            }, error: { error in
                progress.dispose()
                switch error {
                case .alreadyPaid: fail("alreadyPaid", "")
                case .generic: fail("generic", "")
                case .paymentFailed: fail("paymentFailed", "")
                case .precheckoutFailed: fail("precheckoutFailed", "")
                case .starGiftOutOfStock: fail("starGiftOutOfStock", "")
                case .disallowedStarGift: fail("disallowedStarGift", "")
                case .starGiftUserLimit: fail("starGiftUserLimit", "")
                case let .serverProvided(message): fail("serverProvided", message)
                }
            }, completed: {
                progress.dispose()
                if !receivedResult { fail("paymentFailed", "") }
            })
        }

        func dismiss() {
            session.close()
            data.set(nil)
        }

        func deliver(_ value: Value) {
            guard !delivered, case let .record(result) = value else { return }
            let status: StarPurchaseCompletionStatus
            var resultOrigin = origin
            switch result["status"]?.text {
            case "paid":
                let receipt: MessageId?
                if let packed = result["receiptPeer"]?.asString.flatMap(Int64.init),
                   let namespace = result["receiptNamespace"]?.asInt.flatMap(Int32.init(exactly:)),
                   let id = result["receiptId"]?.asInt.flatMap(Int32.init(exactly:)) {
                    receipt = MessageId(peerId: PeerId(packed), namespace: namespace, id: id)
                    resultOrigin = resultOrigin.restricting(peerId: PeerId(packed))
                } else {
                    receipt = nil
                }
                let destination = result["destination"]?.asString.flatMap(Int64.init).map(PeerId.init)
                if let destination { resultOrigin = resultOrigin.restricting(peerId: destination) }
                status = .paid(messageId: receipt, peerId: destination)
            case "cancelled":
                status = .cancelled
            case "failed":
                status = .failed
            default:
                return
            }
            delivered = true
            let delivery = resultOrigin.beginPresentation()
            defer { delivery.end() }
            completion(status)
        }
    }

}
