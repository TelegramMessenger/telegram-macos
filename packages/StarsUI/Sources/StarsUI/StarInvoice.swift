import FeatureNavigation
import Foundation
import AppAnalytics
import InputDataUI
import Localization
import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramUtils

public final class StarInvoice: LoomBoundLibrary, LoomPageBackend {
    private let images: any LoomPeerAvatarSource
    private let context: any AccountContextProtocol
    private let source: BotPaymentInvoiceSource
    let origin: AnalyticsContext
    private let count: Int64
    private let fields: LoomRecord
    private let subscription: (Int64?, EnginePeer)?
    private let session = StarPurchaseSession()
    private var peer: EnginePeer?
    private var balance: Int64?
    private var formId: Int64?
    private let onPayment: (() -> Void)?
    private var completion: ((StarPurchaseCompletionStatus) -> Void)?
    private enum Reply { case result(SendBotPaymentResult), failure(SendBotPaymentFormError?) }
    private var key: PendingPurchases.Key { .init(context.account, source) }
    private weak var localization: TelegramLocalization?
    private var revision = 0

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let source: BotPaymentInvoiceSource = arguments.native("source") else { return nil }
        let invoice: TelegramMediaInvoice? = arguments.native("invoice")
        let image: TelegramMediaImage? = arguments.native("image")
        let type: StarPurchaseType = image == nil ? arguments.native("type") ?? .bot : .bot
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
        self.context = context
        self.source = source
        completion = arguments.native("completion")
        onPayment = arguments.native("onPayment")
        let media = LoomMediaImages()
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
            if let image {
                data["kind"] = "paidMedia"
                data["photos"] = .int(arguments.state["photoCount"]?.asInt ?? 0)
                data["videos"] = .int(arguments.state["videoCount"]?.asInt ?? 0)
                let dimensions = image.representationForDisplayAtSize(PixelDimensions(100, 100))?.dimensions.size
                media.update(["starsPurchase": .init(media: image, dimensions: dimensions, usesSharedCache: false) { [account = context.account] scale in
                    chatMessagePhoto(account: account, imageReference: .standalone(media: image), scale: scale)
                }])
            } else if case .botSubscription = type {
                data["kind"] = "botSubscription"
            } else {
                data["kind"] = "bot"
            }
        }
        if image == nil, let invoice, let photo = invoice.photo {
            media.update(["starsPurchase": starsWebPhotoItem(account: context.account, photo: photo, media: invoice, dimensions: photo.dimensions?.size)])
        }
        images = LoomPeerAvatars.make(account: context.account, fallback: media)
        data["count"] = .int(Int(count))
        fields = data
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }

    public func attach(_ screen: LoomScreenController) {
        screen.adoptAnalytics(origin)
        screen.onClose = { [weak screen] in _ = screen?.handle("closed") }
        screen.onPublish = { [session] _ in _ = session.close() }
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .starsInvoice else { return nil }
        if session.isOpen, let attempt = session.begin() {
            var unresolved = false
            if PendingPurchases.shared.run(key, receive: { [self] (reply: Reply?) in
                guard let reply else { unresolved = true; return }
                settle(reply, attempt, origin) { emit(LoomAppDataUpdate($0)) }
            }) {
                session.markPaying(attempt)
                onPayment?()
                emit(LoomAppDataUpdate(["status": .string(unresolved ? "unresolved" : "pending")]))
                return {}
            }
            session.finish(attempt)
        }
        context.starsContext.load(force: true)
        let form = origin.preservingPresentation(context.engine.payments.fetchBotPaymentForm(source: source, themeParams: nil))
        typealias Merchant = (Int64?, EnginePeer?)
        let merchant: Signal<Merchant, NoError>
        if let subscription { merchant = .single(subscription) } else {
            let request = form |> map { Optional($0) } |> `catch` { _ -> Signal<BotPaymentForm?, NoError> in .single(nil) }
            merchant = (request |> then(.single(nil)) |> take(1)) |> mapToSignal { [self] form -> Signal<Merchant, NoError> in
                guard let form else { return .single((nil, nil)) }
                let id: EnginePeer.Id
                if let bot = form.paymentBotId { id = bot }
                else if case let .message(message) = source { id = message.peerId } else { return .single((nil, nil)) }
                let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
                return origin.restricting(peerId: id).preservingPresentation(peer) |> map { (form.id, $0) }
            }
        }
        return combineLatest(queue: .mainQueue(), merchant, LoomAppDataAccountHooks.balance(context.starsContext)).start(next: { [self] details, stars in
            let (id, peer) = details
            let language = appCurrentLanguage
            if localization !== language {
                localization = language
                revision += 1
            }
            (formId, self.peer, balance) = (id, peer, stars?.balance.value)
            guard id != nil else { return emit(LoomAppDataUpdate(["unavailable": true])) }
            guard let peer, let balance = stars?.balance else { return emit(.emptyUpdate) }
            let record = fields.merging(["merchant": LoomAppDataInviteRecords.peerName(peer, id: peer.id.toInt64(), avatar: nil),
                "balance": .integer(balance.value), "balanceNanos": .integer(balance.nanos),
                "avatar": .string(peer.id.avatarName), "localizationRevision": .int(revision)])
            emit(LoomAppDataUpdate(.record(record), native: [peer._asPeer()]))
        }).dispose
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
        topUp.adoptAnalyticsPresentation(origin, presentation: presentation) { [weak self] in
            if self?.session.finish(attempt) == true { call.send("topUpClosed", []) }
        }
        guard session.isCurrent(attempt) else { return }
        LoomScreens.present(topUp, for: call.window(in: context))
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case .payStars = action.fields else { return false }
        guard let peer, let balance, count <= balance, let formId, let attempt = session.begin(), session.markPaying(attempt) else {
            call.send("payment", [["status": "idle"]])
            return true
        }
        onPayment?()
        let origin = merchantOrigin(peer)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        PendingPurchases.shared.run(key, receive: { [self] (reply: Reply?) in
            guard let reply else { return call.send("payment", [["status": "unresolved"]]) }
            settle(reply, attempt, origin) { call.send("payment", [$0]) }
        }) { [self] finish in
            let submit = context.engine.payments.sendStarsPaymentForm(formId: formId, source: source)
            _ = origin.preservingPresentation(submit |> take(1) |> deliverOnMainQueue).startStandalone(next: { finish(.result($0)) },
                error: { finish(.failure($0)) }, completed: { finish(.failure(nil)) })
        }
        return true
    }

    private func settle(_ reply: Reply, _ attempt: UUID, _ origin: AnalyticsContext, send: (Value) -> Void) {
        if case let .result(.done(receipt, destination, _)) = reply {
            guard session.finish(attempt, paid: true) else { return }
            var delivery = origin
            if let receipt { delivery = delivery.restricting(peerId: receipt.peerId) }
            if let destination { delivery = delivery.restricting(peerId: destination) }
            let scope = delivery.beginPresentation()
            defer { scope.end() }
            context.starsContext.load(force: true)
            context.starsSubscriptionsContext.load(force: true)
            complete(.paid(messageId: receipt, peerId: destination), delivery)
            send(["status": "paid"])
        } else if session.finish(attempt) {
            let failure: StarsPaymentFormFailure?
            if case let .failure(error) = reply { failure = error.map(StarsPaymentFormFailure.init) } else { failure = nil }
            send(["status": "failed", "reason": .string(failure?.code ?? "paymentFailed"), "message": .string(failure?.serverMessage ?? "")])
            if !session.isOpen { complete(.failed) }
        }
    }

    public func finish(_ value: Value) {
        guard case let .record(result) = value else { return }
        switch result["status"]?.text {
        case "cancelled": complete(.cancelled)
        case "failed": complete(.failed)
        default: break
        }
    }

    private func complete(_ status: StarPurchaseCompletionStatus, _ delivery: AnalyticsContext? = nil) {
        let scope = (delivery ?? origin).beginPresentation()
        defer { scope.end() }
        let callback = completion
        completion = nil
        callback?(status)
    }
}
