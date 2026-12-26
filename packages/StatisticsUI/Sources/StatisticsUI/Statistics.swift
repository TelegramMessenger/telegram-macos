import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

private extension LoomAppDataChartStore {
    func placeholders(_ ids: [String]) -> Value {
        resetRequests()
        return .record(Dictionary(uniqueKeysWithValues: ids.map { ($0, skeleton($0, seriesCount: $0 == "growthGraph" ? 1 : 2)) }))
    }
}

public final class StatisticsPage: LoomBoundLibrary, LoomPageBackend {
    private let engine: TelegramEngine
    private let peer: String, post: String
    private weak var boosters: ChannelBoostersContext?
    private weak var forwards: StoryStatsPublicForwardsContext?
    private weak var charts: LoomAppDataChartStore?
    private let subscriptions = DisposableSet()
    private var money: Monetization?

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        engine = context.engine
        peer = (arguments.state["revenuePeerId"] ?? arguments.state["peerId"])?.text ?? ""
        post = arguments.state["postId"]?.text ?? ""
    }

    deinit { subscriptions.dispose() }

    public func close() {
        subscriptions.dispose()
        money = nil
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard engine.account === backend.engine.account else { return nil }
        func visible(_ key: String, _ source: (PeerId) -> AppDataSignal) -> AppDataSignal? {
            guard key == peer, let id = backend.peerId(key) else { return nil }
            return backend.visible(id, source(id))
        }
        func revenue(_ key: String, _ source: (Monetization) -> AppDataSignal) -> AppDataSignal? {
            visible(key) { id in
                let store = money ?? Monetization(engine, id)
                money = store
                return source(store)
            }
        }
        let source: AppDataSignal?
        switch read.fields {
        case let .groupStats(key): source = visible(key, groupStats)
        case let .channelBoosts(key): source = visible(key) { channelBoosts($0, backend) }
        case let .channelStats(key): source = visible(key) { channelStats($0, backend.hooks.messageText) }
        case let .postStats(id): source = id == post ? postStats(id) : nil
        case let .starMonetization(key): source = revenue(key) { $0.stars(backend.hooks) }
        case let .monetizationRevenue(key, ton): source = revenue(key) { $0.revenue(backend.hooks, onlyTon: ton ?? false) }
        case let .monetizationAdControls(key, active): source = revenue(key) { $0.adControls(active ?? false) }
        case let .starsRevenue(key): source = visible(key.text, starsRevenue)
        default: return nil
        }
        guard let source else { emit(.emptyUpdate); return {} }
        let work = (source |> deliverOnMainQueue).start(next: emit)
        subscriptions.add(work)
        return { [subscriptions] in work.dispose(); subscriptions.remove(work) }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard engine.account === backend.engine.account else { return false }
        switch action.fields {
        case let .loadPostForwards(id) where id == post: forwards?.loadMore()
        case let .moreBoosters(key) where key == peer:
            if let id = backend.peerId(key) { backend.whenVisible(id) { [weak boosters] in boosters?.loadMore() } }
        default: return money?.perform(action, call, backend.hooks) ?? false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard engine.account === backend.engine.account else { return false }
        switch write.fields {
        case let .chartDetail(source, x):
            guard let milliseconds = Int64(exactly: (x * 1_000).rounded()), let detail = charts?.detail(source: source, x: milliseconds) else { call.fail("unavailable"); return true }
            call.waiveTimeout()
            call.onCancel((backend.hooks.pending(detail |> deliverOnMainQueue, call) |> take(1)).start(next: { value in if let value { call.reply(value) } else { call.fail("failed") } }).dispose)
        case .checkStarsWithdrawal:
            backend.complete(call, engine.peers.checkStarsRevenueWithdrawalAvailability(), error: { error in
                switch error {
                case .authSessionTooFresh, .twoStepAuthTooFresh, .twoStepAuthMissing: "tooFresh"
                case .requestPassword: "password"
                default: "unknown"
                }
            })
        default: return false
        }
        return true
    }
}

