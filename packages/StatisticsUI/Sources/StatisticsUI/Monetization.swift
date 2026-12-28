import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Localization
import PeerDisplayName
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

final class Monetization {
    let engine: TelegramEngine, id: EnginePeer.Id
    init(_ engine: TelegramEngine, _ id: EnginePeer.Id) { self.engine = engine; self.id = id }

    var pages: [String: StarsTransactionsContext] = [:]
    func transactions(_ key: String, _ mode: StarsTransactionsContext.Mode = .all) -> StarsTransactionsContext {
        let page = engine.payments.peerStarsTransactionsContext(subject: .peer(peerId: id, ton: key == "TON"), mode: mode)
        pages[key] = page
        page.loadMore()
        return page
    }
    var entries: [String: (native: StarsContext.State.Transaction, peer: EnginePeer?)] = [:]
    var allowedToggle: Bool?

    func stars(_ hooks: LoomAppDataAccountHooks) -> AppDataSignal {
        let charts = LoomAppDataChartStore()
        let revenue = engine.payments.peerStarsRevenueContext(peerId: id, ton: false)
        let all = transactions("all"), incoming = transactions("incoming", .incoming), outgoing = transactions("outgoing", .outgoing)
        let showAds = id != engine.account.peerId
        let adsUrl: Signal<String?, NoError> = showAds ? .single(nil) |> then(engine.peers.requestStarsRevenueAdsAccountlUrl(peerId: id)) : .single(nil)
        var cachedStats: StarsRevenueStats?, chart: Value = .null
        return combineLatest(revenue.state, all.state, incoming.state, outgoing.state, adsUrl) |> deliverOnMainQueue |> map { [self, weak context = hooks.context] rev, allState, inState, outState, url in
            guard let stats = rev.stats ?? cachedStats else {
                return LoomAppDataUpdate(["loaded": false, "showAds": .bool(showAds), "chart": charts.skeleton("revenue", seriesCount: 1)])
            }
            if cachedStats?.revenueGraph != stats.revenueGraph {
                chart = stats.revenueGraph.isEmpty ? .null : charts.record("revenue", stats.revenueGraph, kind: .currency, seriesCount: 1, currency: "XTR", rate: stats.usdRate)
            }
            cachedStats = stats
            var media = Media()
            let result = ["all": allState, "incoming": inState, "outgoing": outState].mapValues { page -> Value in
                ["rows": .list(rows(page.transactions, &media)), "canLoadMore": .bool(page.canLoadMore), "loading": .bool(page.isLoading)]
            }
            let available = stats.balances.availableBalance.amount, current = stats.balances.currentBalance.amount
            let value: Value = [
                "loaded": true, "available": .integer(available.value), "availableNanos": .integer(available.nanos),
                "current": .integer(current.value), "currentNanos": .integer(current.nanos), "usdRate": .double(stats.usdRate),
                "withdrawEnabled": .bool(stats.balances.withdrawEnabled),
                "withdrawalDeadline": .optionalInt(stats.balances.nextWithdrawalTimestamp),
                "clockOffset": .double(context?.timeDifference ?? 0), "showAds": .bool(showAds), "adsUrl": .optionalString(url),
                "pages": .record(result), "chart": chart,
            ]
            return LoomAppDataUpdate(value, native: media.assets)
        } |> afterDisposed { withExtendedLifetime(revenue) {} }
    }

