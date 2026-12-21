import AppAnalytics
import Foundation
import FeatureNavigation
import InputDataUI
import LoomUI
import Postbox
import TelegramContext
import TelegramCore

public enum StatisticsAppActions {
    public static func installStoryStatsAction() {
        AppActions.register(.featureOpenStoryStats) { context, input in
            let (item, peer, analyticsContext) = input
            var native: [String: Any] = ["subject": MessageStatsSubject.story(item, peer)]
            native["analyticsContext"] = analyticsContext
            LoomScreens.open("statistics.message", context: context, native: native, presentation: .push)
        }
    }
}

public enum MessageStatsSubject {
    case messageId(MessageId)
    case story(EngineStoryItem, EnginePeer)
}

extension LoomScreenArguments {
    var statisticsPeerId: PeerId? {
        native("peerId", as: PeerId.self) ?? state["peerId"]?.asInt.map { PeerId(Int64($0)) }
            ?? state["peerId"]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}

public enum StatisticsLoomScreens {
    public static func register() {
        for id in ["channel.statistics", "statistics.groups"] {
            LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { _, args in
                guard let context = args.context, let peerId = args.statisticsPeerId else { return nil }
                return LoomScreenConfiguration(state: ["peerId": .string(String(peerId.toInt64()))], configure: {
                    $0.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: args.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
                })
            }
        }
        LoomScreenRegistry.registerScreen("statistics.message", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let subject = args.native("subject", as: MessageStatsSubject.self) else { return nil }
            let peer: PeerId, key: String, story: Bool
            switch subject {
            case let .messageId(id): (peer, key, story) = (id.peerId, "message:\(id.peerId.toInt64()):\(id.namespace):\(id.id)", false)
            case let .story(item, owner): (peer, key, story) = (owner.id, "story:\(owner.id.toInt64()):\(item.id)", true)
            }
            return LoomScreenConfiguration(state: ["postId": .string(key), "isStory": .bool(story)], meta: ["analytics": .string((story ? AnalyticsScreen.storiesStats : .chatMessageStats).rawValue)], configure: {
                $0.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peer, inherited: args.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
            })
        }
        LoomScreenRegistry.registerScreen("channel.booststats", bundle: .module, requiresAccount: true) { _, arguments in
            guard let peerId = arguments.statisticsPeerId else { return nil }
            let isGroup = arguments.native("isGroup", as: Bool.self) ?? arguments.state["isGroup"]?.isTruthy ?? false
            return LoomScreenConfiguration(state: ["peerId": .string(String(peerId.toInt64())), "isGroup": .bool(isGroup)])
        }
        LoomScreenRegistry.registerScreen("stats.sections", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let peerId = arguments.statisticsPeerId else { return nil }
            let isChannel = arguments.native("isChannel", as: Bool.self) ?? arguments.state["isChannel"]?.isTruthy ?? true
            let monetization = arguments.native("monetization", as: Bool.self) ?? arguments.state["monetization"]?.isTruthy ?? false
            let stars = arguments.native("stars", as: Bool.self) ?? arguments.state["stars"]?.isTruthy ?? false
            let onlyMonetization = arguments.native("onlyMonetization", as: Bool.self) ?? arguments.state["onlyMonetization"]?.isTruthy ?? false
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let sections = ChannelStatsSections.make(
                context: context,
                peerId: peerId,
                isChannel: isChannel,
                monetization: monetization,
                stars: stars,
                onlyMonetization: onlyMonetization,
                analyticsContext: analyticsContext
            )
            guard !sections.controllers.isEmpty else {
                return nil
            }
            return LoomScreenConfiguration(
                state: ["available": sections.available],
                configure: { controller in
                    guard let screen = controller as? LoomScreenController else { return }
                    screen.sectionControllers = sections.controllers
                    screen.analyticsContext = sections.origin
                }
            )
        }
    }
}
