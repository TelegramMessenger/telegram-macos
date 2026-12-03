import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import GraphCore
import InputDataUI
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import AvatarUI
import ShortPeerRow
import MessageTextUtils
import AppAnalytics
import LoomCore
import LoomTelegram
import LoomUI

enum MessageStatsLoomLibrary {
    typealias Forward = StoryStatsPublicForwardsContext.State.Forward

    struct Screen {
        let title: String
        let state: [String: Value]
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let images: LoomPeerAvatars
        let meta: [String: Value]
    }

    struct Overview {
        let views: Int
        let privateShares: Int
    }

    struct Graph {
        let id: String
        let titleKey: String
        let graph: StatsGraph
        let type: ChartItemType
    }

    static let interactionsId = "interactions"
    static let reactionsId = "reactions"
    static let interactionsTitle = "Stats.MessageInteractionsTitle"
    static let reactionsTitle = "Stats.MessageReactionsTitle"

    static func interactionsType(delta: Int64) -> ChartItemType {
        switch delta {
        case 3600: return .twoAxisHourlyStep
        case 300: return .twoAxis5MinStep
        default: return .twoAxisStep
        }
    }

    static func make(context: any AccountContextProtocol, subject: MessageStatsSubject, analyticsContext: AnalyticsContext?) -> Screen {
        let peerId: PeerId
        let isStory: Bool
        let forwardsSubject: StoryStatsPublicForwardsContext.Subject
        let storyViews: EngineStoryItem.Views?
        switch subject {
        case let .messageId(id):
            peerId = id.peerId
            isStory = false
            forwardsSubject = .message(messageId: id)
            storyViews = nil
        case let .story(item, peer):
            peerId = peer.id
            isStory = true
            forwardsSubject = .story(peerId: peer.id, id: item.id)
            storyViews = item.views
        }

        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let images = makeAvatars(context: context)
        let libraries = LoomLibraries([LoomTelegramLibraries.messageStats])
        let statsCharts = StatisticsLoomCharts()
        var targets: [String: Forward] = [:]
        libraries.implementSource("messageStats.data") { _, call, update in
            if let view = call.origin as? NSView {
                LoomScreenController.owner(of: view)?.analyticsContext = origin
            }
            let lifetime = origin.beginPresentation()
            defer { lifetime.end() }
            update(loading(charts: statsCharts))

            let stats: Signal<(any PostStats)?, NoError>
            let load: (StatsGraph, Int64) -> Signal<StatsGraph?, NoError>
            switch subject {
            case let .messageId(id):
                let source = MessageStatsContext(account: context.account, messageId: id)
                stats = source.state |> map { $0.stats }
                load = { source.loadDetailedGraph($0, x: $1) }
            case let .story(item, peer):
                let source = StoryStatsContext(account: context.account, peerId: peer.id, storyId: item.id)
                stats = source.state |> map { $0.stats }
                load = { source.loadDetailedGraph($0, x: $1) }
            }
            let forwardsContext = StoryStatsPublicForwardsContext(account: context.account, subject: forwardsSubject)
            let forwards = Signal<StoryStatsPublicForwardsContext.State, NoError>.single(.Loading) |> then(forwardsContext.state) |> deliverOnMainQueue
            let canShowCharts = forwards |> map { $0.hasLoadedOnce } |> distinctUntilChanged
            let charts = combineLatest(stats, canShowCharts)
                |> mapToSignal { stats, ready -> Signal<(Overview, [Graph])?, NoError> in
                    guard let stats, ready else { return .single(nil) }
                    let message = stats as? MessageStats
                    let overview = Overview(views: message?.views ?? storyViews?.seenCount ?? 0, privateShares: message?.forwards ?? storyViews?.forwardCount ?? 0)
                    let delta = stats.interactionsGraphDelta
                    let interactions = graph(interactionsId, titleKey: interactionsTitle, graph: stats.interactionsGraph, type: interactionsType(delta: delta), x: delta * 1000, origin: origin, load: load)
                    let reactions = graph(reactionsId, titleKey: reactionsTitle, graph: stats.reactionsGraph, type: .bars, x: delta, origin: origin, load: load)
                    return combineLatest(interactions, reactions)
                        |> map { interactions, reactions in (overview, [interactions, reactions].compactMap { $0 }) }
                }
            let disposable = (combineLatest(charts, forwards) |> deliverOnMainQueue).start(next: { stats, forwards in
                guard let (overview, graphs) = stats else {
                    targets.removeAll()
                    update(loading(charts: statsCharts))
                    return
                }
                let entries = forwards.forwards
                targets = Dictionary(entries.map { (forwardId($0), $0) }, uniquingKeysWith: { first, _ in first })
                update(record(overview: overview, publicShares: Int(forwards.count), charts: chartRecords(graphs, charts: statsCharts), forwards: entries, images: images))
            })
            return {
                disposable.dispose()
                targets.removeAll()
                _ = forwardsContext
            }
        }
        libraries.implementAction("messageStats.openForward") { args, _ in
            guard let id = args.first?.asString, let target = targets[id] else { return }
            open(target, context: context, origin: origin)
        }

        return Screen(
            title: isStory ? L.stats.messageStatsStoryTitle : L.stats.messageTitle,
            state: ["isStory": .bool(isStory)],
            libraries: libraries,
            layers: storyRings,
            images: images,
            meta: ["analytics": .string((isStory ? AnalyticsScreen.storiesStats : .chatMessageStats).rawValue)]
        )
    }

