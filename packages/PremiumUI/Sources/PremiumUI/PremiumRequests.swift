import FeatureNavigation
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

extension PremiumBoardingSession: LoomPageBackend {
    private typealias StatusPack = (info: StickerPackCollectionInfo?, emoji: Int64)
    static let supportedMonths: Set<Int32> = [1, 6, 12, 24]
    private static let defaultStatusPackIds: Set<Int64> = [773947703670341676, 2964141614563343]
    private static let businessPerkIds: Set<String> = [
        "business_location", "business_hours", "quick_replies", "greeting_message",
        "away_message", "business_bots", "business_intro", "business_links",
    ]

    public func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .premiumBoarding else { return nil }
        let engine = backend.engine, me = context.peerId, source = self.source, kind: String, disposables = DisposableSet()
        switch source {
        case .deeplink, .profile, .channel_boost: kind = "other"
        default: kind = source.value
        }
        disposables.add(engine.accountData.keepShortcutMessageListUpdated().startStrict())
        disposables.add(engine.accountData.keepCachedTimeZoneListUpdated().startStrict())
        disposables.add(engine.accountData.refreshBusinessChatLinks().startStrict())
        disposables.add(engine.account.viewTracker.peerView(me, updateData: true).start())

        #if APP_STORE
        let products = context.inAppPurchaseManager.availableProducts |> map { $0.filter(\.isSubscription) }
        #else
        let products = Signal<[InAppPurchaseProduct], NoError>.single([])
        #endif
        let stickers = engine.data.get(EngineItem.OrderedLists.ListItems(collectionId: Namespaces.OrderedItemList.CloudPremiumStickers))
            |> map { $0.compactMap { $0.contents.get(RecentMediaItem.self)?.media._parse() } }
        var header: [String: Value] = ["giftId": .null, "giftLimit": .null, "days": .null, "sent": .null], gift = Value.null
        switch source {
        case let .gift(from, to, days, slug, unclaimed):
            header.merge(["days": .integer(days), "sent": .bool(from == me)]) { $1 }
            gift = ["sent": .bool(from == me), "recipient": .bool(to == me), "unclaimed": .bool(unclaimed), "hasCode": .bool(slug != nil),
                    "prefix": .string(context.meUrlPrefix), "rawSlug": .optionalString(slug)]
        case let .limitedGift(item):
            header.merge(["giftId": .string(String(item.file.fileId.id)), "giftLimit": .optionalInt(item.perUserLimit?.total)]) { $1 }
        default: break
        }
        let newPerks = FastSettings.premiumPerks.map(Value.string), linkEntities = backend.hooks.linkEntities
        var revision = 0, logged = false
        disposables.add(combineLatest(queue: .mainQueue(), products, engine.data.get(EngineItem.Configuration.PremiumPromo()), stickers,
            engine.data.subscribe(EngineItem.Peer.Peer(id: me)), engine.data.subscribe(EngineItem.Peer.AdsEnabled(id: me)),
            engine.data.subscribe(EngineItem.Configuration.App()), shownPeer(engine)).start(next: { [weak self] products, promo, stickers, account, adsEnabled, configuration, shownPeer in
            let perks = Self.perkOrder(configuration)
            if !logged {
                logged = true
                engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: "premium.promo_screen_show", peerId: me, data: ["premium_promo_order": perks, "source": source.value])
            }
            self?.receive(promo, stickers, products)
            let prices = promo.premiumProductOptions.map { option in (option, products.first { $0.id == option.storeProductId }?.priceCurrencyAndAmount) }
            let periods: [Value] = prices.compactMap { option, price in
                #if APP_STORE
                if price == nil { return nil }
                #endif
                return Self.supportedMonths.contains(option.months)
                    ? ["months": .integer(option.months), "amount": .integer(price?.amount ?? option.amount), "currency": .string(price?.currency ?? option.currency)] : nil
            }
            guard !periods.isEmpty else { return }
            revision += 1
            let (peer, status) = shownPeer, pack = status?.info
            header.merge([
                "status": .bool(status != nil), "emojiId": .optionalString((peer?.emojiStatus?.fileId).map { String($0) }), "name": .optionalString(peer?.displayTitle),
                "pack": .optionalString(pack?.title), "packShortName": .optionalString(pack?.shortName), "packEmoji": .optionalString(pack == nil ? nil : status.map { String($0.emoji) }),
            ]) { $1 }
            emit(LoomAppDataUpdate([
                "revision": .int(revision), "source": .string(kind), "isPremium": .bool(account?._asPeer().isPremium ?? false), "header": .record(LoomRecord(header)), "gift": gift,
                "periods": .list(periods), "optionPrices": .list(prices.map { ["months": .integer($0.months), "amount": .integer($1?.amount ?? $0.amount)] }),
                "perkOrder": .list(perks.map { ["id": .string($0), "business": .bool(Self.businessPerkIds.contains($0))] }),
                "newPerks": .list(newPerks), "statusText": .string(promo.status), "statusEntities": linkEntities(promo.status, promo.statusEntities),
                "adsEnabled": .bool(adsEnabled), "stickerCount": .int(stickers.count),
            ]))
        }))
        return disposables.dispose
    }

    public func perform(_ action: LoomActionRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .dismissPremiumPerk(id) = action.fields else { return backend.logPremiumAccept(action) }
        FastSettings.dismissPremiumPerk(id)
        return true
    }

    public func write(_: LoomWriteRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }

    private func shownPeer(_ engine: TelegramEngine) -> Signal<(Peer?, StatusPack?), NoError> {
        switch source {
        case let .profile(id):
            return engine.data.get(EngineItem.Peer.Peer(id: id)) |> mapToSignal { value in
                guard let peer = value?._asPeer(), let status = peer.emojiStatus else { return .single((value?._asPeer(), nil)) }
                return engine.stickers.resolveInlineStickers(fileIds: [status.fileId]) |> mapToSignal { files in
                    guard let file = files[status.fileId],
                          let reference = file.attributes.lazy.compactMap({ if case let .CustomEmoji(_, _, _, pack) = $0 { pack } else { nil } }).first else { return .single((peer, nil)) }
                    if case let .id(id, _) = reference, Self.defaultStatusPackIds.contains(id) { return .single((peer, (nil, file.fileId.id))) }
                    if reference == .iconStatusEmoji { return .single((peer, (nil, file.fileId.id))) }
                    return engine.stickers.loadedStickerPack(reference: reference, forceActualized: false) |> mapToSignal { pack in
                        guard case let .result(info, items, _) = pack else { return .complete() }
                        return .single((peer, (info._parse(), (items.first?.file._parse() ?? file).fileId.id)))
                    } |> take(1)
                }
            }
        case let .gift(from, to, _, _, _): return engine.data.get(EngineItem.Peer.Peer(id: from == context.peerId ? to : from)) |> map { ($0?._asPeer(), nil) }
        default: return .single((nil, nil))
        }
    }

    private static func perkOrder(_ configuration: AppConfiguration) -> [String] {
        guard let data = configuration.data else { return [] }
        let order = ["premium_promo_order", "business_promo_order"].flatMap { data[$0] as? [String] ?? [] }.filter { PremiumValue(rawValue: $0) != nil }
        #if DEBUG
        return order + [PremiumValue.rich_formatting.rawValue]
        #else
        return order
        #endif
    }
}