    func revenue(_ hooks: LoomAppDataAccountHooks, onlyTon: Bool) -> AppDataSignal {
        let charts = LoomAppDataChartStore()
        let tonStats = engine.payments.peerStarsRevenueContext(peerId: id, ton: true)
        let tonTx = transactions("TON"), starTx = onlyTon ? nil : transactions("XTR")
        let starStats = onlyTon ? nil : engine.payments.peerStarsRevenueContext(peerId: id, ton: false)
        let adsURL: Signal<String?, NoError> = starStats == nil ? .single(nil) : .single(nil) |> then(engine.peers.requestStarsRevenueAdsAccountlUrl(peerId: id))
        let starsSignal = starStats.map { $0.state |> map(Optional.init) } ?? .single(nil)
        let starHistorySignal = starTx.map { $0.state |> map(Optional.init) } ?? .single(nil)
        return combineLatest(tonStats.state, tonTx.state, engine.data.get(EngineItem.Peer.Peer(id: id)), starsSignal, starHistorySignal, adsURL, engine.data.subscribe(EngineItem.Configuration.App())) |> deliverOnMainQueue |> map { [self, weak context = hooks.context] (ton: StarsRevenueStatsContextState, tonHistory: StarsTransactionsContext.State, peer: EnginePeer?, stars: StarsRevenueStatsContextState?, starHistory: StarsTransactionsContext.State?, adsURL: String?, config: AppConfiguration) -> LoomAppDataUpdate in
            let tonData = ton.stats, starData = stars?.stats
            func balance(_ stats: StarsRevenueStats?, _ key: KeyPath<StarsRevenueStats.Balances, CurrencyAmount>) -> Value {
                let amount = stats?.balances[keyPath: key].amount ?? .zero
                return ["amount": .integer(amount.value), "nanos": .integer(amount.nanos), "rate": .double(stats?.usdRate ?? 0)]
            }
            var media = Media()
            if tonData != nil { charts.clear("topHoursSkeleton"); charts.clear("adRevenueSkeleton") }
            func graphRecord(_ key: String, _ graph: StatsGraph?, _ kind: LoomAppDataChartStore.Kind, _ currency: String = "", _ rate: Double = 1) -> Value? {
                guard let graph, !graph.isEmpty else { charts.clear(key); return nil }
                return ["id": .string(key), "chart": charts.record(key, graph, kind: kind, seriesCount: 1, currency: currency, rate: rate)]
            }
            let graphs = [
                graphRecord("topHours", tonData?.topHoursGraph, .hourlyStep, "", 1),
                graphRecord("adRevenue", tonData?.revenueGraph, .currency, "TON", tonData?.usdRate ?? 0),
                graphRecord("starsRevenue", starData?.revenueGraph, .currency, "XTR", starData?.usdRate ?? 0),
            ].compactMap { $0 }
            let value: Value = [
                "loaded": .bool(tonData != nil),
                "skeletonCharts": tonData == nil ? .list([charts.skeleton("topHoursSkeleton", seriesCount: 2), charts.skeleton("adRevenueSkeleton", seriesCount: 1)]) : .list([]),
                "hasStarsHistory": .bool(starTx != nil),
                "isBot": .bool({ if case let .user(u)? = peer { return u.botInfo != nil }; return false }()),
                "isChannel": .bool({ if case let .channel(c)? = peer, case .broadcast = c.info { return true }; return false }()),
                "isCreator": .bool({ if case let .channel(c)? = peer { return c.flags.contains(.isCreator) }; if case let .legacyGroup(g)? = peer, case .creator = g.role { return true }; return false }()),
                "graphs": .list(graphs), "ton": balance(tonData, \.availableBalance), "totalTon": balance(tonData, \.overallRevenue),
                "stars": starData.map { balance($0, \.availableBalance) } ?? .null, "totalStars": starData.map { balance($0, \.overallRevenue) } ?? .null,
                "tonWithdrawal": .bool(config.data?["channel_revenue_withdrawal_enabled"] as? Bool ?? false),
                "canWithdrawTon": .bool(tonData?.balances.withdrawEnabled == true),
                "canWithdrawStars": .bool(starData?.balances.withdrawEnabled == true),
                "unlockAt": .int(Int(starData?.balances.nextWithdrawalTimestamp ?? 0)),
                "clockOffset": .int(Int(context?.timeDifference ?? 0)),
                "adsURL": .string(adsURL ?? ""),
                "affiliate": .bool(config.data?["starref_connect_allowed"] as? Bool ?? false),
                "withdrawalMinimum": .int((config.data?["stars_revenue_withdrawal_min"] as? Double).map(Int.init) ?? 1000),
                "withdrawalBalance": .string(starData?.balances.availableBalance.amount.stringValue ?? ""),
                "tonRows": .list(rows(tonHistory.transactions, &media, revenue: true, owner: peer)), "starRows": .list(rows(starHistory?.transactions ?? [], &media, revenue: true, owner: peer)),
                "tonLoading": .bool(tonHistory.isLoading), "starsLoading": .bool(starHistory?.isLoading == true),
                "moreTon": .bool(tonHistory.canLoadMore), "moreStars": .bool(starHistory?.canLoadMore == true),
            ]
            return LoomAppDataUpdate(value, native: media.assets)
        } |> afterDisposed { withExtendedLifetime((tonStats, starStats)) {} }
    }

