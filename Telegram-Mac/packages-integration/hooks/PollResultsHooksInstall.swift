import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import PollResultsUI
import LocationUI
import ChatUI
import LocalAgent
import ChatHistoryModel
import InputDataUI
import LoomCore
import MonetizationUI
import StatisticsUI
import TelegramContext

private final class StatisticsPollChartBuilder: PollStatsChartBuilder {
    private let charts = StatisticsLoomCharts()

    func setSkeleton(_ id: String, seriesCount: Int) -> Value {
        charts.set(id, .skeleton(seriesCount: seriesCount))
    }

    func updateLines(_ id: String, graph: StatsGraph?, seriesCount: Int) -> Value {
        charts.update(id, graph: graph, type: .lines, seriesCount: seriesCount)
    }
}

private final class StatisticsMonetizationChartBuilder: MonetizationChartBuilder {
    private let charts = StatisticsLoomCharts()

    func setSkeleton(_ id: String, seriesCount: Int) -> Value {
        charts.set(id, .skeleton(seriesCount: seriesCount))
    }

    func clear(_ id: String) {
        charts.set(id, nil)
    }

    func update(_ id: String, graph: StatsGraph?, kind: MonetizationChartKind, seriesCount: Int, rate: Double, loadDetails: ((StatsGraph, Int64) -> Signal<StatsGraph?, NoError>)?) -> Value {
        let type: ChartItemType
        switch kind {
        case .hourlyStep:
            type = .hourlyStep
        case let .currency(code):
            type = .currency(code)
        }
        return charts.update(id, graph: graph, type: type, seriesCount: seriesCount, rate: rate, loadDetails: loadDetails)
    }
}

func installPollResultsUIHooks() {
    var hooks = PollResultsHooks(
        generateMedia: { container, account, isSecretRelated in
            return Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated)
        }
    )
    hooks.agentRewrite = { peerId, text in
        return agentTextTransform(peerId, .beforePollSend, text)
    }
    hooks.agentGlow = { host, rect, radius in
        let glow = ChatAgentGlow(host: host, rect: rect, cornerRadius: radius)
        glow.show()
        return {
            glow.finish()
        }
    }
    hooks.makeLocationPickerModal = { interaction, selectCallback in
        guard let locationInteraction = interaction as? any LocationChatInteraction else { return nil }
        return LocationModalController(locationInteraction, destination: .select, selectCallback: selectCallback)
    }
    hooks.makeStatsChartBuilder = {
        StatisticsPollChartBuilder()
    }
    hooks.makeEmojiPicker = { context, onCustomEmoji, onEmoji in
        ChatHistoryModelHooks.shared.makeEmojiPicker(context, { sticker, _, _, _, _ in
            onCustomEmoji(sticker.file._parse())
        }, { string, _ in
            onEmoji(string)
        })
    }
    PollResultsHooks.install(hooks)
    AppActions.register(.monetizationMakeChartBuilder) { _, _ in
        StatisticsMonetizationChartBuilder()
    }
}

