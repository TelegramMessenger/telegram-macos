import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

private struct GiveawayDraft {
    let mode, starId: String, quantity, months, date: Int32
    let recipients, channels: [PeerId], countries: [String]
    let newSubscribers, showWinners: Bool, prize: String?
    init?(_ value: Value, sponsor: PeerId) {
        guard case let .record(v) = value, let quantity = v["quantity"]?.asInt.flatMap(Int32.init(exactly:)), quantity > 0,
              let date = v["date"]?.asInt.flatMap(Int32.init(exactly:)) else { return nil }
        func ids(_ val: Value?) -> [PeerId] { (val?.asList ?? []).compactMap { Int64($0.text).map(PeerId.init) } }
        (self.quantity, self.date) = (quantity, date)
        mode = v["mode"]?.text ?? ""
        months = Int32(clamping: v["months"]?.asInt ?? 0)
        starId = v["starId"]?.text ?? ""
        recipients = ids(v["recipients"])
        channels = ids(v["channels"]).filter { $0 != sponsor }
        countries = (v["countries"]?.asList ?? []).map(\.text)
        newSubscribers = v["newSubscribers"]?.isTruthy == true
        showWinners = v["showWinners"]?.isTruthy == true
        prize = v["prize"]?.asString
    }
}

final class GiveawayPage: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol, peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool
    private var premium: [(option: PremiumGiftCodeOption, store: InAppPurchaseProduct?)] = [], stars: [(option: StarsGiveawayOption, store: InAppPurchaseProduct?)] = []
    private let picker = MetaDisposable(), purchase = MetaDisposable()
    private var purchasing = false

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.native("peerId", as: PeerId.self) else { return nil }
        (self.context, self.peerId, prepaid, isGroup) = (context, peerId, arguments.native("prepaid"), arguments.native("isGroup") ?? false)
    }

    deinit { stop() }

    func bind(_ screen: inout LoomScreenConfiguration) {}

    private func stop() {
        picker.set(nil)
        purchase.set(nil)
        purchasing = false
    }

    func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.fields {
        case .giveawaySetup: observeSetup(emit)
        case .giveawayPremiumOptions: observePremiumOptions { emit(LoomAppDataUpdate($0)) }
        case .giveawayStarOptions: observeStarOptions { emit(LoomAppDataUpdate($0)) }
        default: nil
        }
    }

    func write(_: LoomWriteRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }

    private var products: Signal<[InAppPurchaseProduct], NoError> {
        #if APP_STORE || DEBUG
        context.inAppPurchaseManager.availableProducts
        #else
        .single([])
        #endif
    }

    private func peerRecord(_ peer: Peer) -> Value {
        .record([
            "id": .peerKey(peer.id), "title": .string(peer.displayTitle), "avatar": .string(peer.id.avatarName),
            "private": .bool(peer.addressName == nil), "group": .bool(peer.isGroup || peer.isSupergroup),
        ])
    }

    private func observeSetup(_ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let engine = context.engine
        let signal = combineLatest(engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)), engine.data.get(TelegramEngine.EngineData.Item.Configuration.App())) |> deliverOnMainQueue
        let d = signal.start(next: { [weak self] peer, config in
            guard let self else { return }
            let rawPeer = peer?._asPeer()
            let duration = Int((config.data?["giveaway_period_max"] as? Double) ?? Double(7 * 24 * 60 * 60))
            let dates = LoomServerClock.giveawayDates(now: self.context.serverNow, longestPeriod: duration)
            let peerLimit = Int((config.data?["giveaway_add_peers_max"] as? Double) ?? 10)
            let boostsPerGift = Int((config.data?["boosts_per_sent_gift"] as? Double) ?? 4)
            let prepaidValue: Value = self.prepaid.map { prepaid in
                let (kind, months, stars, boosts): (String, Int32, Int64, Int32) = switch prepaid.prize {
                case let .premium(value): ("premium", value, 0, 0)
                case let .stars(count, value): ("stars", 0, count, value)
                }
                return .record([
                    "kind": .string(kind), "months": .int(Int(months)), "stars": .int(Int(stars)),
                    "quantity": .int(Int(prepaid.quantity)), "boosts": .int(Int(boosts)),
                ])
            } ?? .null
            #if APP_STORE
            let appStore = true
            #else
            let appStore = false
            #endif
            let record: Value = .record([
                "ready": true, "peer": rawPeer.map(self.peerRecord) ?? .null, "group": .bool(self.isGroup),
                "peerLimit": .int(peerLimit), "boostsPerGift": .int(boostsPerGift),
                "date": .int(dates.initial), "maximumDate": .int(dates.longest),
                "prepaid": prepaidValue, "appStore": .bool(appStore),
            ])
            emit(LoomAppDataUpdate(record, native: rawPeer.map { [$0] }))
        })
        return { [weak self] in
            d.dispose()
            self?.stop()
        }
    }

    private func observePremiumOptions(_ emit: @escaping (Value) -> Void) -> () -> Void {
        return (combineLatest(context.engine.payments.premiumGiftCodeOptions(peerId: peerId), products) |> deliverOnMainQueue).start(next: { [weak self] options, store in
            let entries = options.filter { $0.months > 0 && $0.users > 0 }.map { option in
                (option: option, store: store.first { $0.id == option.storeProductId })
            }
            self?.premium = entries
            let monthly = store.first { $0.id == "org.telegram.telegramPremium.monthly" }?.priceCurrencyAndAmount.amount
                ?? options.first { $0.storeProductId == "org.telegram.telegramPremium.threeMonths.code_x1" && $0.months > 0 }.map { $0.amount / Int64($0.months) }
                ?? 1
            let quantities = Array(Set(entries.map(\.option.users) + Array(1...10) + [25, 50]))
            emit(.record([
                "monthly": .int(Int(monthly)),
                "options": .list(entries.map { entry in
                    let currency = entry.store?.priceCurrencyAndAmount.currency ?? entry.option.currency
                    let amount = entry.store?.priceCurrencyAndAmount.amount ?? entry.option.amount
                    let totals = entry.store.map { sp in Dictionary(uniqueKeysWithValues: quantities.map { (String($0), Value.string(sp.multipliedPrice(count: Int($0)))) }) } ?? [:]
                    return .record(["months": .int(Int(entry.option.months)), "users": .int(Int(entry.option.users)), "currency": .string(currency), "amount": .int(Int(amount)), "storeTotals": .record(totals)])
                }),
            ]))
        }).dispose
    }

    private func observeStarOptions(_ emit: @escaping (Value) -> Void) -> () -> Void {
        return (combineLatest(context.engine.payments.starsGiveawayOptions(), products) |> deliverOnMainQueue).start(next: { [weak self] options, store in
            let entries = options.map { option in
                (option: option, store: store.first { $0.id == option.storeProductId })
            }
            self?.stars = entries
            emit(.list(entries.map { entry in
                let o = entry.option, currency = entry.store?.priceCurrencyAndAmount.currency ?? o.currency, amount = entry.store?.priceCurrencyAndAmount.amount ?? o.amount
                return .record([
                    "id": .string(String(o.count)), "stars": .int(Int(o.count)), "amount": .int(Int(amount)), "currency": .string(currency),
                    "boosts": .int(Int(o.yearlyBoosts)), "default": .bool(o.isDefault), "extended": .bool(o.isExtended),
                    "winners": .list(o.winners.map { .record(["users": .int(Int($0.users)), "perUser": .int(Int($0.starsPerUser)), "default": .bool($0.isDefault)]) }),
                ])
            }))
        }).dispose
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .giveawayCelebrate: FeatureSceneEffectsHooks.playConfetti(for: call.window(in: context))
        case let .giveawayPickRecipients(event, recipients, random):
            let window = call.window(in: context), selected = Set(recipients.compactMap { Int64($0.text).map(PeerId.init) })
            let finish: ([PeerId]) -> Void = { [weak self] ids in
                if ids.isEmpty { call.send(event, [.list([])]); return }
                self?.fetchPeers(ids) { call.send(event, [.list($0)]) }
            }
            let top = random == true ? PeerPickerTopAction(title: L.giveaway.starChooseRandomly, color: theme.colors.accent, icon: (TelegramVectorIcons.named("Icon_Giveaway_RandomResult") ?? LoomImage(size: .zero)).precomposed(theme.colors.accent)) { finish([]); LoomPeerPicker.close(in: window) } : nil
            picker.set((LoomPeerPicker.present(window: window, context: context, title: L.giveaway.typeSpecificModalSelectUsers, source: .channelMembers(peerId: peerId, manager: context.peerChannelMemberCategoriesContextsManager, settings: [.remote, .excludeBots], topAction: top), limit: 10, selectedPeerIds: selected) |> deliverOnMainQueue).start(next: finish))
        case let .giveawayPickChannel(event, excluded):
            let excluded = excluded.compactMap { Int64($0.text).map(PeerId.init) }
            picker.set((LoomPeerPicker.present(window: call.window(in: context), context: context, title: L.giveaway.channelsAddSelectChannel, source: .chats(settings: isGroup ? [.channels, .groups] : [.channels], excludePeerIds: excluded), limit: 1) |> deliverOnMainQueue).start(next: { [weak self] ids in
                self?.fetchPeers(ids, present: { backend.present([$0], for: call) }) { if let peer = $0.first { call.send(event, [peer]) } }
            }))
        case let .giveawayPurchase(event, draft): launch(event, draft, call)
        default: return false
        }
        return true
    }

    private func fetchPeers(_ ids: [PeerId], present: @escaping (Peer) -> Void = { _ in }, next: @escaping ([Value]) -> Void) {
        picker.set((context.engine.data.get(EngineDataList(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            let peers = peers.compactMap { $0?._asPeer() }
            peers.first.map(present)
            next(peers.map(self.peerRecord))
        }))
    }

    private func launch(_ event: String, _ draft: LoomRecord, _ call: LoomCall) {
        guard !purchasing else { return }
        guard let draft = GiveawayDraft(.record(draft), sponsor: peerId) else { return call.send(event, ["failed"]) }
        purchasing = true
        let engine = context.engine
        let randomId = Int64.random(in: .min ..< .max)
        let finish: (String) -> Void = { [weak self] result in
            guard let self, purchasing else { return }
            purchasing = false
            purchase.set(nil)
            call.send(event, [.string(result)])
        }
        if let prepaid {
            let purpose: LaunchGiveawayPurpose = switch prepaid.prize {
            case .premium: .premium
            case let .stars(stars, _): .stars(stars: stars, users: prepaid.quantity)
            }
            let sig = engine.payments.launchPrepaidGiveaway(peerId: peerId, id: prepaid.id, purpose: purpose, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date)
            purchase.set((sig |> deliverOnMainQueue).start(error: { _ in finish("failed") }, completed: { finish("paid") }))
            return
        }
        let productUsers = draft.mode == "specific" ? 1 : draft.quantity
        let invoice: BotPaymentInvoiceSource, store: (InAppPurchaseProduct, Int32, AppStoreTransactionPurpose)?
        if draft.mode == "stars", let entry = stars.first(where: { String($0.option.count) == draft.starId }),
           entry.option.winners.contains(where: { $0.users == draft.quantity }) {
            let o = entry.option
            invoice = .starsGiveaway(stars: o.count, boostPeer: peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date, currency: o.currency, amount: o.amount, users: draft.quantity)
            store = entry.store.map { ($0, 1, .starsGiveaway(stars: o.count, boostPeer: peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date, currency: $0.priceCurrencyAndAmount.currency, amount: $0.priceCurrencyAndAmount.amount, users: draft.quantity)) }
        } else if draft.mode == "random" || draft.mode == "specific",
                  let entry = premium.first(where: { $0.option.months == draft.months && $0.option.users == productUsers }) {
            let o = entry.option
            if draft.mode == "specific" {
                guard draft.recipients.count == Int(draft.quantity) else { return finish("failed") }
                let gift = PremiumGiftCodeOption(users: draft.quantity, months: o.months, storeProductId: nil, storeQuantity: 0, currency: o.currency, amount: o.amount)
                invoice = .giftCode(users: draft.recipients, currency: gift.currency, amount: gift.amount, option: gift, text: nil, entities: nil)
                store = entry.store.map { ($0, draft.quantity, .giftCode(peerIds: draft.recipients, boostPeer: peerId, currency: $0.priceCurrencyAndAmount.currency, amount: $0.priceCurrencyAndAmount.amount, text: nil, entities: nil)) }
            } else {
                invoice = .premiumGiveaway(boostPeer: peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date, currency: o.currency, amount: o.amount, option: o)
                store = entry.store.map { ($0, o.storeQuantity, .giveaway(boostPeer: peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date, currency: $0.priceCurrencyAndAmount.currency, amount: $0.priceCurrencyAndAmount.amount)) }
            }
        } else { return finish("failed") }
        #if APP_STORE
        if let (product, quantity, purpose) = store {
            purchase.set(buy(product, quantity, purpose, call, finish))
            return
        }
        #endif
        var received = false
        purchase.set((engine.payments.fetchBotPaymentInvoice(source: invoice) |> deliverOnMainQueue).start(next: { [context] result in
            received = true
            let sheet = LoomScreens.present("payments.checkout", context: context, native: ["source": invoice, "invoice": result], window: call.window(in: context), onResult: { finish($0 == "paid" ? "paid" : "cancelled") })
            if sheet == nil { finish("cancelled") }
        }, error: { _ in finish("invoiceMissing") }, completed: { if !received { finish("cancelled") } }))
    }

    #if APP_STORE
    private func buy(_ product: InAppPurchaseProduct, _ quantity: Int32, _ purpose: AppStoreTransactionPurpose, _ call: LoomCall, _ finish: @escaping (String) -> Void) -> Disposable {
        let manager = context.inAppPurchaseManager, window = call.window(in: context)
        let lockDelay = MetaDisposable(), storeDisp = MetaDisposable(), req = MetaDisposable()
        var lock: ModalPresentable?
        let cleanup = { lockDelay.dispose(); storeDisp.dispose(); req.dispose(); lock?.close(); lock = nil }
        lockDelay.set((Signal<NoValue, NoError>.complete() |> delay(0.2, queue: .mainQueue())).start(completed: { [weak window] in
            guard let window, let modal = LoomScreens.modal("premium.lock", context: context) else { return }
            lock = modal; LoomScreens.present(modal, for: window)
        }))
        var received = false
        req.set((combineLatest(context.engine.payments.canPurchasePremium(purpose: purpose) |> take(1), manager.availableProducts |> take(1)) |> deliverOnMainQueue).start(next: { allowed, products in
            received = true
            guard allowed, let current = products.first(where: { $0.id == product.id }) else { cleanup(); finish("cancelled"); return }
            storeDisp.set((manager.buyProduct(current, quantity: quantity, purpose: purpose) |> take(1) |> deliverOnMainQueue).start(next: { _ in
                manager.finishAllTransactions(); _ = updatePremiumPromoConfigurationOnce(account: context.account).start(); cleanup(); finish("paid")
            }, error: { error in
                manager.finishAllTransactions(); cleanup()
                switch error {
                case .generic, .assignFailed: finish("unknown")
                case .network: finish("network")
                case .notAllowed: finish("notAllowed")
                case .cantMakePayments: finish("cantMakePayments")
                case .cancelled: finish("storeCancelled")
                }
            }, completed: { cleanup(); finish("cancelled") }))
        }, completed: { if !received { cleanup(); finish("cancelled") } }))
        return ActionDisposable(action: cleanup)
    }
    #endif
}