    private static func graph(_ id: String, titleKey: String, graph: StatsGraph, type: ChartItemType, x: Int64, origin: AnalyticsContext, load: (StatsGraph, Int64) -> Signal<StatsGraph?, NoError>) -> Signal<Graph?, NoError> {
        if case .Empty = graph { return .single(nil) }
        let current = Graph(id: id, titleKey: titleKey, graph: graph, type: type)
        guard case .OnDemand = graph else { return .single(current) }
        let request = origin.preservingPresentation(load(graph, x))
            |> timeout(30.0, queue: .mainQueue(), alternate: .single(nil))
            |> map { result -> Graph? in
                switch result {
                case let .some(.Loaded(token, data)):
                    return Graph(id: id, titleKey: titleKey, graph: .Loaded(token: token, data: data), type: type)
                case let .some(.Failed(error)):
                    return Graph(id: id, titleKey: titleKey, graph: .Failed(error: error), type: type)
                default:
                    return Graph(id: id, titleKey: titleKey, graph: .Failed(error: L.unscoped.unknownError), type: type)
                }
            }
        return .single(current) |> then(request)
    }

    static func chartRecords(_ graphs: [Graph], charts: StatisticsLoomCharts) -> [Value] {
        graphs.compactMap { graph in
            let chart = charts.update(graph.id, graph: graph.graph, type: graph.type, seriesCount: 2)
            guard case let .record(r) = chart, r["state"] != .string("empty") else { return nil }
            return .record(["id": .string(graph.id), "titleKey": .string(graph.titleKey), "chart": chart])
        }
    }

    static func loading(charts: StatisticsLoomCharts) -> Value {
        .record([
            "ready": .bool(false),
            "forwards": .list([]),
            "charts": .list([(interactionsId, interactionsTitle), (reactionsId, reactionsTitle)].map { id, titleKey in
                .record(["id": .string(id), "titleKey": .string(titleKey), "chart": charts.set(id, .skeleton(seriesCount: 2))])
            }),
        ])
    }

    static func record(overview: Overview, publicShares: Int, charts: [Value], forwards: [Forward], images: LoomPeerAvatars) -> Value {
        var ids = Set<String>()
        var peers: [Peer] = []
        let rows = forwards.compactMap { forward -> Value? in
            let id = forwardId(forward)
            guard ids.insert(id).inserted else { return nil }

            let peer: Peer?
            let timestamp: Int32
            let views: Int
            let shares: Int
            let reactions: Int
            let kind: String
            let live: Bool
            switch forward {
            case let .message(message):
                let post = message._asMessage()
                peer = post.effectiveAuthor
                timestamp = message.timestamp
                views = Int(post.channelViewsCount ?? 0)
                shares = 0
                reactions = post.reactionsAttribute?.reactions.reduce(0) { $0 + Int($1.count) } ?? 0
                kind = "message"
                live = false
            case let .story(author, story):
                peer = author._asPeer()
                timestamp = story.timestamp
                views = story.views?.seenCount ?? 0
                shares = story.views?.forwardCount ?? 0
                reactions = story.views?.reactedCount ?? 0
                kind = "story"
                live = story.isLiveStream
            }
            if let peer { peers.append(peer) }
            return .record([
                "id": .string(id),
                "title": .string(peer?.displayTitle ?? ""),
                "date": .string(stringForFullDate(timestamp: timestamp)),
                "avatar": .string(peer.map { LoomPeerAvatars.name($0.id) } ?? ""),
                "kind": .string(kind),
                "live": .bool(live),
                "views": .string(L.channelStats.viewsCount(views).replacingOccurrences(of: String(views), with: views.formattedWithSeparator)),
                "shares": .int(shares),
                "reactions": .int(reactions),
            ])
        }
        images.update(peers)
        return .record([
            "ready": .bool(true),
            "views": .int(overview.views),
            "publicShares": .int(publicShares),
            "privateShares": .int(overview.privateShares),
            "charts": .list(charts),
            "forwards": .list(rows),
        ])
    }

    static func makeAvatars(context: any AccountContextProtocol) -> LoomPeerAvatars {
        LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(15) })
    }

    static let storyRings: LoomHostedLayerFactory = { element in
        switch element.style.image {
        case "statistics:story": return StoryRing(live: false)
        case "statistics:liveStory": return StoryRing(live: true)
        default: return nil
        }
    }

    private final class StoryRing: LoomHostedLayer {
        private let ring = AvatarStoryIndicatorComponent.IndicatorLayer()
        private let live: Bool

        init(live: Bool) {
            self.live = live
        }

        var layer: CALayer { ring }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
            let component = AvatarStoryIndicatorComponent(stats: .init(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: live), presentation: theme)
            ring.update(component: component, availableSize: size, transition: .immediate)
        }
    }

    private static func forwardId(_ forward: Forward) -> String {
        switch forward {
        case let .message(message):
            return "message:\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
        case let .story(peer, story):
            return "story:\(peer.id.toInt64()):\(story.id)"
        }
    }

    private static func open(_ target: Forward, context: any AccountContextProtocol, origin: AnalyticsContext) {
        let targetOrigin: AnalyticsContext
        let peers: [Peer]
        switch target {
        case let .message(message):
            targetOrigin = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : origin.restricting(peerId: message.id.peerId)
            peers = message.peers.map { $0.1 }
            StatisticsAppActions.openMessage(context, message, analyticsContext: targetOrigin)
        case let .story(peer, item):
            targetOrigin = origin.restricting(peerId: peer.id)
            peers = [peer._asPeer()]
            StatisticsAppActions.showStory(context, peer.id, item.id, analyticsContext: targetOrigin)
        }
        _ = targetOrigin.preservingPresentation(context.account.postbox.transaction { transaction -> Void in
            let lifetime = targetOrigin.beginPresentation()
            defer { lifetime.end() }
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        }).startStandalone()
    }
}
