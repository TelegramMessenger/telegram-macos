import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public final class PremiumGiftOrder: LoomScreenLibrary {
    private let context: any AccountContextProtocol
    public let recipients: [PeerId]
    private var products: [PremiumGiftProduct] = []
    private var users: [PeerId] = []
    private var promo: PremiumPromoConfiguration?
    private var feature: LoomScreenHost?
    private var buying = false
    var onBack: (() -> Void)?

    public init(context: any AccountContextProtocol, recipients: [PeerId]) {
        self.context = context
        self.recipients = recipients
    }

    convenience init(context: any AccountContextProtocol, recipient: PeerId, product: PremiumGiftProduct) {
        self.init(context: context, recipients: [recipient])
        users = recipients
        products = [product]
    }

    deinit { retire() }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.media = { [weak self] in self?.media($0, $1) } }
    public func attach(_ screen: LoomScreenController) {
        onBack = { [weak screen] in _ = screen?.handle("perkClosed") }
        screen.onPublish = { [weak self] _ in self?.retire() }
    }

    public var offers: Signal<([Peer], [PremiumGiftCodeOption], PremiumPromoConfiguration) -> Value, NoError> {
        #if APP_STORE
        let store = context.inAppPurchaseManager.availableProducts
        #else
        let store: Signal<[InAppPurchaseProduct], NoError> = .single([])
        #endif
        return store |> map { [weak self] items in
            return { peers, options, promo in
                guard let self else { return .null }
                self.users = peers.map(\.id)
                self.promo = promo
                self.products = options.map { option in
                    PremiumGiftProduct(giftOption: option, storeProduct: items.first { $0.id == option.storeProductId })
                }
                let limits = self.context.premiumLimits
                let monthly = items.first { $0.id == "org.telegram.telegramPremium.monthly" }
                let boosts = self.context.appConfiguration.getGeneralValue("boosts_per_sent_gift", orElse: Int32(4))
                return [
                    "ready": true,
                    "recipients": .list(peers.map { peer in
                        var name = LoomPeerRecord.name(peer) ?? LoomRecord()
                        name["id"] = .string(String(peer.id.toInt64()))
                        if let filter = peer as? TelegramFilterCategory { name["filterCategory"] = .int(Int(filter.category.rawValue)) }
                        if peer is TelegramStoryRepostPeerObject { name["storyRepost"] = true }
                        return .record(name)
                    }),
                    "products": .list(self.products.map { product in
                        let price = product.priceCurrencyAndAmount
                        return ["months": .int(Int(product.months)), "amount": .int(Int(price.amount)), "currency": .string(price.currency),
                                "optionAmount": .int(Int(product.giftOption.amount)), "storeProductId": product.giftOption.storeProductId.map(Value.string) ?? .null,
                                "storeTotal": product.storeProduct.map { .string($0.multipliedPrice(count: peers.count)) } ?? .null]
                    }),
                    "storeMonthlyAmount": monthly.map { .int(Int($0.priceCurrencyAndAmount.amount)) } ?? .null,
                    "boostsPerGift": .int(Int(boosts)),
                    "perks": .list(self.context.premiumOrder.premiumValues.map {
                        ["id": .string($0.rawValue), "business": .bool(StarsHooks.shared.premiumValueIsBusiness($0))]
                    }),
                    "limits": ["channels": .int(limits.channels_limit_premium), "folders": .int(limits.dialog_filters_limit_premium),
                               "pins": .int(limits.dialog_pinned_limit_premium), "publicLinks": .int(limits.channels_public_limit_premium),
                               "uploadBytes": .int(limits.upload_max_fileparts_premium)]
                ]
            }
        }
    }

    public func begin(_ months: Int) -> ([PeerId], PremiumGiftCodeOption, Bool)? {
        guard !buying, !users.isEmpty, let product = products.first(where: { $0.months == months }) else { return nil }
        buying = true
        let price = product.priceCurrencyAndAmount
        let option = PremiumGiftCodeOption(users: Int32(users.count), months: product.months, storeProductId: nil, storeQuantity: 0, currency: price.currency, amount: price.amount)
        return (users, option, product.storeProduct != nil)
    }

    public func finish() { buying = false }

    public func checkout(_ source: BotPaymentInvoiceSource, _ invoice: TelegramMediaInvoice, _ call: LoomCall, _ done: @escaping (String) -> Void) -> Bool {
        return LoomScreens.present("payments.checkout", context: context, native: ["source": source, "invoice": invoice], window: call.window(in: context), onResult: { done($0 == "paid" ? "paid" : "cancelled") }) != nil
    }

    public func purchase(_ months: Int, _ purpose: AppStoreTransactionPurpose, _ allowed: Signal<Bool, NoError>, _ call: LoomCall) -> Signal<String, NoError> {
        #if APP_STORE
        guard let product = products.first(where: { $0.months == months }), let item = product.storeProduct else { return .single("cancelled") }
        let manager = context.inAppPurchaseManager
        let lock = LoomScreens.modal("premium.lock", context: context)
        let window = call.window(in: context)
        let delay = (Signal<NoValue, NoError>.complete() |> delay(0.2, queue: .mainQueue())).start(completed: { [weak window] in
            if let lock, let window { LoomScreens.present(lock, for: window) }
        })
        return allowed |> take(1) |> deliverOnMainQueue |> mapToSignal { available -> Signal<String, NoError> in
            guard available else { return .single("cancelled") }
            return manager.buyProduct(item, quantity: product.giftOption.storeQuantity, purpose: purpose)
            |> take(1) |> deliverOnMainQueue |> map { _ in
                manager.finishAllTransactions()
                return "paid"
            } |> `catch` { error in
                manager.finishAllTransactions()
                switch error {
                case .generic, .assignFailed: return .single("unknown")
                case .network: return .single("network")
                case .notAllowed: return .single("notAllowed")
                case .cantMakePayments: return .single("cantMakePayments")
                case .cancelled: return .single("storeCancelled")
                }
            }
        } |> afterDisposed {
            delay.dispose()
            DispatchQueue.main.async { lock?.modal?.close() }
        }
        #else
        return .single("cancelled")
        #endif
    }

    func media(_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        let prefix = "premium:perk:"
        guard let promo, element.style.image.hasPrefix(prefix),
              let perk = PremiumValue(rawValue: String(element.style.image.dropFirst(prefix.count))),
              !StarsHooks.shared.premiumValueIsBusiness(perk), perk == .business || context.premiumOrder.premiumValues.contains(perk),
              let child = LoomScreens.controller("premium.features", context: context, state: ["feature": .string(perk.rawValue)], native: ["configuration": promo, "size": element.frame.size, "back": { [weak self] in self?.onBack?() } as () -> Void]) as? LoomScreenController else { return nil }
        retire()
        feature = child
        DispatchQueue.main.async { [weak child] in child?.viewDidAppear(true) }
        return LoomDocumentModalView.HostedControl(view: child.view)
    }

    func retire() {
        feature?.viewWillDisappear(true)
        if let feature { feature.window?.removeAllHandlers(for: feature) }
        feature = nil
    }
}
