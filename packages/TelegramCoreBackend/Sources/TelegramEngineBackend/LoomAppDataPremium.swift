import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    private static let supportedPremiumMonths: Set<Int32> = [1, 6, 12, 24]
    private static let defaultStatusPackIds: Set<Int64> = [773947703670341676, 2964141614563343]
    private static let businessPerkIds: Set<String> = [
        "business_location", "business_hours", "quick_replies", "greeting_message",
        "away_message", "business_bots", "business_intro", "business_links",
    ]

    func observePremiumBoarding(_ spec: Value, call: LoomCall, emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard case let .record(fields) = spec, let source = fields["source"]?.asString else { emit(.emptyUpdate); return {} }
        let rawSource = fields["rawSource"]?.asString ?? source, peerId = fields["peerId"].flatMap(LoomAppDataRecords.peerId)
        let giftSpec: (from: PeerId, to: PeerId, days: Int, slug: String?, unclaimed: Bool)?
        if case let .record(g)? = fields["gift"], let from = g["from"].flatMap(LoomAppDataRecords.peerId),
           let to = g["to"].flatMap(LoomAppDataRecords.peerId), let days = g["days"]?.asInt {
            giftSpec = (from, to, days, g["slug"]?.asString, g["unclaimed"]?.isTruthy == true)
        } else { giftSpec = nil }
        let giftId = fields["giftId"]?.asString, giftLimit = fields["giftLimit"]?.asInt
        let accountPeerId = engine.account.peerId, disposables = DisposableSet()
        disposables.add(engine.accountData.keepShortcutMessageListUpdated().startStrict())
        disposables.add(engine.accountData.keepCachedTimeZoneListUpdated().startStrict())
        disposables.add(engine.accountData.refreshBusinessChatLinks().startStrict())
        disposables.add(engine.account.viewTracker.peerView(accountPeerId, updateData: true).start())

        let storeProducts: Signal<[(id: String, amount: Int64, currency: String)], NoError> =
            (hooks.hostObject("premium.storeProducts", call) as? Promise<[(id: String, amount: Int64, currency: String)]>)?.get() ?? .single([])
        let mediaSink = hooks.hostObject("premium.media", call) as? Promise<(PremiumPromoConfiguration, [TelegramMediaFile])>
        let adsEnabled = engine.data.subscribe(EngineItem.Peer.AdsEnabled(id: accountPeerId))
        let isPremium = engine.data.subscribe(EngineItem.Peer.Peer(id: accountPeerId)) |> map { $0?._asPeer().isPremium ?? false }
        let appConfig = engine.data.subscribe(EngineItem.Configuration.App())
        let promo = engine.data.get(EngineItem.Configuration.PremiumPromo())
        let key: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudPremiumStickers)
        let stickers = engine.account.postbox.combinedView(keys: [key]) |> take(1) |> map {
            ($0.views[key] as? OrderedItemListView)?.items.compactMap { $0.contents.get(RecentMediaItem.self)?.media._parse() } ?? []
        }
        let peerStatus = boardingSourcePeer(peerId: peerId, gift: giftSpec.map { ($0.from, $0.to) })
        let newPerks = FastSettings.premiumPerks.map(Value.string), prefix = hooks.context?.meUrlPrefix ?? "https://t.me/", linkEntities = hooks.linkEntities, engine = self.engine
        var revision = 0, loggedShow = false

        disposables.add(combineLatest(queue: .mainQueue(), storeProducts, promo, stickers, isPremium, adsEnabled, appConfig, peerStatus).start(next: { products, promo, stickers, isPremium, adsEnabled, appConfig, peerAndStatus in
            let perkValues = Self.premiumOrder(from: appConfig)
            if !loggedShow {
                loggedShow = true
                engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: "premium.promo_screen_show", peerId: accountPeerId,
                    data: ["premium_promo_order": perkValues, "source": rawSource])
            }
            mediaSink?.set(.single((promo, stickers)))
            let periods: [Value] = promo.premiumProductOptions.compactMap { option in
                guard Self.supportedPremiumMonths.contains(option.months) else { return nil }
                let product = products.first { $0.id == option.storeProductId }
                #if APP_STORE
                if product == nil { return nil }
                #endif
                return .record(["months": .int(Int(option.months)), "amount": .int(Int(product?.amount ?? option.amount)), "currency": .string(product?.currency ?? option.currency)])
            }
            guard !periods.isEmpty else { return }
            revision += 1
            let optionPrices: [Value] = promo.premiumProductOptions.map { option in
                .record(["months": .int(Int(option.months)), "amount": .int(Int(products.first { $0.id == option.storeProductId }?.amount ?? option.amount))])
            }
            let peer = peerAndStatus.0, status = peerAndStatus.1, custom = status?.0 == nil ? nil : status
            var headerFields: [String: Value] = ["status": .bool(status != nil)]
            headerFields["emojiId"] = peer?.emojiStatus.map { .string(String($0.fileId)) } ?? .null
            headerFields["giftId"] = giftId.map(Value.string) ?? .null
            headerFields["name"] = peer.map { .string(LoomTelegramReadHooks.current.peerDisplayTitle($0)) } ?? .null
            headerFields["pack"] = custom?.0.map { .string($0.title) } ?? .null
            headerFields["packShortName"] = custom?.0.map { .string($0.shortName) } ?? .null
            headerFields["packEmoji"] = custom.map { .string(String($0.1)) } ?? .null
            headerFields["days"] = giftSpec.map { .int($0.days) } ?? .null
            headerFields["sent"] = giftSpec.map { .bool($0.from == accountPeerId) } ?? .null
            headerFields["giftLimit"] = giftLimit.map(Value.int) ?? .null
            let header = Value.record(headerFields)
            let giftRecord: Value = giftSpec.map { gift in
                .record(["sent": .bool(gift.from == accountPeerId), "recipient": .bool(gift.to == accountPeerId),
                         "unclaimed": .bool(gift.unclaimed), "hasCode": .bool(gift.slug != nil),
                         "prefix": .string(prefix), "rawSlug": gift.slug.map(Value.string) ?? .null])
            } ?? .null
            emit(LoomAppDataUpdate(.record([
                "revision": .int(revision), "source": .string(source), "isPremium": .bool(isPremium), "header": header, "gift": giftRecord,
                "periods": .list(periods), "optionPrices": .list(optionPrices),
                "perkOrder": .list(perkValues.map { .record(["id": .string($0), "business": .bool(Self.businessPerkIds.contains($0))]) }),
                "newPerks": .list(newPerks), "statusText": .string(promo.status),
                "statusEntities": linkEntities(promo.status, promo.statusEntities), "adsEnabled": .bool(adsEnabled), "stickerCount": .int(stickers.count),
            ])))
        }))
        return { disposables.dispose() }
    }

    private func boardingSourcePeer(peerId: PeerId?, gift: (from: PeerId, to: PeerId)?) -> Signal<(Peer?, (StickerPackCollectionInfo?, Int64)?), NoError> {
        if let peerId {
            return engine.data.get(EngineItem.Peer.Peer(id: peerId)) |> mapToSignal { [engine] value in
                guard let peer = value?._asPeer(), let status = peer.emojiStatus else { return .single((value?._asPeer(), nil)) }
                return engine.stickers.resolveInlineStickers(fileIds: [status.fileId]) |> mapToSignal { files in
                    guard let file = files[status.fileId],
                          let reference = file.attributes.compactMap({ if case let .CustomEmoji(_, _, _, ref) = $0 { return ref }; return nil }).first else {
                        return .single((peer, nil))
                    }
                    if case let .id(id, _) = reference, Self.defaultStatusPackIds.contains(id) { return .single((peer, (nil, file.fileId.id))) }
                    if reference == .iconStatusEmoji { return .single((peer, (nil, file.fileId.id))) }
                    return engine.stickers.loadedStickerPack(reference: reference, forceActualized: false)
                        |> map { pack -> (Peer?, (StickerPackCollectionInfo?, Int64)?) in
                            if case let .result(info, items, _) = pack { return (peer, (info._parse(), (items.first?.file._parse() ?? file).fileId.id)) }
                            return (peer, nil)
                        } |> filter { $0.1 != nil } |> take(1)
                }
            }
        }
        guard let gift else { return .single((nil, nil)) }
        return engine.data.get(EngineItem.Peer.Peer(id: gift.from == engine.account.peerId ? gift.to : gift.from)) |> map { ($0?._asPeer(), nil) }
    }

    private static func premiumOrder(from configuration: AppConfiguration) -> [String] {
        var values: [String] = []
        if let data = configuration.data {
            if let order = data["premium_promo_order"] as? [String] { values.append(contentsOf: order.filter { PremiumValue(rawValue: $0) != nil }) }
            if let order = data["business_promo_order"] as? [String] { values.append(contentsOf: order.filter { PremiumValue(rawValue: $0) != nil }) }
            #if DEBUG
            values.append(PremiumValue.rich_formatting.rawValue)
            #endif
        }
        return values
    }
}
