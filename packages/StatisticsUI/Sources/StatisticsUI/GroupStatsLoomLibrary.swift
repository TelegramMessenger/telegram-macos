import AppAnalytics
import Foundation
import InputDataUI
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
        let value: StatsGraph
        let type: ChartItemType

        var seriesCount: Int { id == "growthGraph" ? 1 : 2 }
    }

    struct Snapshot {
        var dates: Value?
        var overview: [String: Value] = [:]
        var graphs: [Graph] = []
        var posters: [GroupStatsTopPoster] = []
        var admins: [GroupStatsTopAdmin] = []
        var inviters: [GroupStatsTopInviter] = []
        var namedPeers: Set<PeerId> = []

        func record(charts: StatisticsLoomCharts, loadDetails: @escaping (StatsGraph, Int64) -> Signal<StatsGraph?, NoError>) -> Value {
            let chartRecords: [String: Value]
            if dates == nil {
                chartRecords = [
                    "growthGraph": charts.set("growthGraph", .skeleton(seriesCount: 1)),
                    "membersGraph": charts.set("membersGraph", .skeleton(seriesCount: 2)),
                ]
            } else {
                chartRecords = Dictionary(uniqueKeysWithValues: graphs.map { graph in
                    let chart = charts.update(graph.id, graph: graph.value, type: graph.type, seriesCount: graph.seriesCount, loadDetails: loadDetails)
                    return (graph.id, chart)
                })
            }
            let colors = theme.colors
            return .record([
                "dates": dates ?? .null,
                "overview": .record(overview),
                "overviewColors": .record([
                    "textMatchesGreen": .bool(colors.text == colors.greenUI),
                    "textMatchesRed": .bool(colors.text == colors.redUI),
                    "redMatchesGreen": .bool(colors.redUI == colors.greenUI),
                ]),
                "charts": .record(chartRecords),
                "posters": .list(posters.map { poster in
                    .record(peerFields(poster.peerId, counts: [
                        "messageCount": poster.messageCount,
                        "averageChars": poster.averageChars,
                    ]))
                }),
                "admins": .list(admins.map { admin in
                    .record(peerFields(admin.peerId, counts: [
                        "deletedCount": admin.deletedCount,
                        "kickedCount": admin.kickedCount,
                        "bannedCount": admin.bannedCount,
                    ]))
                }),
                "inviters": .list(inviters.map { inviter in
                    .record(peerFields(inviter.peerId, counts: ["inviteCount": inviter.inviteCount]))
                }),
            ])
        }

        private func peerFields(_ id: PeerId, counts: [String: Int32]) -> [String: Value] {
            var fields = counts.mapValues { Value.int(Int($0)) }
            fields["id"] = .string(String(id.toInt64()))
            fields["hasTitle"] = .bool(namedPeers.contains(id))
            return fields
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
            let graphSources: [(id: String, value: KeyPath<GroupStats, StatsGraph>, type: ChartItemType, load: () -> Void)] = [
                ("growthGraph", \.growthGraph, .lines, statsContext.loadGrowthGraph),
                ("membersGraph", \.membersGraph, .lines, statsContext.loadMembersGraph),
                ("newMembersBySourceGraph", \.newMembersBySourceGraph, .bars, statsContext.loadNewMembersBySourceGraph),
                ("languagesGraph", \.languagesGraph, .pie, statsContext.loadLanguagesGraph),
                ("messagesGraph", \.messagesGraph, .bars, statsContext.loadMessagesGraph),
                ("actionsGraph", \.actionsGraph, .lines, statsContext.loadActionsGraph),
                ("topHoursGraph", \.topHoursGraph, .hourlyStep, statsContext.loadTopHoursGraph),
                ("topWeekdaysGraph", \.topWeekdaysGraph, .area, statsContext.loadTopWeekdaysGraph),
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
                    return Graph(id: source.id, value: graph, type: source.type)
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

    static func period(_ minDate: Int32, _ maxDate: Int32) -> Value {
        .record([
            "start": .string(dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(minDate)))),
            "end": .string(dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(maxDate)))),
        ])
    }

    private static func overviewValue(_ value: StatsValue) -> Value {
        .record([
            "current": .double(value.current),
            "previous": .double(value.previous),
            "value": .string(compactCount(value.current)),
            "deltaMagnitude": .string(compactCount(abs(value.current - value.previous))),
        ])
    }

    private static func compactCount(_ value: Double) -> String {
        guard let integer = Int(exactly: value.rounded(.towardZero)), integer < 1_000_000_000_000_000 else { return "" }
        return integer.prettyNumber
    }

    private static func snapshot(_ stats: GroupStats, graphs: [Graph], postbox: Postbox) -> Signal<Snapshot, NoError> {
        let ids = Set(stats.topPosters.map(\.peerId) + stats.topAdmins.map(\.peerId) + stats.topInviters.map(\.peerId))
        let snapshot = Snapshot(
            dates: period(stats.period.minDate, stats.period.maxDate),
            overview: [
                "members": overviewValue(stats.members),
                "messages": overviewValue(stats.messages),
                "viewers": overviewValue(stats.viewers),
                "posters": overviewValue(stats.posters),
            ],
            graphs: graphs,
            posters: stats.topPosters,
            admins: stats.topAdmins,
            inviters: stats.topInviters
        )
        guard !ids.isEmpty else { return .single(snapshot) }
        return postbox.transaction { transaction in
            var result = snapshot
            result.namedPeers = Set(ids.filter { transaction.getPeer($0)?.rawDisplayTitle.isEmpty == false })
            return result
        }
    }
}