extension StatisticsPage {
    static func statsValue(_ value: StatsValue) -> Value { .record(["current": .double(value.current), "previous": .double(value.previous)]) }
    func starsRevenue(_ id: PeerId) -> AppDataSignal {
        let revenue = engine.payments.peerStarsRevenueContext(peerId: id, ton: false)
        return revenue.state |> map { state in
            withExtendedLifetime(revenue) {}
            guard let balances = state.stats?.balances else { return .emptyUpdate }
            return LoomAppDataUpdate(.record(["available": .integer(balances.availableBalance.amount.value),
                "current": .integer(balances.currentBalance.amount.value), "overall": .integer(balances.overallRevenue.amount.value),
                "withdrawEnabled": .bool(balances.withdrawEnabled), "nextWithdrawalAt": .optionalInt(balances.nextWithdrawalTimestamp)]))
        } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
    }
    func groupStats(_ id: PeerId) -> AppDataSignal {
        deferred { [engine] in
            let context = engine.loomReadGroupStatsContext(id)
            let charts = LoomAppDataChartStore()
            let sources: [(id: String, graph: KeyPath<GroupStats, StatsGraph>, kind: LoomAppDataChartStore.Kind, load: () -> Void)] = [
                ("growthGraph", \.growthGraph, .lines, context.loadGrowthGraph), ("membersGraph", \.membersGraph, .lines, context.loadMembersGraph),
                ("newMembersBySourceGraph", \.newMembersBySourceGraph, .bars, context.loadNewMembersBySourceGraph),
                ("languagesGraph", \.languagesGraph, .pie, context.loadLanguagesGraph), ("messagesGraph", \.messagesGraph, .bars, context.loadMessagesGraph),
                ("actionsGraph", \.actionsGraph, .lines, context.loadActionsGraph), ("topHoursGraph", \.topHoursGraph, .hourlyStep, context.loadTopHoursGraph),
                ("topWeekdaysGraph", \.topWeekdaysGraph, .area, context.loadTopWeekdaysGraph)]
            return context.state |> deliverOnMainQueue |> mapToSignal { state -> AppDataSignal in
                guard let stats = state.stats else {
                    return .single(LoomAppDataUpdate(["dates": .null, "overview": .record([:]), "posters": .list([]), "admins": .list([]), "inviters": .list([]),
                                                      "charts": charts.placeholders(["growthGraph", "membersGraph"])]))
                }
                var records: [String: Value] = [:]
                for source in sources { records[source.id] = charts.loadGraph(source.id, stats[keyPath: source.graph], source.kind, source.load) }
                let ids = Set(stats.topPosters.map(\.peerId) + stats.topAdmins.map(\.peerId) + stats.topInviters.map(\.peerId))
                return engine.data.get(EngineDataMap(ids.map { EngineItem.Peer.Peer(id: $0) })) |> map { peers in
                    func row(_ peerId: PeerId, _ counts: [String: Int32]) -> Value {
                        var fields = counts.mapValues(Value.integer)
                        fields["id"] = .peerKey(peerId)
                        fields["hasTitle"] = .bool(peers[peerId].flatMap { $0 }?.debugDisplayTitle.isEmpty == false)
                        return .record(LoomRecord(fields))
                    }
                    return LoomAppDataUpdate(.record(["dates": .record(["minDate": .integer(stats.period.minDate), "maxDate": .integer(stats.period.maxDate)]),
                                                      "overview": .record(["members": Self.statsValue(stats.members), "messages": Self.statsValue(stats.messages),
                                                      "viewers": Self.statsValue(stats.viewers), "posters": Self.statsValue(stats.posters)]),
                                                      "charts": .record(LoomRecord(records)),
                                                      "posters": .list(stats.topPosters.map { row($0.peerId, ["messageCount": $0.messageCount, "averageChars": $0.averageChars]) }),
                                                      "admins": .list(stats.topAdmins.map { row($0.peerId, ["deletedCount": $0.deletedCount, "kickedCount": $0.kickedCount, "bannedCount": $0.bannedCount]) }),
                                                      "inviters": .list(stats.topInviters.map { row($0.peerId, ["inviteCount": $0.inviteCount]) })]))
                }
            } |> afterDisposed { withExtendedLifetime(context) {} }
        }
    }
    func channelBoosts(_ id: PeerId, _ backend: LoomAppDataAccountBackend) -> AppDataSignal {
        let account = engine.account, engine = engine, prefix = { [weak context = backend.hooks.context] in context?.meUrlPrefix ?? "https://t.me/" }
        return deferred { [weak self] in
            let boosters = ChannelBoostersContext(account: account, peerId: id, gift: false)
            self?.boosters = boosters
            let peer = engine.data.subscribe(EngineItem.Peer.Peer(id: id))
            return combineLatest(peer, engine.peers.getChannelBoostStatus(peerId: id), boosters.state) |> deliverOnMainQueue |> map { peer, status, state -> LoomAppDataUpdate in
                let address = peer.flatMap { $0.addressName } ?? "c/\(id.id._internalGetInt64Value())"
                return LoomAppDataUpdate(.record(["status": status.map(Self.boostStatusRecord) ?? .null,
                    "prepaid": .list((status?.prepaidGiveaways ?? []).map(Self.prepaidGiveawayRecord)),
                    "boosters": .list(state.boosts.map { Self.boosterRecord($0, backend) }), "boosterCount": .integer(state.count),
                    "loadingMore": .bool(state.isLoadingMore), "canLoadMore": .bool(state.canLoadMore), "link": .string(peer == nil ? "" : prefix() + address + "?boost"),
                ]), native: state.boosts.compactMap { $0.peer?._asPeer() })
            } |> afterDisposed { withExtendedLifetime(boosters) {} }
        }
    }
    static func boostStatusRecord(_ status: ChannelBoostStatus) -> Value {
        ["level": .int(status.level), "boosts": .int(status.boosts), "current": .int(status.currentLevelBoosts),
         "next": status.nextLevelBoosts.map(Value.int) ?? .null, "premiumValue": .double(status.premiumAudience?.value ?? 0),
         "premiumTotal": .double(status.premiumAudience?.total ?? 0)]
    }
    static func prepaidGiveawayRecord(_ prepaid: PrepaidGiveaway) -> Value {
        let id = Value.string(String(prepaid.id)), quantity = Value.integer(prepaid.quantity)
        switch prepaid.prize {
        case let .premium(months): return ["id": id, "quantity": quantity, "months": .integer(months)]
        case let .stars(stars, boosts): return ["id": id, "quantity": quantity, "stars": .integer(stars), "boosts": .integer(boosts)]
        }
    }
    static func boosterRecord(_ booster: ChannelBoostersContext.State.Boost, _ backend: LoomAppDataAccountBackend) -> Value {
        var fields: [String: Value] = ["id": .string(booster.id), "slug": .optionalString(booster.slug), "expires": .integer(booster.expires),
                                       "multiplier": .integer(booster.multiplier), "giveaway": .bool(booster.flags.contains(.isGiveaway)),
                                       "gift": .bool(booster.flags.contains(.isGift))]
        if let peer = booster.peer { fields["peer"] = backend.peerRecord(peer) } else if let stars = booster.stars { fields["stars"] = .int(Int(stars)) } else {
            fields["date"] = .integer(booster.date)
            fields["expiresAt"] = .integer(booster.expires)
            fields["unclaimed"] = .bool(booster.flags.contains(.isUnclaimed))
        }
        return .record(LoomRecord(fields))
    }
    func channelStats(_ id: PeerId, _ text: @escaping (Message) -> String) -> AppDataSignal {
        let account = engine.account, engine = engine
        return deferred { [weak self] in
            let context = engine.loomReadChannelStatsContext(id), charts = LoomAppDataChartStore()
            self?.charts = charts
            let storyList = PeerStoryListContext(account: account, peerId: id, isArchived: false, folderId: nil)
            storyList.loadMore()
            let messages = account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: id, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 100, fixedCombinedReadStates: nil)
                |> map { view, _, _ in view.entries.map(\.message) }
            let stories = storyList.state |> map { $0.items.map(\.storyItem) }
            let peer = engine.data.get(EngineItem.Peer.Peer(id: id))
            return combineLatest(queue: .mainQueue(), context.state, .single([]) |> then(messages), .single([]) |> then(stories), peer)
            |> map { state, messages, stories, peer -> LoomAppDataUpdate in
                guard let stats = state.stats else {
                    return LoomAppDataUpdate(["ready": true, "loading": true, "overview": [:], "posts": [],
                        "charts": charts.placeholders(["growthGraph", "followersGraph", "muteGraph"])], native: LoomAppDataImages([:]))
                }
                var records: LoomRecord = [:]
                func graph(_ key: String, _ value: StatsGraph, _ kind: LoomAppDataChartStore.Kind, _ load: () -> Void, required: Bool = false) {
                    if required || !value.isEmpty { records[key] = charts.loadGraph(key, value, kind, load, detail: context.loadDetailedGraph) }
                }
                graph("growthGraph", stats.growthGraph, .lines, context.loadGrowthGraph, required: true)
                graph("followersGraph", stats.followersGraph, .lines, context.loadFollowersGraph, required: true)
                graph("muteGraph", stats.muteGraph, .lines, context.loadMuteGraph, required: true)
                graph("topHoursGraph", stats.topHoursGraph, .hourlyStep, context.loadTopHoursGraph, required: true)
                graph("viewsBySourceGraph", stats.viewsBySourceGraph, .bars, context.loadViewsBySourceGraph)
                graph("newFollowersBySourceGraph", stats.newFollowersBySourceGraph, .bars, context.loadNewFollowersBySourceGraph)
                graph("languagesGraph", stats.languagesGraph, .pie, context.loadLanguagesGraph)
                graph("interactionsGraph", stats.interactionsGraph, .twoAxisStep, context.loadInteractionsGraph)
                graph("reactionsByEmotionGraph", stats.reactionsByEmotionGraph, .bars, context.loadReactionsByEmotionGraph)
                graph("storyInteractionsGraph", stats.storyInteractionsGraph, .twoAxisStep, context.loadStoryInteractionsGraph)
                graph("storyReactionsByEmotionGraph", stats.storyReactionsByEmotionGraph, .bars, context.loadStoryReactionsByEmotionGraph)
                let overview: Value = ["followers": Self.statsValue(stats.followers),
                    "enabledNotifications": ["value": .double(stats.enabledNotifications.value), "total": .double(stats.enabledNotifications.total)],
                    "viewsPerPost": Self.statsValue(stats.viewsPerPost), "viewsPerStory": Self.statsValue(stats.viewsPerStory),
                    "sharesPerPost": Self.statsValue(stats.sharesPerPost), "sharesPerStory": Self.statsValue(stats.sharesPerStory),
                    "reactionsPerPost": Self.statsValue(stats.reactionsPerPost), "reactionsPerStory": Self.statsValue(stats.reactionsPerStory)]
                let interactions = Dictionary(stats.postInteractions.map { ($0.postId, $0) }, uniquingKeysWith: { _, latest in latest })
                var images: [String: ImageMediaReference] = [:], rows: [Value] = []
                func append(_ key: String, _ counts: ChannelStatsPostInteractions, _ date: Int32, _ views: Int, _ title: Value, _ image: ImageMediaReference?, live: Bool = false) {
                    images[key] = image
                    rows.append(["id": .string(key), "title": title, "date": .integer(date), "views": .int(max(views, Int(counts.views))),
                        "shares": .integer(counts.forwards), "likes": .integer(counts.reactions), "image": .string(image == nil ? "" : "media:" + key),
                        "story": .bool(title == .null), "live": .bool(live)])
                }
                for message in messages {
                    guard let counts = interactions[.message(id: message.id)] else { continue }
                    let views = message.attributes.lazy.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first ?? 0
                    append("message:\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)", counts, message.timestamp, views, .string(text(message)), Self.thumbnail(message))
                }
                if let peer {
                    for story in stories {
                        guard let counts = interactions[.story(peerId: peer.id, id: story.id)] else { continue }
                        let image = Self.preview(story.media._asMedia()).flatMap { image in PeerReference(peer._asPeer()).map { ImageMediaReference.story(peer: $0, id: story.id, media: image) } }
                        append("story:\(peer.id.toInt64()):\(story.id)", counts, story.timestamp, story.views?.seenCount ?? 0, .null, image, live: Self.live(story))
                    }
                }
                return LoomAppDataUpdate(["ready": true, "loading": false, "overview": overview, "charts": .record(records), "posts": .list(rows)], native: LoomAppDataImages(images))
            } |> afterDisposed { withExtendedLifetime(storyList) {} }
        }
    }
    private static func live(_ story: EngineStoryItem) -> Bool {
        if case .liveStream = story.media { true } else { false }
    }
    private static func preview(_ media: Media) -> TelegramMediaImage? {
        if let image = media as? TelegramMediaImage { return image }
        guard let file = media as? TelegramMediaFile, file.isVideo, !file.isInstantVideo, let representation = file.previewRepresentations.first else { return nil }
        return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }
    private static func thumbnail(_ message: Message) -> ImageMediaReference? {
        for media in message.media {
            var image = preview(media)
            if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
                image = content.image ?? content.file.flatMap(preview)
            }
            if let image { return .message(message: MessageReference(message), media: image) }
        }
        return nil
    }
    func postStats(_ id: String) -> AppDataSignal? {
        let parts = id.split(separator: ":").map(String.init)
        guard parts.count >= 3, let peer = Int64(parts[1]).map(PeerId.init) else { return nil }
        let account = engine.account
        typealias Data = (interactions: StatsGraph, reactions: StatsGraph, delta: Int64, views: Int, shares: Int)
        let stats: Signal<Data?, NoError>, load: LoomAppDataChartStore.Load
        let subject: StoryStatsPublicForwardsContext.Subject
        if parts[0] == "message", parts.count == 4, let namespace = Int32(parts[2]), let message = Int32(parts[3]) {
            let messageId = MessageId(peerId: peer, namespace: namespace, id: message), context = MessageStatsContext(account: account, messageId: messageId)
            stats = context.state |> map { $0.stats.map { ($0.interactionsGraph, $0.reactionsGraph, $0.interactionsGraphDelta, $0.views, $0.forwards) } }
            load = context.loadDetailedGraph
            subject = .message(messageId: messageId)
        } else if parts[0] == "story", parts.count == 3, let story = Int32(parts[2]) {
            let context = StoryStatsContext(account: account, peerId: peer, storyId: story)
            stats = combineLatest(context.state, engine.messages.getStory(peerId: peer, id: story) |> take(1)) |> map { state, item in
                state.stats.map { ($0.interactionsGraph, $0.reactionsGraph, $0.interactionsGraphDelta, item?.views?.seenCount ?? 0, item?.views?.forwardCount ?? 0) }
            }
            load = context.loadDetailedGraph
            subject = .story(peerId: peer, id: story)
        } else { return nil }
        let forwardsContext = StoryStatsPublicForwardsContext(account: account, subject: subject)
        self.forwards = forwardsContext
        let charts = LoomAppDataChartStore()
        let forwards = Signal<StoryStatsPublicForwardsContext.State, NoError>.single(.Loading) |> then(forwardsContext.state) |> deliverOnMainQueue
        let ready = forwards |> map { $0.hasLoadedOnce } |> distinctUntilChanged
        let loading: Value = .record(["ready": false, "forwards": .list([]), "charts": .list(["interactions", "reactions"].map { id in
            .record(["id": .string(id), "chart": charts.skeleton(id, seriesCount: 2)])
        })])
        func graph(_ id: String, _ value: StatsGraph, _ x: Int64, delta: Int64? = nil) -> Signal<Value?, NoError> {
            if case .Empty = value { return .single(nil) }
            var values = Signal<StatsGraph?, NoError>.single(value)
            if case .OnDemand = value {
                values = values |> then(load(value, x) |> timeout(30, queue: .mainQueue(), alternate: .single(nil)) |> map {
                    switch $0 { case .Loaded?, .Failed?: $0; default: nil }
                })
            }
            return values |> deliverOnMainQueue |> map { graph in
                var row: LoomRecord = ["id": .string(id), "chart": graph.map { charts.record(id, $0, kind: delta == nil ? .bars : .twoAxisStep, seriesCount: 2) } ?? charts.unavailable(id)]
                if let delta { row["delta"] = .integer(delta) }
                return .record(row)
            }
        }
        let content = combineLatest(stats, ready) |> mapToSignal { stats, ready -> Signal<(Value, Int, [Value])?, NoError> in
            guard let data = stats, ready else { return .single(nil) }
            return combineLatest(graph("interactions", data.interactions, data.delta * 1000, delta: data.delta), graph("reactions", data.reactions, data.delta))
            |> map { (.int(data.views), data.shares, [$0, $1].compactMap { $0 }) }
        }
        var stored = Set<PeerId>()
        let signal = combineLatest(queue: .mainQueue(), content, forwards) |> map { [engine] content, forwards -> LoomAppDataUpdate in
            guard let (views, totalShares, chartRows) = content else { return LoomAppDataUpdate(loading) }
            var ids = Set<String>()
            let records = forwards.forwards.map(Self.forwardRecord)
            let rows = records.filter { ids.insert($0.id).inserted }
            engine.storeForwardPeers(records.flatMap(\.participants).filter { stored.insert($0.id).inserted })
            return LoomAppDataUpdate(.record(["ready": true, "views": views, "publicShares": .integer(forwards.count), "privateShares": .int(Self.privateShares(total: totalShares, publicShares: Int(forwards.count))),
                "loadingMore": .bool(forwards.isLoadingMore), "canLoadMore": .bool(forwards.canLoadMore),
                "charts": .list(chartRows), "forwards": .list(rows.map(\.value)),
            ]), native: rows.compactMap(\.peer))
        }
        return signal |> afterDisposed { withExtendedLifetime((load, forwardsContext)) {} }
    }
    static func privateShares(total: Int, publicShares: Int) -> Int { max(0, total - publicShares) }

    static func forwardRecord(_ forward: StoryStatsPublicForwardsContext.State.Forward) -> (id: String, peer: Peer?, participants: [Peer], value: Value) {
        let id: String, peer: Peer?, participants: [Peer], timestamp: Int32, views, shares: Int, reactions: Int, kind: String
        var live = false
        switch forward {
        case let .message(message):
            let post = message._asMessage()
            (id, peer) = ("message:\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)", post.effectiveAuthor)
            (timestamp, views, shares) = (message.timestamp, post.attributes.lazy.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first ?? 0, post.attributes.lazy.compactMap { ($0 as? ForwardCountMessageAttribute)?.count }.first ?? 0)
            reactions = post.attributes.lazy.compactMap { $0 as? ReactionsMessageAttribute }.first?.reactions.reduce(0) { $0 + Int($1.count) } ?? 0
            participants = message.peers.map { $0.1 }
            kind = "message"
        case let .story(author, story):
            (id, peer, timestamp, views) = ("story:\(author.id.toInt64()):\(story.id)", author._asPeer(), story.timestamp, story.views?.seenCount ?? 0)
            (shares, reactions, kind) = (story.views?.forwardCount ?? 0, story.views?.reactedCount ?? 0, "story")
            participants = [author._asPeer()]
            live = Self.live(story)
        }
        return (id, peer, participants, .record(["id": .string(id), "peer": .string(peer.map { String($0.id.toInt64()) } ?? ""),
                                   "title": .string(peer.map { PeerDisplayRule.named($0) } ?? ""), "date": .int(Int(timestamp)),
                                   "avatar": .string(peer?.id.avatarName ?? ""), "kind": .string(kind), "live": .bool(live),
                                   "views": .int(views), "shares": .int(shares), "reactions": .int(reactions)]))
    }
}
