import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

enum MessagePollStatsLoomLibrary {
    static func make(context: any AccountContextProtocol, messageId: MessageId) -> LoomLibraries {
        let stats = PollStatsContext(account: context.account, messageId: messageId)
        return make(votesGraph: stats.state |> map { $0.stats?.votesGraph }, loadVotesGraph: { [weak stats] in stats?.loadVotesGraph() })
    }

    static func make(votesGraph: Signal<StatsGraph?, NoError>, loadVotesGraph: @escaping () -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.pollStats])
        let charts = PollResultsHooks.shared.makeStatsChartBuilder?()
        libraries.implementSource("pollStats.timeline") { _, _, update in
            let disposable = (votesGraph |> distinctUntilChanged |> deliverOnMainQueue).start(next: { graph in
                update(record(graph, charts: charts))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("pollStats.loadTimeline") { _, _ in loadVotesGraph() }
        return libraries
    }

    private static func record(_ graph: StatsGraph?, charts: (any PollStatsChartBuilder)?) -> Value {
        let state: Value
        let chart: Value?
        if let graph {
            if case .OnDemand = graph {
                state = .string("onDemand")
            } else {
                state = .string("available")
            }
            chart = charts?.updateLines("votes", graph: graph, seriesCount: 2)
        } else {
            state = .null
            chart = charts?.setSkeleton("votes", seriesCount: 2)
        }
        return ["graphState": state, "chart": chart ?? .null]
    }
}
