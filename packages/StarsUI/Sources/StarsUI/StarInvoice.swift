import FeatureNavigation
import AppAnalytics
import InputDataUI
import Localization
import LoomCore
import Colors
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

public final class StarInvoice: LoomBoundLibrary {
    private let images: any LoomPeerAvatarSource
    private let context: any AccountContextProtocol
    public let source: BotPaymentInvoiceSource
    let origin: AnalyticsContext
    private let count: Int64
    public let fields: LoomRecord
    public let subscription: (Int64?, EnginePeer)?
    private let session = StarPurchaseSession()
    private var peer: EnginePeer?
    private var balance: Int64?
    private var formId: Int64?
    private var completion: ((StarPurchaseCompletionStatus) -> Void)?
    private var paid: StarPurchaseCompletionStatus?
    private var delivery: AnalyticsContext?
    private weak var localization: TelegramLocalization?
    private var revision = 0

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let source: BotPaymentInvoiceSource = arguments.native("source") else { return nil }
        let invoice: TelegramMediaInvoice? = arguments.native("invoice"), type: StarPurchaseType
        if let image: TelegramMediaImage = arguments.native("image") {
            type = .paidMedia(image, .init(photoCount: arguments.state["photoCount"]?.asInt ?? 0, videoCount: arguments.state["videoCount"]?.asInt ?? 0))
        } else {
            type = arguments.native("type") ?? .bot
        }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
        self.context = context
        self.source = source
        completion = arguments.native("completion")
        images = invoiceImages(context: context, type: type, invoice: invoice)
        if case let .message(id) = source {
            self.origin = origin.restricting(peerId: id.peerId)
        } else {
            self.origin = origin
        }
        var data: LoomRecord = ["invoiceHasPhoto": .bool(invoice?.photo != nil), "photos": 0, "videos": 0]
        if case let .subscription(invite) = type {
            let photo = invite.photoRepresentation.map { [$0] } ?? []
            let peer = EnginePeer(TelegramUser(id: .init(0), accessHash: nil, firstName: invite.title, lastName: nil, username: nil, phone: nil, photo: photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: invite.nameColor.map { .preset($0) }, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
            subscription = (invite.subscriptionFormId, peer)
            guard let amount = invoice?.totalAmount ?? invite.subscriptionPricing?.amount.value else { return nil }
            count = amount
            data["item"] = .string(invoice?.title ?? invite.title)
            data["kind"] = "subscription"
        } else {
            guard let invoice else { return nil }
            subscription = nil
            count = invoice.totalAmount
            data["item"] = .string(invoice.title)
            if case let .paidMedia(_, media) = type {
                data["kind"] = "paidMedia"
                data["photos"] = .int(media.photoCount)
                data["videos"] = .int(media.videoCount)
            } else if case .botSubscription = type {
                data["kind"] = "botSubscription"
            } else {
                data["kind"] = "bot"
            }
        }
        data["count"] = .int(Int(count))
        fields = data
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }

    public func attach(_ screen: LoomScreenController) {
        screen.adoptAnalytics(origin)
        screen.onClose = { [weak screen] in _ = screen?.handle("closed") }
        screen.onPublish = { [session] _ in _ = session.close() }
    }

    public func load(_ form: Signal<BotPaymentForm, BotPaymentFormRequestError>) -> Signal<BotPaymentForm, BotPaymentFormRequestError> {
        context.starsContext.load(force: true)
        return origin.preservingPresentation(form)
    }

    public func merchant(_ id: PeerId, _ signal: Signal<EnginePeer?, NoError>) -> Signal<EnginePeer?, NoError> {
        origin.restricting(peerId: id).preservingPresentation(signal)
    }

    public func bind(_ formId: Int64?, _ peer: EnginePeer?, _ balance: Int64?) -> (String, Int) {
        let language = appCurrentLanguage
        if localization !== language {
            localization = language
            revision += 1
        }
        self.formId = formId
        self.peer = peer
        self.balance = balance
        return ("\(theme.colors.background.argb)_\(theme.colors.underSelectedColor.argb)_\(theme.colors.text.argb)", revision)
    }

    private func merchantOrigin(_ peer: EnginePeer) -> AnalyticsContext {
        subscription == nil ? origin.restricting(peerId: peer.id) : origin
    }

    public func topUp(_ call: LoomCall) {
        guard let peer, let balance, count > balance, let attempt = session.begin() else {
            call.send("topUpClosed", [])
            return
        }
        let sourceValue: StarsListSource
        if case .starsChatSubscription = source {
            sourceValue = .purchaseSubscribe(peer, count)
        } else {
            sourceValue = .purchase(peer, count)
        }
        let origin = merchantOrigin(peer)
        let presentation = origin.beginPresentation()
        guard let topUp = LoomScreens.modal("stars.list", context: context, native: ["source": sourceValue, "analyticsContext": origin]) else {
            presentation.end()
            _ = session.finish(attempt)
            call.send("topUpClosed", [])
            return
        }
        topUp.analyticsContext = origin
        topUp.screen.analyticsContext = origin
        let onDeinit = topUp.onDeinit
        topUp.onDeinit = { [weak self] in
            let delivery = origin.beginPresentation()
            defer { delivery.end(); presentation.end() }
            onDeinit?()
            if self?.session.finish(attempt) == true { call.send("topUpClosed", []) }
        }
        guard session.isCurrent(attempt) else { return }
        LoomScreens.present(topUp, for: call.window(in: context))
    }

    public func pay(_ call: LoomCall, _ submit: (Int64) -> Signal<SendBotPaymentResult, SendBotPaymentFormError>) {
        guard let peer, let balance, count <= balance, let formId, let attempt = session.begin(), session.markPaying(attempt) else {
            call.send("payment", [["status": "idle"]])
            return
        }
        let screen = call.ownerScreen
        let reply: (Value) -> Void = { value in
            if let screen { _ = screen.handle("payment", [value]) } else { call.send("payment", [value]) }
        }
        let origin = merchantOrigin(peer)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let failed: (SendBotPaymentFormError?) -> Void = { error in
            guard self.session.finish(attempt) else { return }
            let failure = error.map(StarsPaymentFormFailure.init)
            reply(["status": "failed", "reason": .string(failure?.code ?? "paymentFailed"), "message": .string(failure?.serverMessage ?? "")])
            if !self.session.isOpen { self.complete(.failed) }
        }
        _ = origin.preservingPresentation(submit(formId) |> take(1) |> deliverOnMainQueue).startStandalone(next: { result in
            guard case let .done(receipt, destination, _) = result else { return failed(nil) }
            guard self.session.finish(attempt, paid: true) else { return }
            var delivery = origin
            if let receipt { delivery = delivery.restricting(peerId: receipt.peerId) }
            if let destination { delivery = delivery.restricting(peerId: destination) }
            let scope = delivery.beginPresentation()
            defer { scope.end() }
            self.delivery = delivery
            self.paid = .paid(messageId: receipt, peerId: destination)
            self.context.starsContext.load(force: true)
            self.context.starsSubscriptionsContext.load(force: true)
            reply(["status": "paid"])
        }, error: { failed($0) }, completed: { failed(nil) })
    }

    public func finish(_ value: Value) {
        guard case let .record(result) = value else { return }
        switch result["status"]?.text {
        case "paid": if let paid { complete(paid) }
        case "cancelled": complete(.cancelled)
        case "failed": complete(.failed)
        default: break
        }
    }

    private func complete(_ status: StarPurchaseCompletionStatus) {
        let scope = (delivery ?? origin).beginPresentation()
        defer { scope.end() }
        let callback = completion
        completion = nil
        callback?(status)
    }
}