extension PremiumFeaturePages: LoomPageBackend {
    public func observe(_: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? { nil }
    public func perform(_ action: LoomActionRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { backend.logPremiumAccept(action) }
    public func write(_: LoomWriteRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }
}

private extension LoomAppDataAccountBackend {
    func logPremiumAccept(_ action: LoomActionRequest) -> Bool {
        guard action.operation == .logPremiumAccept else { return false }
        engine.accountData.addAppLogEvent(type: "promo_screen_accept")
        return true
    }
}

final class PremiumLimitUsage: LoomBoundLibrary, LoomPageBackend {
    init?(_: LoomScreenArguments) {}

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .limitUsage(kind, group) = read.fields else { return nil }
        let engine = backend.engine, count: Signal<Int?, NoError>
        switch kind {
        case "pinned": count = engine.account.postbox.transaction { $0.getPinnedItemIds(groupId: PeerGroupId(rawValue: Int32(group.asInt ?? 0))).count }
        case "folders": count = engine.peers.updatedChatListFilters() |> take(1) |> map { $0.count }
        case "savedGifs", "favedStickers":
            let list = kind == "savedGifs" ? Namespaces.OrderedItemList.CloudRecentGifs : Namespaces.OrderedItemList.CloudSavedStickers
            count = engine.data.get(EngineItem.OrderedLists.ListItems(collectionId: list)) |> map { $0.count }
        case "publicLinks": count = .single(nil) |> then(backend.publicChannelsAtLimit() |> map { $0.count })
        default: count = .single(nil)
        }
        return (count |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate(LoomAppData.limitUsage(kind: kind, count: $0))) }).dispose
    }

    func perform(_: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }
    func write(_: LoomWriteRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }
}
