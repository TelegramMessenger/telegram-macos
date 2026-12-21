import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountHooks {
    public typealias GiveawayStoreItem = (id: String, currency: String, amount: Int64, multiplied: (Int) -> String)
    public typealias GiveawayHost = (
        initData: (LoomCall) -> (peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool)?,
        prepaidStyle: (Int32) -> (top: String, bottom: String, glyphWidth: Double, glyphHeight: Double),
        storeProducts: () -> Signal<[GiveawayStoreItem], NoError>,
        pickRecipients: (PeerId, Set<PeerId>, LoomCall, @escaping ([PeerId]) -> Void) -> Disposable,
        pickChannel: (Bool, [PeerId], LoomCall, @escaping ([PeerId]) -> Void) -> Disposable,
        pickCountries: ([String], LoomCall, @escaping ([String]) -> Void) -> Void,
        presentCheckout: (BotPaymentInvoiceSource, TelegramMediaInvoice, LoomCall, @escaping (Bool) -> Void) -> Bool,
        buyInApp: (String, Int32, AppStoreTransactionPurpose, Signal<Bool, NoError>, LoomCall, @escaping (String) -> Void) -> Disposable,
        celebrate: (LoomCall) -> Void
    )
}

final class LoomAppDataGiveawayStore {
    struct StarsEntry { let id: String, option: StarsGiveawayOption, store: LoomAppDataAccountHooks.GiveawayStoreItem? }
    struct PremiumEntry { let option: PremiumGiftCodeOption, store: LoomAppDataAccountHooks.GiveawayStoreItem? }
    final class Session {
        let peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool
        var premium: [PremiumEntry] = [], stars: [StarsEntry] = []
        let picker = MetaDisposable(), purchase = MetaDisposable()
        var purchasing = false
        init(peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool) { (self.peerId, self.prepaid, self.isGroup) = (peerId, prepaid, isGroup) }
        deinit { picker.dispose(); purchase.dispose() }
    }
    var sessions: [ObjectIdentifier: Session] = [:]
}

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

