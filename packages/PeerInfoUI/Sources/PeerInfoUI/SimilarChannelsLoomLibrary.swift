import AppAnalytics
import Foundation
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

enum SimilarChannelsLoomLibrary {
    static func make(
        context: any AccountContextProtocol,
        environment: LoomUIEnvironment,
        peerId: PeerId,
        recommendedChannels: RecommendedChannels?,
        profileTheme: Signal<PeerInfoRowTheme?, NoError>,
        analyticsContext: AnalyticsContext?
    ) -> (libraries: LoomLibraries, images: LoomPeerAvatars, environment: LoomUIEnvironment) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let images = avatars(context: context)
        let libraries = LoomLibraries([LoomTelegramLibraries.similarChannels])
        var rowTheme: PeerInfoRowTheme?
        let screenEnvironment = themedEnvironment(environment, profileTheme: { rowTheme })

        libraries.implementSource("similarChannels.state") { [weak context] _, call, update in
            guard let context else { return {} }
            let view = call.origin as? LoomView
            if let view, let screen = LoomScreenController.owner(of: view), screen.analyticsContext == nil {
                screen.analyticsContext = origin
            }

            let initial = (recommendedChannels, context.isPremium)
            let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            let live = combineLatest(context.engine.peers.recommendedChannels(peerId: peerId), peer)
                |> map { channels, peer in (channels, peer?.isPremium ?? false) }
            let recommendations = origin.preservingPresentation(.single(initial) |> then(live))
            let signal = combineLatest(queue: .mainQueue(), recommendations, profileTheme, appearanceSignal)
            let disposable = signal.start(next: { [weak context, weak view] recommendations, profileTheme, appearance in
                guard let context else { return }
                if rowTheme != profileTheme {
                    rowTheme = profileTheme
                    DispatchQueue.main.async { [weak view] in
                        view?.theme = screenEnvironment.refresh().theme
                    }
                }
                let (channels, isPremium) = recommendations
                let limit = context.appConfiguration.getGeneralValue("recommended_channels_limit_premium", orElse: 0)
                let palette = appearance.presentation.colors
                images.update(channels?.channels.map { $0.peer._asPeer() } ?? [])
                update(record(channels: channels, isPremium: isPremium, limit: limit, hasProfileTheme: profileTheme != nil, plain: palette.listBackground == palette.background))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("similarChannels.open") { [weak context] args, _ in
            guard let context, let id = args.first?.asString.flatMap(Int64.init) else { return }
            let peerId = PeerId(id)
            let targetOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: origin)
            let presentation = targetOrigin.beginPresentation()
            defer { presentation.end() }
            Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: .channel, selection: .peer), scope: targetOrigin.scope)
            PeerInfoAppActions.openSimilarPeerChatObserved(context, peerId, analyticsContext: targetOrigin)
        }

        libraries.implementAction("similarChannels.premium") { [weak context] _, _ in
            guard let context else { return }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: .channel, selection: .premium), scope: origin.scope)
            prem(with: PremiumBoardingController(context: context, source: .recommended_channels, analyticsContext: origin), for: context.window)
        }

        return (libraries, images, screenEnvironment)
    }

    static func avatars(context: any AccountContextProtocol) -> LoomPeerAvatars {
        LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    static func themedEnvironment(_ base: LoomUIEnvironment, profileTheme: @escaping () -> PeerInfoRowTheme?) -> LoomUIEnvironment {
        let resolver = base.resolver
        return LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust) {
            var context = base.refresh()
            if let colors = profileTheme() {
                context.theme.colors["card"] = colors.backgroundColor.cgColor
                context.theme.colors["text"] = colors.textColor.cgColor
                context.theme.colors["secondary"] = colors.grayTextColor.cgColor
                context.theme.colors["separator"] = colors.borderColor.cgColor
                context.theme.colors["link"] = colors.accentColor.cgColor
            }
            return context
        }
    }

    static func record(channels: RecommendedChannels?, isPremium: Bool, limit: Int32, hasProfileTheme: Bool, plain: Bool) -> Value {
        .record([
            "available": .bool(channels != nil),
            "channels": .list(channels?.channels.map(channelRecord) ?? []),
            "isPremium": .bool(isPremium),
            "limit": .int(Int(limit)),
            "hasProfileTheme": .bool(hasProfileTheme),
            "plain": .bool(plain),
        ])
    }

    private static func channelRecord(_ channel: RecommendedChannels.Channel) -> Value {
        let peer = channel.peer._asPeer()
        let id = String(peer.id.toInt64())
        let count = Int(channel.subscribers)
        let status = L.peerMedia.statusSubscribers(count)
            .replacingOccurrences(of: String(count), with: count.prettyNumber)
        let markWidth = PremiumStatusControl.controlSize(peer, false, left: false)?.width
        let leftMark = PremiumStatusControl.hasControl(peer, left: true)
        return .record([
            "id": .string(id),
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "status": .string(status),
            "mark": .string(markWidth == nil ? "" : "peerStatus:\(id)"),
            "markWidth": .int(Int(markWidth ?? 16)),
            "leftMark": .string(leftMark ? "peerStatus:\(id):left" : ""),
            "trust": .string(PremiumStatusControl.accessibilityTrustLabel(peer) ?? ""),
        ])
    }
}
