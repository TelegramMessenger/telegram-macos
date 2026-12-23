import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LoomPasswordCheckError: Error {
    case wrong, generic, custom(String)
}

final class LoomMonetizationStore {
    struct Entry { let native: StarsContext.State.Transaction, peer: EnginePeer?, tonPeer: EnginePeer? }
    var pages: [String: StarsTransactionsContext] = [:]
    var entries: [String: Entry] = [:]
    var boostStatus: ChannelBoostStatus?
    var adsRestricted = false
    var adsLevel: Int32 = 50
    let adsRequest = MetaDisposable()
    deinit { adsRequest.dispose() }
}

extension LoomAppDataAccountBackend {
    func starMonetization(_ id: PeerId) -> AppDataSignal {
        let account = engine.account, engine = engine, charts = LoomAppDataChartStore(parse: hooks.chartData)
        chartStores.add(charts)
        let store = monetizationStore(for: id)
        let revenue = StarsRevenueStatsContext(account: account, peerId: id, ton: false)
        let subject = StarsTransactionsContext.Subject.peer(peerId: id, ton: false)
        let all = engine.payments.peerStarsTransactionsContext(subject: subject, mode: .all)
        let incoming = engine.payments.peerStarsTransactionsContext(subject: subject, mode: .incoming)
        let outgoing = engine.payments.peerStarsTransactionsContext(subject: subject, mode: .outgoing)
        store.pages["all"] = all; store.pages["incoming"] = incoming; store.pages["outgoing"] = outgoing
        revenue.reload(); all.loadMore(); incoming.loadMore(); outgoing.loadMore()
        let showAds = id != account.peerId
        let adsUrl: Signal<String?, NoError> = showAds ? .single(nil) |> then(engine.peers.requestStarsRevenueAdsAccountlUrl(peerId: id)) : .single(nil)
        var cachedStats: StarsRevenueStats?, skeleton: Value?, lastGraph: StatsGraph?, chart: Value = .null
        let clockOffset = { [weak context = hooks.context] in context?.timeDifference ?? 0 }
        return combineLatest(revenue.state, all.state, incoming.state, outgoing.state, adsUrl) |> deliverOnMainQueue |> map { rev, allState, inState, outState, url in
            guard let stats = rev.stats ?? cachedStats else {
                let skel = skeleton ?? charts.skeleton("revenue", seriesCount: 1)
                skeleton = skel
                return LoomAppDataUpdate(["loaded": false, "showAds": .bool(showAds), "chart": skel])
            }
            cachedStats = stats
            if lastGraph != stats.revenueGraph {
                lastGraph = stats.revenueGraph
                chart = stats.revenueGraph.isEmpty ? .null : charts.record("revenue", stats.revenueGraph, kind: .currency, seriesCount: 1, currency: "XTR", rate: stats.usdRate, detail: { revenue.loadDetailedGraph($0, x: $1) })
            }
            var peers: [Peer] = [], webFiles: [String: TelegramMediaWebFile] = [:], stickers: [TelegramMediaFile] = []
            let pageStates = ["all": allState, "incoming": inState, "outgoing": outState]
            let result = pageStates.mapValues { page -> Value in
                let rows = page.transactions.map { native -> Value in
                    let (source, peer) = Self.monetizationSource(native.peer)
                    let rowId = "transaction.\(source).\(native.count.amount.value > 0 ? "+" : "-").\(native.id)"
                    store.entries[rowId] = .init(native: native, peer: peer, tonPeer: nil)
                    if let peer { peers.append(peer._asPeer()) }
                    if let gift = Self.monetizationGift(native) { stickers.append(gift) }
                    let webPhoto = native.media.isEmpty || native.paidMessageId == nil ? native.photo : nil
                    if let webPhoto { webFiles[rowId] = webPhoto }
                    let image = webPhoto != nil ? "media:" + rowId : (peer.map { "peer:\($0.id.toInt64())" } ?? "")
                    return Self.monetizationRow(id: rowId, native: native, source: source, peer: peer, image: image)
                }
                return ["rows": .list(rows), "canLoadMore": .bool(page.canLoadMore), "loading": .bool(page.isLoading)]
            }
            let available = stats.balances.availableBalance.amount, current = stats.balances.currentBalance.amount
            let value: Value = [
                "loaded": true, "available": .int(Int(available.value)), "availableNanos": .int(Int(available.nanos)),
                "current": .int(Int(current.value)), "currentNanos": .int(Int(current.nanos)), "usdRate": .double(stats.usdRate),
                "withdrawEnabled": .bool(stats.balances.withdrawEnabled),
                "withdrawalDeadline": stats.balances.nextWithdrawalTimestamp.map { .int(Int($0)) } ?? .null,
                "clockOffset": .double(clockOffset()), "showAds": .bool(showAds), "adsUrl": url.map(Value.string) ?? .null,
                "pages": .record(result), "chart": chart,
            ]
            return LoomAppDataUpdate(value, native: LoomAppDataNatives(items: [peers, LoomAppDataImages([:], webFiles: webFiles), stickers]))
        }
    }

