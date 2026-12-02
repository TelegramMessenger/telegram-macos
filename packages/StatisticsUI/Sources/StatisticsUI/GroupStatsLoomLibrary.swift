import AppAnalytics
import Cocoa
import GraphCore
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum GroupStatsLoomLibrary {
    struct Graph {
        let id: String
        let titleKey: String
        let value: StatsGraph
        let type: ChartItemType

        var seriesCount: Int { id == "growthGraph" ? 1 : 2 }

        static func collection(_ json: String) throws -> ChartsCollection {
            guard let data = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
                throw CocoaError(.propertyListReadCorrupt)
            }
            return try ChartsCollection(from: data)
        }
    }

    struct Member {
        let id: PeerId
        let metrics: [(key: String, count: Int32)]

        var record: Value {
            .record([
                "id": .string(String(id.toInt64())),
                "metrics": .list(metrics.filter { $0.count > 0 }.map { .record(["key": .string($0.key), "count": .int(Int($0.count))]) }),
            ])
        }
    }

    struct Snapshot {
        var dates: String?
        var overview: [ChannelOverviewItem] = []
        var graphs: [Graph] = []
        var posters: [Member] = []
        var admins: [Member] = []
        var inviters: [Member] = []

        func record(charts: StatisticsLoomCharts, loadDetails: @escaping (StatsGraph, Int64) -> Signal<StatsGraph?, NoError>) -> Value {
            let ids = Set((posters + admins + inviters).map(\.id))
            let loading = dates == nil
            let overview: Value
            let charted: [Value]
            if loading {
                overview = charts.overviewSkeleton("overview", count: 4)
                charted = [("growthGraph", "Stats.GroupGrowthTitle", 1), ("membersGraph", "Stats.GroupMembersTitle", 2)].map { id, titleKey, series in
                    .record(["id": .string(id), "titleKey": .string(titleKey), "chart": charts.set(id, .skeleton(seriesCount: series))])
                }
            } else {
                overview = charts.overview("overview", items: self.overview)
                charted = graphs.compactMap { graph in
                    let chart = charts.update(graph.id, graph: graph.value, type: graph.type, seriesCount: graph.seriesCount, loadDetails: loadDetails)
                    guard case let .record(r) = chart, r["state"] != .string("empty") else { return nil }
                    return .record(["id": .string(graph.id), "titleKey": .string(graph.titleKey), "chart": chart])
                }
            }
            return .record([
                "ready": .bool(true),
                "loading": .bool(loading),
                "dates": .string(dates ?? ""),
                "overview": overview,
                "graphs": .list(charted),
                "posters": .list(posters.map(\.record)),
                "admins": .list(admins.map(\.record)),
                "inviters": .list(inviters.map(\.record)),
                "peerIds": .list(ids.map { $0.toInt64() }.sorted().map { .string(String($0)) }),
            ])
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, analyticsContext: AnalyticsContext?) -> (libraries: LoomLibraries, images: LoomPeerAvatars, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let account = context.account
        let images = LoomPeerAvatars(account: account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let libraries = LoomLibraries([LoomTelegramLibraries.groupsStats])
        let charts = StatisticsLoomCharts(window: { [weak context] in context?.window })
        libraries.implementSource("groupsStats.state") { _, _, update in
            let statsContext = GroupStatsContext(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peerId)
            let graphSources: [(id: String, titleKey: String, value: KeyPath<GroupStats, StatsGraph>, type: ChartItemType, load: () -> Void)] = [
                ("growthGraph", "Stats.GroupGrowthTitle", \.growthGraph, .lines, statsContext.loadGrowthGraph),
                ("membersGraph", "Stats.GroupMembersTitle", \.membersGraph, .lines, statsContext.loadMembersGraph),
                ("newMembersBySourceGraph", "Stats.GroupNewMembersBySourceTitle", \.newMembersBySourceGraph, .bars, statsContext.loadNewMembersBySourceGraph),
                ("languagesGraph", "Stats.GroupLanguagesTitle", \.languagesGraph, .pie, statsContext.loadLanguagesGraph),
                ("messagesGraph", "Stats.GroupMessagesTitle", \.messagesGraph, .bars, statsContext.loadMessagesGraph),
                ("actionsGraph", "Stats.GroupActionsTitle", \.actionsGraph, .lines, statsContext.loadActionsGraph),
                ("topHoursGraph", "Stats.GroupTopHoursTitle", \.topHoursGraph, .hourlyStep, statsContext.loadTopHoursGraph),
                ("topWeekdaysGraph", "Stats.GroupTopWeekdaysTitle", \.topWeekdaysGraph, .area, statsContext.loadTopWeekdaysGraph),
            ]
            var requested: [String: String] = [:]
            let signal = statsContext.state |> deliverOnMainQueue |> mapToSignal { state -> Signal<Snapshot, NoError> in
                guard let stats = state.stats else {
                    requested.removeAll()
                    return .single(Snapshot())
                }
                let graphs = graphSources.map { source in
                    let graph = stats[keyPath: source.value]
                    if case let .OnDemand(token) = graph {
                        if requested[source.id] != token {
                            requested[source.id] = token
                            source.load()
                        }
                    } else {
                        requested[source.id] = nil
                    }
                    return Graph(id: source.id, titleKey: source.titleKey, value: graph, type: source.type)
                }
                return snapshot(stats, graphs: graphs, postbox: account.postbox)
            }
            let loadDetails: (StatsGraph, Int64) -> Signal<StatsGraph?, NoError> = { [weak statsContext] graph, x in
                statsContext?.loadDetailedGraph(graph, x: x) ?? .complete()
            }
            let disposable = (signal |> deliverOnMainQueue).start(next: { snapshot in
                update(snapshot.record(charts: charts, loadDetails: loadDetails))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("groupsStats.openProfile") { args, _ in
            guard let value = args.first?.asString, let id = Int64(value) else { return }
            StatisticsAppActions.openPeerInfo(context, PeerId(id), analyticsContext: origin)
        }
        return (libraries, images, origin)
    }

    static func period(_ minDate: Int32, _ maxDate: Int32) -> String {
        let from = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(minDate)))
        let to = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(maxDate)))
        return "\(from) – \(to)"
    }

    private static func snapshot(_ stats: GroupStats, graphs: [Graph], postbox: Postbox) -> Signal<Snapshot, NoError> {
        let posters = stats.topPosters.filter { $0.messageCount > 0 }.map { poster in
            Member(id: poster.peerId, metrics: [("Stats.GroupTopPosterMessages_other", poster.messageCount), ("Stats.GroupTopPosterChars_other", poster.averageChars)])
        }
        let admins = stats.topAdmins.filter { $0.deletedCount > 0 || $0.kickedCount > 0 || $0.bannedCount > 0 }.map { admin in
            Member(id: admin.peerId, metrics: [
                ("Stats.GroupTopAdminDeletions_other", admin.deletedCount),
                ("Stats.GroupTopAdminKicks_other", admin.kickedCount),
                ("Stats.GroupTopAdminBans_other", admin.bannedCount),
            ])
        }
        let inviters = stats.topInviters.filter { $0.inviteCount > 0 }.map { inviter in
            Member(id: inviter.peerId, metrics: [("Stats.GroupTopInviterInvites_other", inviter.inviteCount)])
        }
        let ids = Set((posters + admins + inviters).map(\.id))
        let overview: [(String, String, StatsValue, Bool)] = [
            ("members", "Stats.GroupMembers", stats.members, stats.members.current > 0),
            ("messages", "Stats.GroupMessages", stats.messages, stats.messages.current != 0),
            ("viewers", "Stats.GroupViewers", stats.viewers, stats.viewers.current > 0),
            ("posters", "Stats.GroupPosters", stats.posters, stats.posters.current > 0),
        ]
        let snapshot = Snapshot(
            dates: period(stats.period.minDate, stats.period.maxDate),
            overview: overview.filter { $0.3 }.map { ChannelOverviewItem(title: _NSLocalizedString($0.1), value: $0.2.attributedString) },
            graphs: graphs,
            posters: posters,
            admins: admins,
            inviters: inviters
        )
        guard !ids.isEmpty else { return .single(snapshot) }
        return postbox.transaction { transaction in
            let displayable = Set(ids.filter { transaction.getPeer($0)?.rawDisplayTitle.isEmpty == false })
            var result = snapshot
            result.posters = posters.filter { displayable.contains($0.id) }
            result.admins = admins.filter { displayable.contains($0.id) }
            result.inviters = inviters.filter { displayable.contains($0.id) }
            return result
        }
    }
}
