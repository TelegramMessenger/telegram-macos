import Cocoa
import AppAnalytics
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import PremiumStatusUI
import PremiumUI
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
                let bots = recommendations.map { $0.bots.compactMap { peer -> TelegramUser? in
                    guard case let .user(bot) = peer else { return nil }
                    return bot
                } }
                avatars.update(bots ?? [])
                let limit = context.appConfiguration.getGeneralValue("recommended_channels_limit_premium", orElse: 0)
                let plain = appearance.presentation.colors.listBackground == appearance.presentation.colors.background
                update(record(bots: bots, isPremium: isPremium, limit: Int(limit), rowTheme: rowTheme, plain: plain))
            })
            return { disposable.dispose() }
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
            prem(with: PremiumBoardingController(context: context, source: .recommended_channels, analyticsContext: origin), for: context.window)
        }
        return libraries
    }

    private static func record(bots: [TelegramUser]?, isPremium: Bool, limit: Int, rowTheme: PeerInfoRowTheme?, plain: Bool) -> Value {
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
            ]) } ?? .null,
            "promo": bots != nil && !isPremium ? premiumSpans(limit: limit, linkColor: rowTheme?.accentColor) : .list([]),
        ])
    }

    private static func botRecord(_ bot: TelegramUser) -> Value {
        let id = String(bot.id.toInt64())
        let status: String
        if let count = bot.subscriberCount {
            let count = Int(count)
            status = L.peer.statusUsers(count).replacingOccurrences(of: "\(count)", with: count.formattedWithSeparator)
        } else {
            status = L.presence.bot
        }
        let markWidth = PremiumStatusControl.controlSize(bot, false, left: false)?.width ?? 0
        return .record([
            "id": .string(id),
            "avatar": .string(LoomPeerAvatars.name(bot.id)),
            "title": .string(bot.displayTitle),
            "status": .string(status),
            "mark": .string(markWidth > 0 ? "peerStatus:\(id)" : ""),
            "markWidth": .int(Int(markWidth)),
            "leftMark": .string(PremiumStatusControl.hasControl(bot, left: true) ? "peerStatus:\(id):left" : ""),
            "trust": .string(PremiumStatusControl.accessibilityTrustLabel(bot) ?? ""),
        ])
    }

    private static func premiumSpans(limit: Int, linkColor: NSColor?) -> Value {
        let markdown = LoomMarkdown.parse(L.channel.similarPremium(limit))
        let text = NSMutableAttributedString(string: markdown.string)
        let weightKey = NSAttributedString.Key("weight")
        let linkKey = NSAttributedString.Key.link
        for range in markdown.bold {
            text.addAttribute(weightKey, value: true, range: range)
        }
        for link in markdown.links {
            text.addAttribute(linkKey, value: true, range: link.range)
        }
        var spans: [Value] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            var span: [String: Value] = ["text": .string((text.string as NSString).substring(with: range))]
            if attributes[weightKey] != nil {
                span["weight"] = .string("medium")
            }
            if attributes[linkKey] != nil {
                span["link"] = .string("premium")
                span["color"] = linkColor.map(color)
            }
            spans.append(.record(span))
        }
        return .list(spans)
    }

    private static func color(_ color: NSColor) -> Value {
        .string("\(color.hexString)@\(color.alphaComponent)")
    }
}
