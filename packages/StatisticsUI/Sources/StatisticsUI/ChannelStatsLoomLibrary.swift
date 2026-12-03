import AppAnalytics
import FoundationUtils
import Cocoa
import GraphCore
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

enum ChannelStatsLoomLibrary {
    struct Graph {
        let id: String
        let titleKey: String
        let type: ChartItemType
        let value: StatsGraph

        init(_ id: String, _ title: String, _ type: ChartItemType, _ value: StatsGraph) {
            self.id = id
            self.titleKey = "ChannelStats.Graph." + title
            self.type = type
            self.value = value
        }

        var seriesCount: Int { id == "growthGraph" ? 1 : 2 }
    }

    static let skeletonGraphs: [(id: String, titleKey: String, seriesCount: Int)] = [
        ("growthGraph", "ChannelStats.Graph.Growth", 1),
        ("followersGraph", "ChannelStats.Graph.Followers", 2),
        ("muteGraph", "ChannelStats.Graph.Notifications", 2),
    ]

    static func make(context: any AccountContextProtocol, peerId: PeerId, analyticsContext: AnalyticsContext?) -> (libraries: LoomLibraries, images: LoomMediaImages) {
        let libraries = LoomLibraries([LoomTelegramLibraries.channelStatistics])
        let images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let charts = StatisticsLoomCharts(window: { [weak context] in context?.window })
        charts.installDetailAction(in: libraries)
        var currentPosts: [String: StatsPostItem] = [:]
        var imageKeys = Set<String>()

        libraries.implementSource("channelStatistics.state") { _, _, update in
            let account = context.account
            let statsContext = ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: peerId)
            let storyList = PeerStoryListContext(account: account, peerId: peerId, isArchived: false, folderId: nil)
            storyList.loadMore()

            let messages = account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 100, fixedCombinedReadStates: nil)
            |> map { view, _, _ in view.entries.map(\.message) }
            let stories = storyList.state |> map { $0.items.map(\.storyItem) }

            var requested: [String: String] = [:]
            let statistics = statsContext.state
            |> deliverOnMainQueue
            |> map { state -> (ChannelStats?, [Graph]) in
                guard let stats = state.stats else {
                    requested.removeAll()
                    return (nil, [])
                }
                let graphs = self.graphs(stats, context: statsContext)
                for (graph, load) in graphs {
                    if case let .OnDemand(token) = graph.value {
                        if requested[graph.id] != token {
                            requested[graph.id] = token
                            load()
                        }
                    } else {
                        requested[graph.id] = nil
                    }
                }
                return (stats, graphs.map(\.0))
            }

            let posts = combineLatest(queue: prepareQueue,
                statsContext.state |> map { $0.stats },
                .single([]) |> then(messages),
                .single([]) |> then(stories),
                account.postbox.loadedPeerWithId(peerId)
            )
            |> map { stats, messages, stories, peer -> ([StatsPostItem], [Value], [String: LoomMediaImages.Item]) in
                let posts = stats.map { recentPosts($0, messages: messages, stories: stories, peer: peer) } ?? []
                let prepared = preparePosts(posts, account: account)
                return (posts, prepared.rows, prepared.images)
            }
            |> deliverOnMainQueue

            let loadDetails: (StatsGraph, Int64) -> Signal<StatsGraph?, NoError> = { [weak statsContext] graph, x in
                statsContext?.loadDetailedGraph(graph, x: x) ?? .complete()
            }
            let disposable = combineLatest(queue: .mainQueue(), statistics, posts).start(next: { statistics, posts in
                let (stats, graphs) = statistics
                let (items, rows, thumbnails) = posts
                currentPosts = Dictionary(items.map { (postId($0), $0) }, uniquingKeysWith: { first, _ in first })
                let nextKeys = Set(thumbnails.keys)
                images.remove(Array(imageKeys.subtracting(nextKeys)))
                images.update(thumbnails)
                imageKeys = nextKeys
                update(record(overview: stats.map(overview), graphs: graphs, posts: rows, charts: charts, loadDetails: loadDetails))
            })