    func monetizationRevenue(_ id: PeerId, onlyTon: Bool) -> AppDataSignal {
        let account = engine.account, engine = engine, charts = LoomAppDataChartStore(parse: hooks.chartData)
        chartStores.add(charts)
        let store = monetizationStore(for: id)
        let tonStats = StarsRevenueStatsContext(account: account, peerId: id, ton: true)
        let tonTx = engine.payments.peerStarsTransactionsContext(subject: .peer(peerId: id, ton: true), mode: .all)
        let starStats = onlyTon ? nil : StarsRevenueStatsContext(account: account, peerId: id, ton: false)
        let starTx = onlyTon ? nil : engine.payments.peerStarsTransactionsContext(subject: .peer(peerId: id, ton: false), mode: .all)
        store.pages["TON"] = tonTx; if let starTx { store.pages["XTR"] = starTx }
        starStats?.reload(); starTx?.loadMore(); tonTx.loadMore()
        let peerSignal = engine.data.get(EngineItem.Peer.Peer(id: id))
        let adsURL: Signal<String?, NoError> = starStats == nil ? .single(nil) : .single(nil) |> then(engine.peers.requestStarsRevenueAdsAccountlUrl(peerId: id))
        let starsSignal = starStats.map { $0.state |> map(Optional.init) } ?? .single(nil)
        let starHistorySignal = starTx.map { $0.state |> map(Optional.init) } ?? .single(nil)
        let configSignal = engine.data.subscribe(EngineItem.Configuration.App())
        let clockOffset = { [weak context = hooks.context] in context?.timeDifference ?? 0 }
        var skeletons: [String: Value] = [:]
        func skeleton(_ key: String, count: Int) -> Value {
            if let existing = skeletons[key] { return existing }
            let value = charts.skeleton(key, seriesCount: count)
            skeletons[key] = value
            return value
        }
        return combineLatest(tonStats.state, tonTx.state, peerSignal, starsSignal, starHistorySignal, adsURL, configSignal) |> deliverOnMainQueue |> map { (ton: StarsRevenueStatsContextState, tonHistory: StarsTransactionsContext.State, peer: EnginePeer?, stars: StarsRevenueStatsContextState?, starHistory: StarsTransactionsContext.State?, adsURL: String?, config: AppConfiguration) -> LoomAppDataUpdate in
            let tonData = ton.stats, starData = stars?.stats
            let tonAvailable = Self.monetizationBalance(tonData?.balances.availableBalance.amount ?? .zero, rate: tonData?.usdRate ?? 0)
            let tonTotal = Self.monetizationBalance(tonData?.balances.overallRevenue.amount ?? .zero, rate: tonData?.usdRate ?? 0)
            let starAvailable = starData.map { Self.monetizationBalance($0.balances.availableBalance.amount, rate: $0.usdRate) }
            let starTotal = starData.map { Self.monetizationBalance($0.balances.overallRevenue.amount, rate: $0.usdRate) }
            var peers: [Peer] = [], webFiles: [String: TelegramMediaWebFile] = [:], images: [String: ImageMediaReference] = [:], files: [String: FileMediaReference] = [:], stickers: [TelegramMediaFile] = []
            func makeRows(_ list: [StarsContext.State.Transaction]) -> [Value] {
                list.map { native in
                    let (source, txPeer) = Self.monetizationSource(native.peer)
                    let legacy = source == "apiLimitExtension" ? source : source.lowercased()
                    let identifier = "\(native.count.amount > .zero ? "incoming" : "outgoing")(StarsUI.Star_TransactionType.Source.\(legacy))"
                    let rowId = "transaction.\(native.count.currency == .ton ? "TON" : "XTR").\(native.id).\(identifier).\(native.flags.contains(.isRefund))"
                    store.entries[rowId] = .init(native: native, peer: txPeer, tonPeer: peer)
                    if let txPeer { peers.append(txPeer._asPeer()) }
                    if let gift = Self.monetizationGift(native) { stickers.append(gift) }
                    let paid = Self.bindPaidMedia(native, rowId, &images, &files)
                    if !paid && (native.media.isEmpty || native.paidMessageId == nil) { webFiles[rowId] = native.photo }
                    let hasThumb = paid || webFiles[rowId] != nil
                    let image = hasThumb ? "media:" + rowId : (txPeer.map { "peer:\($0.id.toInt64())" } ?? "")
                    return Self.monetizationRow(id: rowId, native: native, source: source, peer: txPeer, image: image, paidMedia: paid, includeAdsProceeds: true)
                }
            }
            let tonRows = makeRows(tonHistory.transactions), starRows = makeRows(starHistory?.transactions ?? [])
            if tonData != nil {
                for key in ["topHoursSkeleton", "adRevenueSkeleton"] where skeletons.removeValue(forKey: key) != nil { charts.clear(key) }
            }
            func graphRecord(_ key: String, _ graph: StatsGraph?, _ kind: LoomAppDataChartStore.Kind, _ currency: String = "", _ rate: Double = 1, _ load: @escaping LoomAppDataChartStore.Load) -> Value? {
                guard let graph, !graph.isEmpty else { charts.clear(key); return nil }
                return ["id": .string(key), "chart": charts.record(key, graph, kind: kind, seriesCount: 1, currency: currency, rate: rate, detail: load)]
            }
            let graphs = [
                graphRecord("topHours", tonData?.topHoursGraph, .hourlyStep, "", 1, { tonStats.loadDetailedGraph($0, x: $1) }),
                graphRecord("adRevenue", tonData?.revenueGraph, .currency, "TON", tonData?.usdRate ?? 0, { tonStats.loadDetailedGraph($0, x: $1) }),
                graphRecord("starsRevenue", starData?.revenueGraph, .currency, "XTR", starData?.usdRate ?? 0, { starStats?.loadDetailedGraph($0, x: $1) ?? .complete() }),
            ].compactMap { $0 }
            let withdrawMin = (config.data?["stars_revenue_withdrawal_min"] as? Double).map(Int.init) ?? 1000
            let value: Value = [
                "loaded": .bool(tonData != nil),
                "skeletonCharts": tonData == nil ? .list([skeleton("topHoursSkeleton", count: 2), skeleton("adRevenueSkeleton", count: 1)]) : .list([]),
                "hasStarsHistory": .bool(starTx != nil),
                "isBot": .bool({ if case let .user(u)? = peer { return u.botInfo != nil }; return false }()),
                "isChannel": .bool({ if case let .channel(c)? = peer, case .broadcast = c.info { return true }; return false }()),
                "isCreator": .bool({ if case let .channel(c)? = peer { return c.flags.contains(.isCreator) }; if case let .legacyGroup(g)? = peer, case .creator = g.role { return true }; return false }()),
                "graphs": .list(graphs), "ton": tonAvailable, "totalTon": tonTotal,
                "stars": starAvailable ?? .null, "totalStars": starTotal ?? .null,
                "tonWithdrawal": .bool(config.data?["channel_revenue_withdrawal_enabled"] as? Bool ?? false),
                "canWithdrawTon": .bool(tonData?.balances.withdrawEnabled == true),
                "canWithdrawStars": .bool(starData?.balances.withdrawEnabled == true),
                "unlockAt": .int(Int(starData?.balances.nextWithdrawalTimestamp ?? 0)),
                "clockOffset": .int(Int(clockOffset())),
                "adsURL": .string(adsURL ?? ""),
                "affiliate": .bool(config.data?["starref_connect_allowed"] as? Bool ?? false),
                "withdrawalMinimum": .int(withdrawMin),
                "withdrawalBalance": .string(starData?.balances.availableBalance.amount.stringValue ?? ""),
                "tonRows": .list(tonRows), "starRows": .list(starRows),
                "tonLoading": .bool(tonHistory.isLoading), "starsLoading": .bool(starHistory?.isLoading == true),
                "moreTon": .bool(tonHistory.canLoadMore), "moreStars": .bool(starHistory?.canLoadMore == true),
            ]
            return LoomAppDataUpdate(value, native: LoomAppDataNatives(items: [peers, LoomAppDataImages(images, webFiles: webFiles, files: files), stickers]))
        }
    }