    func adControls(_ active: Bool) -> AppDataSignal {
        guard active else { return .single(.emptyUpdate) }
        let status: Signal<(ChannelBoostStatus?, MyBoostStatus?), NoError> = .single((nil, nil))
            |> then(combineLatest(engine.peers.getChannelBoostStatus(peerId: id), engine.peers.getMyBoostStatus()))
        let restricted = engine.data.subscribe(EngineItem.Peer.AdsRestricted(id: id))
        let config = engine.data.subscribe(EngineItem.Configuration.App())
        return combineLatest(status, restricted, config) |> deliverOnMainQueue |> map { [self] status, restricted, config in
            let level = config.channelRestrictAdsLevel
            allowedToggle = status.0.map { $0.level >= level } == true ? !restricted : nil
            return LoomAppDataUpdate(["restricted": .bool(restricted), "level": .int(Int(level)),
                                      "boostLevel": .optionalInt(status.1 == nil ? nil : status.0?.level)])
        }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let key = String(id.toInt64())
        switch action.fields {
        case let .monetizationLoadMore(peer, scope) where peer == key: pages[scope]?.loadMore()
        case let .monetizationOpenTransaction(peer, txId) where peer == key:
            guard let entry = entries[txId],
                  let context = (call.ownerScreen?.account as? any AccountContextProtocol) ?? (backend.hooks.context as? any AccountContextProtocol),
                  let modal = LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(id.toInt64()))], native: ["peer": entry.peer as Any, "transaction": entry.native]) else { return true }
            let view = call.origin as? LoomView
            LoomScreens.present(modal, for: view?.handlerWindow ?? context.window, source: entry.native.count.currency == .stars ? (view.map { .element(txId, in: $0) } ?? .automatic) : .automatic)
        case let .monetizationSetAdsRestricted(peer, restricted) where peer == key:
            guard allowedToggle == restricted else { return true }
            let context = (call.ownerScreen?.account as? any AccountContextProtocol) ?? (backend.hooks.context as? any AccountContextProtocol)
            backend.setStatisticsAdsRestricted(restricted, for: id) {
                if let context { LoomAppUI.info(translate(key: "UnknownError", []), for: call.window(in: context)) }
            }
        case let .monetizationAuthorizeWithdrawal(peer, event, input, title, desc, flood, failed, minError) where peer == key:
            backend.hooks.requestPassword(title, desc, call) { [engine, id] password in
                engine.peers.requestStarsRevenueWithdrawalUrl(peerId: id, ton: input == nil, amount: input.map(Int64.init), password: password)
                |> deliverOnMainQueue |> afterNext { call.send(event, [.string($0)]) } |> ignoreValues
                |> mapError { error in
                    switch error {
                    case .invalidPassword: .wrong
                    case .limitExceeded: .custom(flood)
                    case .amountTooSmall: .custom(minError.isEmpty ? failed : minError)
                    case .generic: .generic
                    default: .custom(failed)
                    }
                }
            }
        default: return false
        }
        return true
    }

    private struct Media {
        var peers: [EnginePeer] = [], stickers: [TelegramMediaFile] = []
        var images: [String: ImageMediaReference] = [:], files: [String: FileMediaReference] = [:], photos: [String: TelegramMediaWebFile] = [:]
        var assets: LoomAppDataNatives { LoomAppDataNatives(items: [peers.map { $0._asPeer() }, LoomAppDataImages(images, webFiles: photos, files: files), stickers]) }
    }

    private func rows(_ list: [StarsContext.State.Transaction], _ media: inout Media, revenue: Bool = false, owner: EnginePeer? = nil) -> [Value] {
        list.map { native in
            let (source, peer) = LoomAppDataAccountBackend.monetizationSource(native.peer)
            let amount = native.count.amount, preview = LoomAppDataAccountBackend.monetizationGift(native)
            let id: String
            if revenue {
                let legacy = source == "apiLimitExtension" ? source : source.lowercased()
                let identifier = "\(amount > .zero ? "incoming" : "outgoing")(StarsUI.Star_TransactionType.Source.\(legacy))"
                id = "transaction.\(native.count.currency == .ton ? "TON" : "XTR").\(native.id).\(identifier).\(native.flags.contains(.isRefund))"
            } else {
                id = "transaction.\(source).\(amount.value > 0 ? "+" : "-").\(native.id)"
            }
            entries[id] = (native: native, peer: native.count.currency == .ton ? owner ?? peer : peer)
            if let peer { media.peers.append(peer) }
            if let preview { media.stickers.append(preview) }
            let paidMedia = revenue && LoomAppDataAccountBackend.bindPaidMedia(native, id, &media.images, &media.files)
            if !paidMedia && (native.media.isEmpty || native.paidMessageId == nil) { media.photos[id] = native.photo }
            let image = paidMedia || media.photos[id] != nil ? "media:" + id : peer?.id.avatarName ?? ""
            var fields: [String: Value] = [
                "id": .string(id), "source": .string(source), "title": .string(peer.map { PeerDisplayRule.named($0._asPeer()) } ?? ""),
                "date": .integer(native.date), "description": .optionalString(native.description),
                "amountValue": .integer(amount.value), "amountNanos": .integer(amount.nanos),
                "isTon": .bool(native.count.currency == .ton), "image": .string(image), "paidMedia": .bool(paidMedia),
                "mediaPurchase": .bool(!native.media.isEmpty), "gift": .bool(native.starGift != nil),
                "preview": preview.map { .string(String($0.fileId.id)) } ?? .null,
                "giftResale": .bool(native.flags.contains(.isStarGiftResale)), "giftBid": .bool(native.flags.contains(.isStarGiftAuctionBid)),
                "refund": .bool(native.flags.contains(.isRefund)), "sentGift": .bool(native.flags.contains(.isGift)),
                "reaction": .bool(native.flags.contains(.isReaction)), "prize": .bool(native.giveawayMessageId != nil),
                "paidMessages": .optionalInt(native.paidMessageCount),
                "premiumMonths": .optionalInt(native.premiumGiftMonths),
                "commission": .optionalInt(native.starrefCommissionPermille),
                "broadcast": .optionalInt(native.floodskipNumber),
                "subscription": .optionalInt(native.subscriptionPeriod),
                "tonTitle": .string(native.title ?? ""), "failed": .bool(native.flags.contains(.isFailed)),
                "pending": .bool(native.flags.contains(.isPending)),
            ]
            if revenue {
                fields["adsProceedsFromDate"] = .optionalInt(native.adsProceedsFromDate)
                fields["adsProceedsToDate"] = .optionalInt(native.adsProceedsToDate)
            }
            return .record(fields)
        }
    }
}