extension LoomAppDataAccountBackend {
    private func giveawayPeerRecord(_ peer: Peer) -> Value {
        let title: String
        let isGroup: Bool
        switch peer {
        case let user as TelegramUser:
            let full = [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            title = full.isEmpty ? (user.phone ?? "") : full; isGroup = false
        case let channel as TelegramChannel:
            title = channel.title
            if case .group = channel.info { isGroup = true } else { isGroup = false }
        case let group as TelegramGroup: title = group.title; isGroup = true
        case let community as TelegramCommunity: title = community.title; isGroup = false
        default: title = ""; isGroup = false
        }
        return .record([
            "id": .peerKey(peer.id), "title": .string(title), "avatar": .string(hooks.avatarName(peer.id)),
            "private": .bool(peer.addressName == nil), "group": .bool(isGroup),
        ])
    }

    private func giveawaySession(_ call: LoomCall, _ host: LoomAppDataAccountHooks.GiveawayHost) -> LoomAppDataGiveawayStore.Session? {
        guard let origin = call.origin else { return nil }
        let key = ObjectIdentifier(origin)
        if let existing = giveawayStore.sessions[key] { return existing }
        guard let info = host.initData(call) else { return nil }
        let session = LoomAppDataGiveawayStore.Session(peerId: info.peerId, prepaid: info.prepaid, isGroup: info.isGroup)
        giveawayStore.sessions[key] = session
        return session
    }

    func startGiveawaySetup(_ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let host = hooks.giveawayHost(), let origin = call.origin, let session = giveawaySession(call, host) else {
            emit(.emptyUpdate); return {}
        }
        let key = ObjectIdentifier(origin), store = giveawayStore
        let signal = combineLatest(engine.data.get(EngineItem.Peer.Peer(id: session.peerId)), engine.data.get(EngineItem.Configuration.App())) |> deliverOnMainQueue
        let d = signal.start(next: { [weak self] peer, config in
            guard let self else { return }
            let rawPeer = peer?._asPeer(), now = Int(Date().timeIntervalSince1970)
            let duration = Int((config.data?["giveaway_period_max"] as? Double) ?? Double(7 * 24 * 60 * 60))
            let peerLimit = Int((config.data?["giveaway_add_peers_max"] as? Double) ?? 10)
            let boostsPerGift = Int((config.data?["boosts_per_sent_gift"] as? Double) ?? 4)
            let prepaidValue: Value = session.prepaid.map { prepaid in
                let (kind, months, stars, boosts): (String, Int32, Int64, Int32) = switch prepaid.prize {
                case let .premium(value): ("premium", value, 0, 0)
                case let .stars(count, value): ("stars", 0, count, value)
                }
                let style = host.prepaidStyle(months)
                return .record([
                    "kind": .string(kind), "months": .int(Int(months)), "stars": .int(Int(stars)),
                    "quantity": .int(Int(prepaid.quantity)), "boosts": .int(Int(boosts)),
                    "glyphWidth": .double(style.glyphWidth), "glyphHeight": .double(style.glyphHeight),
                    "top": .string(style.top), "bottom": .string(style.bottom),
                ])
            } ?? .null
            #if APP_STORE
            let appStore = true
            #else
            let appStore = false
            #endif
            let record: Value = .record([
                "ready": true, "peer": rawPeer.map(self.giveawayPeerRecord) ?? .null, "group": .bool(session.isGroup),
                "peerLimit": .int(peerLimit), "boostsPerGift": .int(boostsPerGift),
                "date": .int(now + min(duration, 3 * 24 * 60 * 60)), "maximumDate": .int(now + duration),
                "prepaid": prepaidValue, "appStore": .bool(appStore),
            ])
            emit(LoomAppDataUpdate(record, native: rawPeer.map { [$0] }))
        })
        return {
            d.dispose()
            session.picker.set(nil)
            session.purchase.set(nil)
            session.purchasing = false
            if store.sessions[key] === session { store.sessions[key] = nil }
        }
    }

    func startGiveawayPremiumOptions(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host = hooks.giveawayHost(), let session = giveawaySession(call, host) else { emit(.null); return {} }
        return (combineLatest(engine.payments.premiumGiftCodeOptions(peerId: session.peerId), host.storeProducts()) |> deliverOnMainQueue).start(next: { options, store in
            let entries = options.filter { $0.months > 0 && $0.users > 0 }.map { option in
                LoomAppDataGiveawayStore.PremiumEntry(option: option, store: store.first { $0.id == option.storeProductId })
            }
            session.premium = entries
            let monthly = store.first { $0.id == "org.telegram.telegramPremium.monthly" }?.amount
                ?? options.first { $0.storeProductId == "org.telegram.telegramPremium.threeMonths.code_x1" && $0.months > 0 }.map { $0.amount / Int64($0.months) }
                ?? 1
            let quantities = Array(Set(entries.map(\.option.users) + Array(1...10) + [25, 50]))
            emit(.record([
                "monthly": .int(Int(monthly)),
                "options": .list(entries.map { entry in
                    let currency = entry.store?.currency ?? entry.option.currency
                    let amount = entry.store?.amount ?? entry.option.amount
                    let totals = entry.store.map { sp in Dictionary(uniqueKeysWithValues: quantities.map { (String($0), Value.string(sp.multiplied(Int($0)))) }) } ?? [:]
                    return .record(["months": .int(Int(entry.option.months)), "users": .int(Int(entry.option.users)), "currency": .string(currency), "amount": .int(Int(amount)), "storeTotals": .record(totals)])
                }),
            ]))
        }).dispose
    }

    func startGiveawayStarOptions(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host = hooks.giveawayHost(), let session = giveawaySession(call, host) else { emit(.null); return {} }
        return (combineLatest(engine.payments.starsGiveawayOptions(), host.storeProducts()) |> deliverOnMainQueue).start(next: { options, store in
            let entries = options.map { option in
                LoomAppDataGiveawayStore.StarsEntry(id: String(option.count), option: option, store: store.first { $0.id == option.storeProductId })
            }
            session.stars = entries
            emit(.list(entries.map { entry in
                let o = entry.option, currency = entry.store?.currency ?? o.currency, amount = entry.store?.amount ?? o.amount
                return .record([
                    "id": .string(entry.id), "stars": .int(Int(o.count)), "amount": .int(Int(amount)), "currency": .string(currency),
                    "boosts": .int(Int(o.yearlyBoosts)), "default": .bool(o.isDefault), "extended": .bool(o.isExtended),
                    "winners": .list(o.winners.map { .record(["users": .int(Int($0.users)), "perUser": .int(Int($0.starsPerUser)), "default": .bool($0.isDefault)]) }),
                ])
            }))
        }).dispose
    }

    func performGiveawayAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host = hooks.giveawayHost() else { return }
        if requestAction.operation == .giveawayCelebrate { host.celebrate(call); return }
        guard let session = giveawaySession(call, host) else { return }
        func fetchPeers(_ ids: [PeerId], next: @escaping ([Peer]) -> Void) {
            guard !ids.isEmpty else { return next([]) }
            let sig = engine.data.get(EngineDataList(ids.map(EngineItem.Peer.Peer.init(id:)))) |> map { $0.compactMap { $0?._asPeer() } } |> deliverOnMainQueue
            session.picker.set(sig.start(next: next))
        }
        switch requestAction.fields {
        case .giveawayPickRecipients(let event, let inputRecipients):
            let selected = Set((inputRecipients).compactMap { Int64($0.text).map(PeerId.init) })
            session.picker.set(host.pickRecipients(session.peerId, selected, call) { [weak self] ids in
                if ids.isEmpty { call.send(event, [.list([])]); return }
                fetchPeers(ids) { peers in
                    guard let self else { return }
                    call.send(event, [.list(peers.map(self.giveawayPeerRecord))])
                }
            })
        case .giveawayPickChannel(let event, let inputExcluded):
            let excluded = (inputExcluded).compactMap { Int64($0.text).map(PeerId.init) }
            session.picker.set(host.pickChannel(session.isGroup, excluded, call) { [weak self] ids in
                fetchPeers(ids) { peers in
                    guard let self, let peer = peers.first else { return }
                    self.present([peer], for: call)
                    call.send(event, [self.giveawayPeerRecord(peer)])
                }
            })
        case .giveawayPickCountries(let event, let inputIds):
            host.pickCountries((inputIds).map(\.text), call) { codes in
                call.send(event, [.list(codes.map(Value.string))])
            }
        case .giveawayPurchase(let event, let inputDraft):
            guard !session.purchasing else { return }
            guard let draft = GiveawayDraft(Value.record(inputDraft), sponsor: session.peerId) else { call.send(event, ["failed"]); return }
            session.purchasing = true
            let randomId = Int64.random(in: .min ..< .max)
            let finish: (String) -> Void = { [weak session] result in
                guard let session, session.purchasing else { return }
                session.purchasing = false
                session.purchase.set(nil)
                call.send(event, [.string(result)])
            }
            if let prepaid = session.prepaid {
                let purpose: LaunchGiveawayPurpose = switch prepaid.prize {
                case .premium: .premium
                case let .stars(stars, _): .stars(stars: stars, users: prepaid.quantity)
                }
                let sig = engine.payments.launchPrepaidGiveaway(peerId: session.peerId, id: prepaid.id, purpose: purpose, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date)
                session.purchase.set((sig |> deliverOnMainQueue).start(error: { _ in finish("failed") }, completed: { finish("paid") }))
                return
            }
            let productUsers = draft.mode == "specific" ? 1 : draft.quantity
            let invoice: BotPaymentInvoiceSource, store: (String, Int32, AppStoreTransactionPurpose)?
            if draft.mode == "stars", let entry = session.stars.first(where: { $0.id == draft.starId }),
               entry.option.winners.contains(where: { $0.users == draft.quantity }) {
                let o = entry.option
                invoice = .starsGiveaway(stars: o.count, boostPeer: session.peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date, currency: o.currency, amount: o.amount, users: draft.quantity)
                store = entry.store.map { ($0.id, 1, .starsGiveaway(stars: o.count, boostPeer: session.peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date, currency: $0.currency, amount: $0.amount, users: draft.quantity)) }
            } else if draft.mode == "random" || draft.mode == "specific",
                      let entry = session.premium.first(where: { $0.option.months == draft.months && $0.option.users == productUsers }) {
                let o = entry.option
                if draft.mode == "specific" {
                    guard draft.recipients.count == Int(draft.quantity) else { return finish("failed") }
                    let gift = PremiumGiftCodeOption(users: draft.quantity, months: o.months, storeProductId: nil, storeQuantity: 0, currency: o.currency, amount: o.amount)
                    invoice = .giftCode(users: draft.recipients, currency: gift.currency, amount: gift.amount, option: gift, text: nil, entities: nil)
                    store = entry.store.map { ($0.id, draft.quantity, .giftCode(peerIds: draft.recipients, boostPeer: session.peerId, currency: $0.currency, amount: $0.amount, text: nil, entities: nil)) }
                } else {
                    invoice = .premiumGiveaway(boostPeer: session.peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date, currency: o.currency, amount: o.amount, option: o)
                    store = entry.store.map { ($0.id, o.storeQuantity, .giveaway(boostPeer: session.peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: randomId, untilDate: draft.date, currency: $0.currency, amount: $0.amount)) }
                }
            } else { return finish("failed") }
            #if APP_STORE
            if let (productId, qty, purpose) = store {
                session.purchase.set(host.buyInApp(productId, qty, purpose, engine.payments.canPurchasePremium(purpose: purpose), call, finish))
                return
            }
            #endif
            var received = false
            session.purchase.set((engine.payments.fetchBotPaymentInvoice(source: invoice) |> deliverOnMainQueue).start(next: { result in
                received = true
                if !host.presentCheckout(invoice, result, call, { finish($0 ? "paid" : "cancelled") }) { finish("cancelled") }
            }, error: { _ in finish("invoiceMissing") }, completed: { if !received { finish("cancelled") } }))
        default: break
        }
    }
}