    func monetizationAdControls(_ id: PeerId, active: Bool) -> AppDataSignal {
        guard active else { return .single(.emptyUpdate) }
        let store = monetizationStore(for: id)
        let status: Signal<(ChannelBoostStatus?, MyBoostStatus?), NoError> = .single((nil, nil))
            |> then(combineLatest(engine.peers.getChannelBoostStatus(peerId: id), engine.peers.getMyBoostStatus()))
        let restricted = engine.data.subscribe(EngineItem.Peer.AdsRestricted(id: id))
        let config = engine.data.subscribe(EngineItem.Configuration.App())
        return combineLatest(status, restricted, config) |> deliverOnMainQueue |> map { status, restricted, config in
            let level = Int32((config.data?["channel_restrict_sponsored_level_min"] as? Double) ?? 50)
            store.boostStatus = status.0; store.adsRestricted = restricted; store.adsLevel = level
            return LoomAppDataUpdate(["restricted": .bool(restricted), "level": .int(Int(level)),
                                      "boostLevel": status.0 != nil && status.1 != nil ? .int(status.0!.level) : .null])
        }
    }

    func monetizationAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        let key: String
        switch requestAction.fields {
        case .monetizationLoadMore(let peer, _), .monetizationOpenTransaction(let peer, _), .monetizationSetAdsRestricted(let peer, _), .monetizationAuthorizeWithdrawal(let peer, _, _, _, _, _, _, _): key = peer
        default: return
        }
        guard let id = Int64(key).map(PeerId.init) else { return }
        let store = monetizationStore(for: id)
        switch requestAction.fields {
        case .monetizationLoadMore(_, let inputScope): store.pages[inputScope]?.loadMore()
        case .monetizationOpenTransaction(_, let txId):
            guard let entry = store.entries[txId] else { return }
            let peer = entry.native.count.currency == .ton && entry.tonPeer != nil ? entry.tonPeer : entry.peer
            hooks.openStarTransaction(id, peer, entry.native, txId, entry.native.count.currency == .stars, call)
        case .monetizationSetAdsRestricted(_, let restricted):
            guard let boostStatus = store.boostStatus, boostStatus.level >= store.adsLevel, restricted != store.adsRestricted else { return }
            store.adsRequest.set(engine.peers.updateChannelRestrictAdMessages(peerId: id, restricted: restricted).start())
        case .monetizationAuthorizeWithdrawal(_, let inputEvent, let inputAmount, let inputTitle, let inputDescription, let inputFloodText, let inputFailedText, let inputMinError):
            let event = inputEvent, amount = inputAmount.map(Int64.init)
            let title = inputTitle, desc = inputDescription, flood = inputFloodText, failed = inputFailedText, minError = inputMinError
            let engine = engine
            hooks.requestPassword(title, desc, call) { password in
                engine.peers.requestStarsRevenueWithdrawalUrl(peerId: id, ton: amount == nil, amount: amount, password: password)
                |> deliverOnMainQueue
                |> afterNext { url in call.send(event, [.string(url)]) }
                |> ignoreValues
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
        default: break
        }
    }