            return {
                disposable.dispose()
                charts.cancelDetailRequests()
                withExtendedLifetime(storyList) {}
                withExtendedLifetime(statsContext) {}
                currentPosts.removeAll()
                images.remove(Array(imageKeys))
                imageKeys.removeAll()
            }
        }
        libraries.implementAction("channelStatistics.openPost") { args, _ in
            guard let id = args.first?.asString, let post = currentPosts[id] else { return }
            let subject: MessageStatsSubject
            let targetOrigin: AnalyticsContext
            switch post {
            case let .message(message, _):
                subject = .messageId(message.id)
                targetOrigin = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : origin.restricting(peerId: message.id.peerId)
            case let .story(story, peer, _):
                subject = .story(story, .init(peer.peer))
                targetOrigin = origin.restricting(peerId: peer.peer.id)
            }
            if let controller = MessageStatsController(context, subject: subject, analyticsContext: targetOrigin) {
                context.bindings.rootNavigation().push(controller)
            }
        }
        return (libraries, images)
    }

    static func record(overview items: [ChannelOverviewItem]?, graphs: [Graph], posts: [Value], charts: StatisticsLoomCharts, loadDetails: ((StatsGraph, Int64) -> Signal<StatsGraph?, NoError>)?) -> Value {
        let overview: Value
        let charted: [Value]
        if let items {
            overview = charts.overview("overview", items: items)
            charted = graphs.compactMap { graph in
                let chart = charts.update(graph.id, graph: graph.value, type: graph.type, seriesCount: graph.seriesCount, loadDetails: loadDetails)
                guard case let .record(r) = chart, r["state"] != .string("empty") else { return nil }
                return .record(["id": .string(graph.id), "titleKey": .string(graph.titleKey), "chart": chart])
            }
        } else {
            overview = charts.overviewSkeleton("overview", count: 4)
            charted = skeletonGraphs.map { graph in
                .record(["id": .string(graph.id), "titleKey": .string(graph.titleKey), "chart": charts.set(graph.id, .skeleton(seriesCount: graph.seriesCount))])
            }
        }
        return .record([
            "ready": .bool(true),
            "loading": .bool(items == nil),
            "overview": overview,
            "graphs": .list(charted),
            "posts": .list(items == nil ? [] : posts)
        ])
    }

    static func overview(_ stats: ChannelStats) -> [ChannelOverviewItem] {
        var items: [ChannelOverviewItem] = []
        func append(_ title: String, _ value: StatsValue) {
            guard value.current > 0 else { return }
            items.append(ChannelOverviewItem(title: title, value: value.attributedString))
        }
        append(L.channelStats.overviewFollowers, stats.followers)
        if stats.enabledNotifications.total != 0 {
            items.append(ChannelOverviewItem(title: L.channelStats.overviewEnabledNotifications, value: stats.enabledNotifications.attributedString))
        }
        append(L.channelStats.overviewViewsPerPost, stats.viewsPerPost)
        append(L.channelStats.overviewViewsPerStory, stats.viewsPerStory)
        append(L.channelStats.overviewSharesPerPost, stats.sharesPerPost)
        append(L.channelStats.overviewSharesPerStory, stats.sharesPerStory)
        append(L.channelStats.overviewReactionsPerPost, stats.reactionsPerPost)
        append(L.channelStats.overviewReactionsPerStory, stats.reactionsPerStory)
        return items
    }

    private static func graphs(_ stats: ChannelStats, context: ChannelStatsContext) -> [(Graph, () -> Void)] {
        let always: [(Graph, () -> Void)] = [
            (Graph("growthGraph", "Growth", .lines, stats.growthGraph), context.loadGrowthGraph),
            (Graph("followersGraph", "Followers", .lines, stats.followersGraph), context.loadFollowersGraph),
            (Graph("muteGraph", "Notifications", .lines, stats.muteGraph), context.loadMuteGraph),
            (Graph("topHoursGraph", "ViewsByHours", .hourlyStep, stats.topHoursGraph), context.loadTopHoursGraph)
        ]
        let optional: [(Graph, () -> Void)] = [
            (Graph("viewsBySourceGraph", "ViewsBySource", .bars, stats.viewsBySourceGraph), context.loadViewsBySourceGraph),
            (Graph("newFollowersBySourceGraph", "NewFollowersBySource", .bars, stats.newFollowersBySourceGraph), context.loadNewFollowersBySourceGraph),
            (Graph("languagesGraph", "Language", .pie, stats.languagesGraph), context.loadLanguagesGraph),
            (Graph("interactionsGraph", "Interactions", .twoAxisStep, stats.interactionsGraph), context.loadInteractionsGraph),
            (Graph("reactionsByEmotionGraph", "Reactions", .bars, stats.reactionsByEmotionGraph), context.loadReactionsByEmotionGraph),
            (Graph("storyInteractionsGraph", "Stories", .twoAxisStep, stats.storyInteractionsGraph), context.loadStoryInteractionsGraph),
            (Graph("storyReactionsByEmotionGraph", "StoriesReactions", .bars, stats.storyReactionsByEmotionGraph), context.loadStoryReactionsByEmotionGraph)
        ]
        return always + optional.filter { !$0.0.value.isEmpty }
    }

    private static func recentPosts(_ stats: ChannelStats, messages: [Message], stories: [EngineStoryItem], peer: Peer) -> [StatsPostItem] {
        let interactions = Dictionary(stats.postInteractions.map { ($0.postId, $0) }, uniquingKeysWith: { _, latest in latest })
        let messagePosts: [StatsPostItem] = messages.compactMap { message in
            interactions[.message(id: message.id)].map { .message(message, $0) }
        }
        let storyPosts: [StatsPostItem] = stories.compactMap { story in
            interactions[.story(peerId: peer.id, id: story.id)].map { .story(story, .init(peer), $0) }
        }
        return (messagePosts + storyPosts).sorted { $0.timestamp > $1.timestamp }
    }

    private static func postId(_ post: StatsPostItem) -> String {
        switch post {
        case let .message(message, _):
            return "message." + LoomMediaImages.key(message.id)
        case let .story(story, peer, _):
            return "story.\(peer.peer.id.toInt64()).\(story.id)"
        }
    }

    static func preparePosts(_ posts: [StatsPostItem], account: Account) -> (rows: [Value], images: [String: LoomMediaImages.Item]) {
        var images: [String: LoomMediaImages.Item] = [:]
        let rows = posts.map { post -> Value in
            let id = postId(post)
            var image = ""
            if let reference = post.imageReference {
                let original = reference.media
                let cacheMedia: TelegramMediaImage
                if original.imageId == MediaId(namespace: 0, id: 0), let resource = original.representations.first?.resource {
                    let cacheId = MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(bitPattern: resource.id.stringRepresentation.persistentHashValue))
                    cacheMedia = TelegramMediaImage(imageId: cacheId, representations: original.representations, immediateThumbnailData: original.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
                } else {
                    cacheMedia = original
                }
                images[id] = LoomMediaImages.Item(media: cacheMedia, dimensions: nil, signal: { scale in
                    chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: true)
                })
                image = LoomMediaImages.name(id)
            }
            let views = post.views
            return .record([
                "id": .string(id),
                "title": .string(post.title),
                "date": .string(stringForFullDate(timestamp: post.timestamp)),
                "views": .string(L.channelStats.viewsCount(views).replacingOccurrences(of: "\(views)", with: views.formattedWithSeparator)),
                "shares": .string(post.shares > 0 ? post.shares.formattedWithSeparator : ""),
                "likes": .string(post.likes > 0 ? post.likes.formattedWithSeparator : ""),
                "image": .string(image),
                "story": .bool(post.isStory),
                "live": .bool(post.isLiveStream)
            ])
        }
        return (rows, images)
    }

}
