import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public final class PremiumGiftOrder: LoomScreenLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol
    private let recipients: [EnginePeer.Id]
    private var products: [PremiumGiftProduct] = []
    private var users: [EnginePeer.Id] = []
    private var promo: PremiumPromoConfiguration?
    private var feature: LoomScreenHost?
    private var buying = false
    var onBack: (() -> Void)?

    public init(context: any AccountContextProtocol, recipients: [EnginePeer.Id]) {
        self.context = context
        self.recipients = recipients
    }

    convenience init(context: any AccountContextProtocol, recipient: EnginePeer.Id, product: PremiumGiftProduct) {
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

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .premiumOptions else { return nil }
        #if APP_STORE
        let store = context.inAppPurchaseManager.availableProducts
        #else
        let store: Signal<[InAppPurchaseProduct], NoError> = .single([])
        #endif
        let engine = context.engine
        let peers = engine.data.get(EngineDataList(recipients.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        let promo = engine.data.get(TelegramEngine.EngineData.Item.Configuration.PremiumPromo())
        let state = combineLatest(peers, engine.payments.premiumGiftCodeOptions(peerId: nil), promo, store)
        return (state |> deliverOnMainQueue).start(next: { [weak self] recipients, options, promo, items in
            guard let self else { return }
            let peers = recipients.compactMap { $0?._asPeer() }
            self.users = peers.map(\.id)
            self.promo = promo
            self.products = options.map { option in
                PremiumGiftProduct(giftOption: option, storeProduct: items.first { $0.id == option.storeProductId })
            }
            let limits = self.context.premiumLimits
            let monthly = items.first { $0.id == "org.telegram.telegramPremium.monthly" }
            let boosts = self.context.appConfiguration.getGeneralValue("boosts_per_sent_gift", orElse: Int32(4))
            let record: Value = [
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
                    ["id": .string($0.rawValue), "business": .bool($0.isBusiness)]
                }),
                "limits": ["channels": .int(limits.value(.channels, premium: true)), "folders": .int(limits.value(.folders, premium: true)),
                           "pins": .int(limits.value(.pinnedChats, premium: true)), "publicLinks": .int(limits.value(.publicLinks, premium: true)),
                           "uploadBytes": .int(limits.value(.uploadBytes, premium: true))]
            ]
            emit(LoomAppDataUpdate(record, native: peers))
        }).dispose
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .buyPremium(months, text, inputEntities) = write.fields else { return false }
        guard !buying, !users.isEmpty, let product = products.first(where: { $0.months == months }) else { call.fail("cancelled"); return true }
        buying = true
        let entities = text.map { backend.hooks.textEntities($0, inputEntities.map(Value.list) ?? .null) }
        let price = product.priceCurrencyAndAmount
        let option = PremiumGiftCodeOption(users: Int32(users.count), months: product.months, storeProductId: nil, storeQuantity: 0, currency: price.currency, amount: price.amount)
        call.waiveTimeout()
        var active = true
        let finish: (String) -> Void = { [self] status in
            guard active else { return }
            (active, buying) = (false, status == "pending")
            call.reply(.string(status))
        }
        let disposable: Disposable
        if product.storeProduct != nil {
            let purpose = AppStoreTransactionPurpose.giftCode(peerIds: users, boostPeer: nil, currency: option.currency, amount: option.amount, text: text, entities: entities)
            let allowed = context.engine.payments.canPurchasePremium(purpose: purpose)
            disposable = (purchase(months, purpose, allowed, call) |> deliverOnMainQueue).start(next: finish, completed: { finish("cancelled") })
        } else {
            let source = BotPaymentInvoiceSource.giftCode(users: users, currency: option.currency, amount: option.amount, option: option, text: text, entities: entities)
            var presented = false
            disposable = (context.engine.payments.fetchBotPaymentInvoice(source: source) |> take(1) |> deliverOnMainQueue).start(next: { [context] invoice in
                presented = LoomScreens.present("payments.checkout", context: context, native: ["source": source, "invoice": invoice], window: call.window(in: context), onResult: { finish(["paid", "pending"].contains($0.text) ? $0.text : "cancelled") }) != nil
                if presented && active { call.send("checkoutShown", []) }
            }, error: { _ in finish("invoiceMissing") }, completed: { if !presented { finish("cancelled") } })
        }
        call.onCancel { [self] in
            disposable.dispose()
            if active { (active, buying) = (false, false) }
        }
        return true
    }

    private func purchase(_ months: Int, _ purpose: AppStoreTransactionPurpose, _ allowed: Signal<Bool, NoError>, _ call: LoomCall) -> Signal<String, NoError> {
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

    func media(_ element: any LoomMediaSlot, _ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        let prefix = "premium:perk:"
        guard let promo, element.image.hasPrefix(prefix),
              let perk = PremiumValue(rawValue: String(element.image.dropFirst(prefix.count))),
              !perk.isBusiness, perk == .business || context.premiumOrder.premiumValues.contains(perk),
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