    func checkStarsWithdrawal(_ call: LoomCall) {
        complete(call, engine.peers.checkStarsRevenueWithdrawalAvailability(), error: { error in
            switch error {
            case .authSessionTooFresh, .twoStepAuthTooFresh, .twoStepAuthMissing: "tooFresh"
            case .requestPassword: "password"
            default: "unknown"
            }
        })
    }

    private func monetizationStore(for id: PeerId) -> LoomMonetizationStore {
        if let existing = monetizationStores[id] { return existing }
        let store = LoomMonetizationStore()
        monetizationStores[id] = store
        return store
    }

    private static func monetizationBalance(_ amount: StarsAmount, rate: Double) -> Value {
        ["amount": .int(Int(amount.value)), "nanos": .int(Int(amount.nanos)), "rate": .double(rate)]
    }

    static func bindPaidMedia(_ tx: StarsContext.State.Transaction, _ id: String, _ images: inout [String: ImageMediaReference], _ files: inout [String: FileMediaReference]) -> Bool {
        guard let media = tx.media.first, let message = tx.paidMessageId else { return false }
        let ref = StarsTransactionReference(peerId: message.peerId, ton: tx.count.currency == .ton, id: tx.id, isRefund: tx.flags.contains(.isRefund))
        if let image = media as? TelegramMediaImage { images[id] = .starsTransaction(transaction: ref, media: image) }
        else if let file = media as? TelegramMediaFile { files[id] = .starsTransaction(transaction: ref, media: file) }
        else { return false }
        return true
    }

