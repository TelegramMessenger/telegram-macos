import Cocoa
import AppAnalytics
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import PremiumStatusViews
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum SimilarBotsLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId, recommendedBots: RecommendedBots?, profileTheme: Signal<PeerInfoRowTheme?, NoError>, analyticsContext: AnalyticsContext?, recommendations: Signal<(RecommendedBots?, Bool), NoError>? = nil) -> LoomLibraries {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let libraries = LoomLibraries([LoomTelegramLibraries.similarBots])
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        libraries.implementSource("similarBots.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = avatars
                screen.analyticsContext = origin
            }
            let states = recommendations ?? (.single((recommendedBots, context.isPremium)) |> then(combineLatest(
                context.engine.peers.recommendedBots(peerId: peerId),
                context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                    |> map { $0?.isPremium ?? false }
            )))
            let disposable = (combineLatest(states, profileTheme, appearanceSignal) |> deliverOnMainQueue).start(next: { state, rowTheme, appearance in
                let (recommendations, isPremium) = state
                let bots = recommendations?.bots
                avatars.update(bots?.compactMap { peer -> TelegramUser? in
                    guard case let .user(bot) = peer else { return nil }
                    return bot
                } ?? [])
                let limit = context.appConfiguration.getGeneralValue("recommended_channels_limit_premium", orElse: 0)
                let plain = appearance.presentation.colors.listBackground == appearance.presentation.colors.background
                update(record(bots: bots, isPremium: isPremium, limit: Int(limit), rowTheme: rowTheme, plain: plain))
            })
            return { disposable.dispose() }
        }
        libraries.implement("similarBots.markdownRuns") { args in
            markdownRuns(args[0].text)
        }
        libraries.implementAction("similarBots.openChat") { args, _ in
            guard let id = Int64(args[0].text) else { return }
            let target = PeerId(id)
            let targetOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: target, inherited: origin)
            let presentation = targetOrigin.beginPresentation()
            defer { presentation.end() }
            Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: .bot, selection: .peer), scope: targetOrigin.scope)
            PeerInfoAppActions.openSimilarPeerChatObserved(context, target, analyticsContext: targetOrigin)
        }
        libraries.implementAction("similarBots.showPremium") { _, _ in
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: .bot, selection: .premium), scope: origin.scope)
            PeerInfoUIHooks.shared.showPremiumBoarding(context, .recommendedChannels, false, origin)
        }
        return libraries
    }

    private static func record(bots: [EnginePeer]?, isPremium: Bool, limit: Int, rowTheme: PeerInfoRowTheme?, plain: Bool) -> Value {
        .record([
            "ready": .bool(true),
            "bots": bots.map { .list($0.map(botRecord)) } ?? .null,
            "isPremium": .bool(isPremium),
            "plain": .bool(plain),
            "palette": rowTheme.map { .record([
                "background": color($0.backgroundColor),
                "text": color($0.textColor),
                "status": color($0.grayTextColor),
                "separator": color($0.borderColor),
                "accent": color($0.accentColor),
            ]) } ?? .null,
            "limit": .int(limit),
        ])
    }

    private static func botRecord(_ peer: EnginePeer) -> Value {
        guard case let .user(bot) = peer else { return .record(["user": .bool(false)]) }
        let status = bot.subscriberCount.map { count in
            let count = Int(count)
            return L.peer.statusUsers(count).replacingOccurrences(of: "\(count)", with: count.formattedWithSeparator)
        }
        let markWidth = PremiumStatusControl.controlSize(bot, false, left: false).map { Int($0.width) }
        return .record([
            "user": .bool(true),
            "id": .string(String(bot.id.toInt64())),
            "avatar": .string(LoomPeerAvatars.name(bot.id)),
            "title": .string(bot.displayTitle),
            "status": status.map(Value.string) ?? .null,
            "markWidth": markWidth.map(Value.int) ?? .null,
            "verificationIcon": .bool(bot.verificationIconFileId != nil),
            "trust": .string(PremiumStatusControl.accessibilityTrustLabel(bot) ?? ""),
        ])
    }

    private static func markdownRuns(_ source: String) -> Value {
        let markdown = LoomMarkdown.parse(source)
        let text = NSMutableAttributedString(string: markdown.string)
        let weightKey = NSAttributedString.Key("weight")
        let linkKey = NSAttributedString.Key.link
        for range in markdown.bold {
            text.addAttribute(weightKey, value: true, range: range)
        }
        for link in markdown.links {
            text.addAttribute(linkKey, value: true, range: link.range)
        }
        var runs: [Value] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            runs.append(.record([
                "text": .string((text.string as NSString).substring(with: range)),
                "bold": .bool(attributes[weightKey] != nil),
                "linked": .bool(attributes[linkKey] != nil),
            ]))
        }
        return .list(runs)
    }

    private static func color(_ color: NSColor) -> Value {
        .string("\(color.hexString)@\(color.alphaComponent)")
    }
}
