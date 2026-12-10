import AppAnalytics
import CoreGraphics
import Foundation
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore

public struct StatisticsBoostHooks {
    public var showGiveaway: (any AccountContextProtocol, PeerId, PrepaidGiveaway?, Bool) -> Void = { _, _, _, _ in }
    public var showBoostChannel: (any AccountContextProtocol, Peer, ChannelBoostStatus, MyBoostStatus?, Bool) -> Void = { _, _, _, _, _ in }
    public var counterBadgeWidth: (String) -> CGFloat = { _ in 0 }
    public var lightningIcon: () -> CGImage? = { nil }
    public var giveawayTypeImage: (Int) -> CGImage? = { _ in nil }
    public var pullMessageText: (Message) -> String = { _ in "" }
    public var makeStoryRingLayer: (Bool) -> (any LoomHostedLayer)? = { _ in nil }

    public init() {}

    private static var installed: StatisticsBoostHooks?

    public static var shared: StatisticsBoostHooks {
        return installed ?? StatisticsBoostHooks()
    }

    public static func install(_ hooks: StatisticsBoostHooks) {
        installed = hooks
    }
}

public extension AppAction where Input == PeerId, Output == ViewController? {
    static var statisticsMakeStarMonetizationController: Self { .init("statistics.makeStarMonetizationController") }
}

public extension AppAction where Input == (PeerId, AnalyticsContext?), Output == Void {
    static var statisticsOpenPeerInfo: Self { .init("statistics.openPeerInfo") }
}

public extension AppAction where Input == (MessageId, AnalyticsContext), Output == Void {
    static var statisticsOpenMessage: Self { .init("statistics.openMessage") }
}

public extension AppAction where Input == (PeerId, Int32, AnalyticsContext), Output == Void {
    static var statisticsShowStory: Self { .init("statistics.showStory") }
}

public extension AppAction where Input == String, Output == Void {
    static var statisticsShareLink: Self { .init("statistics.shareLink") }
    static var statisticsOpenGiftSlug: Self { .init("statistics.openGiftSlug") }
}

public enum StatisticsAppActions {
    public static func installStoryStatsAction() {
        AppActions.register(.featureOpenStoryStats) { context, input in
            let (item, peer, analyticsContext) = input
            let controller: ViewController?
            if let analyticsContext {
                controller = MessageStatsController(context, subject: .story(item, peer), analyticsContext: analyticsContext)
            } else {
                controller = MessageStatsController(context, subject: .story(item, peer))
            }
            if let controller {
                context.bindings.rootNavigation().push(controller)
            }
        }
    }

    static func openPeerInfo(_ context: any AccountContextProtocol, _ peerId: PeerId, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        AppActions.perform(.statisticsOpenPeerInfo, context, (peerId, origin))
    }

    static func openMessage(_ context: any AccountContextProtocol, _ message: EngineMessage, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: message.containsSecretMedia ? Analytics.shared.unresolvedContext() : analyticsContext)
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        AppActions.perform(.statisticsOpenMessage, context, (message.id, origin))
    }

    static func showStory(_ context: any AccountContextProtocol, _ peerId: PeerId, _ storyId: Int32, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        AppActions.perform(.statisticsShowStory, context, (peerId, storyId, origin))
    }
}

public enum StatisticsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("channel.booststats", bundle: .module) { context, arguments in
            guard let peerId = arguments.native("peerId", as: PeerId.self)
                ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            let isGroup = arguments.native("isGroup", as: Bool.self) ?? arguments.state["isGroup"]?.isTruthy ?? false
            return ChannelBoostStatsLoomLibrary.make(context: context, peerId: peerId, isGroup: isGroup)
        }
        LoomScreenRegistry.registerScreen("stats.sections", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let peerId = arguments.native("peerId", as: PeerId.self)
                    ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                    ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            let isChannel = arguments.native("isChannel", as: Bool.self) ?? arguments.state["isChannel"]?.isTruthy ?? true
            let monetization = arguments.native("monetization", as: Bool.self) ?? arguments.state["monetization"]?.isTruthy ?? false
            let stars = arguments.native("stars", as: Bool.self) ?? arguments.state["stars"]?.isTruthy ?? false
            let onlyMonetization = arguments.native("onlyMonetization", as: Bool.self) ?? arguments.state["onlyMonetization"]?.isTruthy ?? false
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let sections = ChannelStatsSectionsLoomLibrary.make(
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
                libraries: sections.libraries,
                configure: { controller in
                    guard let screen = controller as? LoomScreenController else { return }
                    screen.sectionControllers = sections.controllers
                    screen.analyticsContext = sections.origin
                }
            )
        }
    }
}