    static func monetizationSource(_ peer: StarsContext.State.Transaction.Peer) -> (String, EnginePeer?) {
        switch peer {
        case let .peer(value): ("peer", value) case .appStore: ("appStore", nil) case .fragment: ("fragment", nil)
        case .playMarket: ("playMarket", nil) case .premiumBot: ("premiumBot", nil) case .unsupported: ("unknown", nil)
        case .ads: ("ads", nil) case .apiLimitExtension: ("apiLimitExtension", nil)
        }
    }

    static func monetizationGift(_ native: StarsContext.State.Transaction) -> TelegramMediaFile? {
        guard !native.flags.contains(.isStarGiftAuctionBid), let gift = native.starGift else { return nil }
        switch gift {
        case let .generic(value): return value.file
        case let .unique(value): return value.attributes.compactMap { if case let .model(_, file, _, _) = $0 { return file }; return nil }.first
        }
    }

    private static func monetizationPeerTitle(_ peer: EnginePeer) -> String {
        switch peer {
        case let .user(user): return [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        case let .legacyGroup(group): return group.title
        case let .channel(channel): return channel.title
        case let .community(community): return community.title
        case .secretChat: return ""
        }
    }

    private static func monetizationRow(id: String, native: StarsContext.State.Transaction, source: String, peer: EnginePeer?, image: String, paidMedia: Bool = false, includeAdsProceeds: Bool = false) -> Value {
        let amount = native.count.amount, preview = monetizationGift(native)
        var fields: [String: Value] = [
            "id": .string(id), "source": .string(source), "title": .string(peer.map(monetizationPeerTitle) ?? ""),
            "date": .int(Int(native.date)), "description": native.description.map(Value.string) ?? .null,
            "amountValue": .int(Int(amount.value)), "amountNanos": .int(Int(amount.nanos)),
            "isTon": .bool(native.count.currency == .ton), "image": .string(image), "paidMedia": .bool(paidMedia),
            "mediaPurchase": .bool(!native.media.isEmpty), "gift": .bool(native.starGift != nil),
            "giftPreview": .bool(preview != nil), "preview": preview.map { .string(String($0.fileId.id)) } ?? .null,
            "giftResale": .bool(native.flags.contains(.isStarGiftResale)), "giftBid": .bool(native.flags.contains(.isStarGiftAuctionBid)),
            "refund": .bool(native.flags.contains(.isRefund)), "sentGift": .bool(native.flags.contains(.isGift)),
            "reaction": .bool(native.flags.contains(.isReaction)), "prize": .bool(native.giveawayMessageId != nil),
            "paidMessages": native.paidMessageCount.map { .int(Int($0)) } ?? .null,
            "premiumMonths": native.premiumGiftMonths.map { .int(Int($0)) } ?? .null,
            "commission": native.starrefCommissionPermille.map { .int(Int($0)) } ?? .null,
            "broadcast": native.floodskipNumber.map { .int(Int($0)) } ?? .null,
            "subscription": native.subscriptionPeriod.map { .int(Int($0)) } ?? .null,
            "tonTitle": .string(native.title ?? ""), "failed": .bool(native.flags.contains(.isFailed)),
            "pending": .bool(native.flags.contains(.isPending)),
        ]
        if includeAdsProceeds {
            fields["adsProceedsFromDate"] = native.adsProceedsFromDate.map { .int(Int($0)) } ?? .null
            fields["adsProceedsToDate"] = native.adsProceedsToDate.map { .int(Int($0)) } ?? .null
        }
        return .record(fields)
    }
}
