import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import InlineStickerLayer
import SwiftSignalKit
import LoomAppKit; import ColorEquality
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

func SimilarChannelsController(
    context: any AccountContextProtocol,
    peerId: PeerId,
    recommendedChannels: RecommendedChannels?,
    profileTheme: Signal<PeerInfoRowTheme?, NoError> = .single(nil),
    analyticsContext: AnalyticsContext? = nil,
    transparent: Bool = false
) -> LoomScreenHost? {
    var native: [String: Any] = ["peerId": peerId, "profileTheme": profileTheme]
    native["recommendedChannels"] = recommendedChannels
    native["analyticsContext"] = analyticsContext
    return LoomScreens.controller("channel.similar", context: context, state: ["transparent": .bool(transparent)], native: native) as? LoomScreenHost
}

public enum PeerRecommendation {
    public static func record(_ enginePeer: EnginePeer, subscribers: Int32?) -> Value {
        let peer = enginePeer._asPeer()
        let markWidth = PremiumStatusControl.controlSize(peer, false, left: false).map { Int($0.width) }
        var fields: LoomRecord = [
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer is TelegramUser ? peer.displayTitle : peer.rawDisplayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "markWidth": markWidth.map(Value.int) ?? .null,
            "verificationIcon": .bool(peer.verificationIconFileId != nil),
            "trust": .string(PremiumStatusControl.accessibilityTrustLabel(peer) ?? "")
        ]
        if let subscribers {
            fields["subscribers"] = .int(Int(subscribers))
        } else if case let .user(bot) = enginePeer {
            fields["user"] = true
            fields["users"] = bot.subscriberCount.map { .int(Int($0)) } ?? .null
        } else {
            fields["user"] = false
        }
        return .record(fields)
    }

    static func configuration(context: any AccountContextProtocol, environment: LoomUIEnvironment, peerId: PeerId, arguments: LoomScreenArguments, bots: Bool) -> LoomScreenConfiguration {
        let profileTheme = arguments.native("profileTheme", as: Signal<PeerInfoRowTheme?, NoError>.self) ?? .single(nil)
        let inherited = arguments.native("analyticsContext", as: AnalyticsContext.self) ?? Analytics.shared.unresolvedContext()
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited)
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        var state: [String: Value] = ["peerId": .string(String(peerId.toInt64())), "premium": .bool(context.isPremium)]
        if bots, let seed = arguments.native("recommendedBots", as: RecommendedBots.self) {
            avatars.update(seed.bots.map { $0._asPeer() })
            state["data"] = ["ready": true, "bots": .list(seed.bots.map { record($0, subscribers: nil) })]
        } else if !bots, let seed = arguments.native("recommendedChannels", as: RecommendedChannels.self) {
            avatars.update(seed.channels.map { $0.peer._asPeer() })
            state["data"] = ["channels": .list(seed.channels.map { record($0.peer, subscribers: $0.subscribers) })]
        }
        var rowTheme: PeerInfoRowTheme?
        let themed = bots ? environment : themedEnvironment(environment, profileTheme: { rowTheme })
        let subscription = MetaDisposable()
        return LoomScreenConfiguration(environment: themed, state: state, images: avatars, onClose: { subscription.dispose() }, configure: { controller in
            guard let screen = controller as? LoomScreenController else { return }
            screen.analyticsContext = origin
            screen.onPublish = { [weak context] value in
                guard let context else { return }
                let kind: AnalyticsEvents.PeerInfoRecommendationSelectKind = bots ? .bot : .channel
                if value == .string("premium") {
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: kind, selection: .premium), scope: origin.scope)
                    PeerInfoUIHooks.shared.showPremiumBoarding(context, .recommendedChannels, false, origin)
                } else if let id = Int64(value.text) {
                    let target = PeerId(id)
                    let selected = Analytics.shared.captureContext(engine: context.engine, peerId: target, inherited: origin)
                    let presentation = selected.beginPresentation()
                    defer { presentation.end() }
                    Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: kind, selection: .peer), scope: selected.scope)
                    PeerInfoAppActions.openSimilarPeerChatObserved(context, target, analyticsContext: selected)
                }
            }
            subscription.set((combineLatest(profileTheme, appearanceSignal) |> deliverOnMainQueue).start(next: { [weak screen] colors, appearance in
                let palette = appearance.presentation.colors
                screen?.set("plainList", .bool(palette.listBackground == palette.background))
                if bots {
                    screen?.set("profilePalette", colors.map { .record([
                        "background": .string($0.documentColor(\.backgroundColor)),
                        "text": .string($0.documentColor(\.textColor)),
                        "status": .string($0.documentColor(\.grayTextColor)),
                        "separator": .string($0.documentColor(\.borderColor)),
                        "accent": .string($0.documentColor(\.accentColor))
                    ]) } ?? .null)
                } else if rowTheme != colors {
                    rowTheme = colors
                    screen?.set("hasProfileTheme", .bool(colors != nil))
                    DispatchQueue.main.async { [weak screen] in screen?.loomView?.theme = themed.refresh().theme }
                }
            }))
        })
    }

    private static func themedEnvironment(_ base: LoomUIEnvironment, profileTheme: @escaping () -> PeerInfoRowTheme?) -> LoomUIEnvironment {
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
}
