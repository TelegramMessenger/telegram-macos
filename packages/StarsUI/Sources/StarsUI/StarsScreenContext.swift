import ChatModeTypes
import PlatformServices
import AppAnalytics
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramTheme
import TelegramUtils

public final class StarsScreenContext: LoomBoundLibrary, LoomBillingHost {
    private let context: any AccountContextProtocol
    private let source: StarsListSource
    private let onPurchased: (() -> Void)?
    #if APP_STORE || DEBUG
    private var storeProducts: [String: InAppPurchaseManager.Product] = [:]
    #endif
    private var previews: [String: TelegramMediaFile] = [:]
    private weak var chooser: LoomScreenModal?
    public let currency: CurrencyAmount.Currency
    public var starsContext: StarsContext { context.currencyContext(currency) }
    let analytics: AnalyticsContext
    let purchase = StarPurchaseSession()
    private let closed = Atomic(value: false)

    public var active: Bool { !closed.with { $0 } }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let source: StarsListSource = arguments.native("source") ?? .buy(suffix: arguments.state["suffix"]?.asString, amount: arguments.state["amount"]?.asInt.map { Int64($0) })
        self.context = context
        self.source = source
        currency = arguments.native("currency") ?? .stars
        onPurchased = arguments.native("onPurchased")
        #if APP_STORE || DEBUG
        _ = context.inAppPurchaseManager.canMakePayments
        #endif
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
        let intent = Self.intent(source)
        self.intent = intent
        analytics = intent.1.map { origin.restricting(peerId: $0.id) } ?? origin
    }

    func action(_ callback: @escaping () -> Void) -> () -> Void {
        return {
            guard self.active else { return }
            let presentation = self.analytics.beginPresentation()
            defer { presentation.end() }
            callback()
        }
    }

    private func present(_ controller: ModalPresentable?, _ call: LoomCall, row: String? = nil, dismissed: @escaping () -> Void = {}) {
        guard let controller else { dismissed(); return }
        guard active else { return }
        let lifetime = analytics.beginPresentation()
        controller.analyticsContext = analytics
        (controller as? LoomScreenModal)?.screen.analyticsContext = analytics
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            let delivery = self.analytics.beginPresentation()
            defer { delivery.end(); lifetime.end() }
            onDeinit?()
            dismissed()
        }
        guard active else { return }
        let source = row.flatMap { id in (call.origin as? LoomView).map { LoomModalSource.element(id, in: $0) } }
        LoomScreens.present(controller, for: call.window(in: context), source: source ?? .automatic)
    }

    public func close() {
        guard !closed.swap(true) else { return }
        let presentation = analytics.beginPresentation()
        defer { presentation.end() }
        _ = purchase.close()
    }

    public let intent: (String, EnginePeer?, Int64?, String)
    private static func intent(_ source: StarsListSource) -> (String, EnginePeer?, Int64?, String) {
        switch source {
        case .account: ("account", nil, nil, "")
        case let .buy(suffix, count): ("buy", nil, count, suffix ?? "")
        case let .gift(peer): ("gift", peer, nil, "")
        case let .purchase(peer, count): ("purchase", peer, count, "")
        case let .purchaseSubscribe(peer, count): ("purchaseSubscribe", peer, count, "")
        case let .prolongSubscription(peer, count): ("prolongSubscription", peer, count, "")
        case let .reactions(peer, count): ("reactions", peer, count, "")
        }
    }

    public var capabilities: (blur: Bool, topUp: Bool, wallet: Bool, invoice: Bool, store: Bool) {
        #if DEBUG || STABLE || BETA
        let topUp = true
        #else
        let topUp = false
        #endif
        #if APP_STORE
        let store = true
        #else
        let store = false
        #endif
        return (Platform.current.glass.blurEnabled, topUp, context.appConfiguration.getBoolValue("wallet_available", orElse: false),
                !source.isUnavailable(context), store)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let presentation = analytics.beginPresentation()
        defer { presentation.end() }
        let name: AnalyticsScreen = currency == .ton ? .tonBalance : source == .account ? .starsBalance : intent.0 == "gift" ? .starsGift : .starsPurchase
        screen.libraries = LoomLibraries([LoomTelegramLibraries.app])
        screen.meta["analytics"] = .string(name.rawValue)
        screen.layers = { [weak self] element in
            guard let self else { return nil }
            let image = element.style.image
            if image == "scene:diamondSticker" { return GiftStickerHost(account: self.context.account, file: starsBundleStickerFile("diamond"), playPolicy: .loop) }
            let prefix = "starsList:txPreview:"
            guard image.hasPrefix(prefix), let file = self.previews[String(image.dropFirst(prefix.count))] else { return nil }
            return GiftStickerHost(account: self.context.account, file: file, playPolicy: .onceEnd)
        }
    }

    public func attach(_ screen: LoomScreenController) {
        screen.adoptAnalytics(analytics)
        screen.hostModal?.onDeinit = close
    }

    public func bindPreviews(_ files: [String: TelegramMediaFile]) { previews = files }
    public func giftStars() { action { multigift(context: self.context, type: .stars) }() }
    public func openAffiliate() { action { _ = LoomScreens.open("affiliate.programs", context: self.context, state: ["peerId": .string(String(self.context.peerId.toInt64()))], presentation: .push) }() }
    public func revenue(_ stats: StarsRevenueStatsContext) { action { _ = LoomScreens.open("monetization.stars", context: self.context, native: ["peerId": self.context.peerId, "revenueContext": stats], presentation: .push) }() }
    public func receipt(_ peer: EnginePeer?, _ tx: StarsContext.State.Transaction, _ updates: Signal<StarsContext.State.Transaction, NoError>?, _ row: String, _ call: LoomCall) {
        action { [self] in
            present(LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(context.peerId.toInt64()))], native: ["peer": peer as Any, "transaction": tx, "currency": tx.count.currency, "transactionUpdates": updates as Any]), call, row: row)
        }()
    }
    public func subscription(_ id: String, _ row: String, _ call: LoomCall) {
        action { [self] in present(Star_SubscriptionScreen(context: context, id: id), call, row: row) }()
    }
    public func openRecommendedApps(call: LoomCall) {
        action { [self] in present(LoomScreens.modal("stars.app_examples", context: context), call) }()
    }

    public var products: Signal<[String: (String, Int64)], NoError> {
        #if APP_STORE || DEBUG
        return context.inAppPurchaseManager.availableProducts |> deliverOnMainQueue |> map { [weak self] items in
            let products = Dictionary(items.filter { !$0.isSubscription }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self?.storeProducts = products
            return products.mapValues { let price = $0.priceCurrencyAndAmount; return (price.currency, price.amount) }
        }
        #else
        return .single([:])
        #endif
    }

    private func paid(_ count: Int64, _ window: PlatformWindow?, delay seconds: Double) {
        Analytics.shared.send(AnalyticsEvents.starsPurchaseSuccess(stars: AnalyticsEvents.StarsPurchaseSuccessStars(bucketing: Int(count))))
        let celebrate = { [analytics, weak window] in
            let presentation = analytics.beginPresentation()
            defer { presentation.end() }
            if let window { PlayConfetti(for: window, stars: true) }
        }
        if seconds > 0 { delay(seconds, closure: celebrate) } else { celebrate() }
        onPurchased?()
    }

    public func checkout(_ source: BotPaymentInvoiceSource, _ invoice: TelegramMediaInvoice, _ count: Int64, _ call: LoomCall, _ finish: @escaping (Bool) -> Void) {
        guard let attempt = purchase.begin() else { return finish(false) }
        let window = call.window(in: context)
        action { [self, weak window] in
            let sheet = LoomScreens.modal("payments.checkout", context: context, native: ["source": source, "invoice": invoice, "analyticsContext": analytics], onResult: { [weak self, weak window] status in
                guard status == "paid", let self, self.purchase.finish(attempt, paid: true) else { return }
                self.action { self.paid(count, window, delay: 0); finish(true) }()
            })
            present(sheet, call) { [weak self] in if self?.purchase.finish(attempt) == true { finish(false) } }
        }()
    }

    public func purchase(_ product: String, _ purpose: AppStoreTransactionPurpose, _ count: Int64, _ call: LoomCall) -> Signal<String, NoError> {
        #if APP_STORE
        let manager = context.inAppPurchaseManager, window = call.window(in: context)
        guard active, let item = storeProducts[product] else { return .single("cancelled") }
        return self.analytics.preservingPresentation(manager.buyProduct(item, purpose: purpose) |> take(1) |> deliverOnMainQueue)
        |> map { [weak self, weak window] _ in
            manager.finishAllTransactions()
            self?.paid(count, window, delay: 0.2)
            return "paid"
        } |> `catch` { error in
            manager.finishAllTransactions()
            switch error {
            case .network: return .single("network")
            case .notAllowed: return .single("notAllowed")
            case .cantMakePayments: return .single("cantMakePayments")
            case .cancelled: return .single("storeCancelled")
            case .generic, .assignFailed: return .single("unknown")
            }
        }
        #else
        return .single("cancelled")
        #endif
    }

    public func destination(_ amount: Int64, _ call: LoomCall) {
        guard let modal = LoomScreens.modal("stars.ton_withdrawal_destination", context: context, state: ["amount": .int(Int(amount))]) else { return }
        _ = modal.screen.hostObject("ledger") { self }
        chooser = modal
        present(modal, call)
    }

    private func presentPassword(title: String, desc: String, window: PlatformWindow, check: @escaping (String) -> Signal<Never, String>) {
        let state: [String: Value] = ["promptTitle": .record(["text": .string(title)]), "description": .string(desc)]
        if let chooser, let page = LoomScreens.controller("input.password", context: context, state: state, native: ["check": check, "push": true]) as? LoomScreenController {
            page.analyticsContext = chooser.analyticsContext
            page.hostModal = chooser
            chooser.screen.pushPage(page, event: "")
        } else {
            LoomScreens.present("input.password", context: context, state: state, native: ["check": check], window: window)
        }
    }

    public func fragment(_ error: RequestStarsRevenueWithdrawalError?, _ call: LoomCall, _ request: @escaping (String) -> Signal<String, RequestStarsRevenueWithdrawalError>) {
        let window = call.window(in: context)
        switch error {
        case .authSessionTooFresh, .twoStepAuthTooFresh, .twoStepAuthMissing: LoomAppUI.info(L.monetization.withdrawErrorText, for: window)
        case .requestPassword, nil:
            presentPassword(title: L.monetization.withdrawEnterPasswordTitle, desc: L.monetization.withdrawEnterPasswordText, window: window) { password in
                request(password) |> deliverOnMainQueue |> afterNext { LinkHooks.shared.openExternalLink($0, false) } |> ignoreValues |> mapError {
                    switch $0 {
                    case .invalidPassword: "wrong"
                    case .limitExceeded: L.login.floodWait
                    case .amountTooSmall: L.star.listScreenWithdrawMinimumGrams
                    case .generic: ""
                    default: L.monetization.withdrawErrorText
                    }
                }
            }
        default: LoomAppUI.info(L.unscoped.unknownError, for: window)
        }
    }

    public func wallet(_ amount: Int64, _ call: LoomCall, _ request: @escaping (String) -> Signal<Void, WithdrawTonRevenueToWalletError>) {
        guard chooser != nil else { return }
        let window = call.window(in: context)
        presentPassword(title: L.star.listScreenWithdrawToGramWallet, desc: L.star.listScreenWithdrawalPasswordDescription(fragmentGiftDisplayPrice(amount)), window: window) { [weak window] password in
            request(password) |> afterNext { _ in
                if let window { LoomAppUI.toast(L.star.listScreenWithdrawalConfirmationInfo, title: L.star.listScreenWithdrawalSubmitted, forceDark: true, for: window) }
            } |> ignoreValues |> `catch` { error -> Signal<Never, String> in
                switch error {
                case .unavailable: if let window { LoomAppUI.toast(L.star.listScreenFragmentWithdrawalAvailable, title: L.star.listScreenDirectWithdrawalUnavailable, forceDark: true, for: window) }
                case .outcomeUnknown: if let window { LoomAppUI.toast(L.star.listScreenCheckTransactionHistory, title: L.star.listScreenWithdrawalStatusUnknown, forceDark: true, for: window) }
                default: return .fail(tonWalletWithdrawalPasswordError(error))
                }
                return .complete()
            }
        }
    }
}
