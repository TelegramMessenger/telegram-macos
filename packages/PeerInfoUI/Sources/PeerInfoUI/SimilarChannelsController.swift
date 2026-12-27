import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import InlineStickerLayer
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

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
}

final class RecommendationPage: LoomBoundLibrary {
    private let bots: Bool
    private let profileTheme: Signal<PeerInfoRowTheme?, NoError>
    private let opening: LoomScreenArguments
    private var rowTheme: PeerInfoRowTheme?
    private let subscription = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        bots = arguments.id == "peerinfo.similarbots"
        profileTheme = arguments.native("profileTheme") ?? .single(nil)
        opening = arguments
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["premium"] = .bool(opening.context?.isPremium == true)
        if !bots, let environment = opening.environment { screen.environment = Self.themedEnvironment(environment, profileTheme: { [weak self] in self?.rowTheme }) }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("page") { PeerInfoRequests() }
        let kind: AnalyticsEvents.PeerInfoRecommendationSelectKind = bots ? .bot : .channel
        screen.onPublish = { [weak screen] value in
            guard let screen, let context = screen.account as? any AccountContextProtocol, let origin = screen.analyticsContext else { return }
            if value == .string("premium") {
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: kind, selection: .premium), scope: origin.scope)
                context.showPremium(.recommended_channels, analyticsContext: origin)
            } else if let target = PeerId(loomArgument: value) {
                let selected = Analytics.shared.captureContext(engine: context.engine, peerId: target, inherited: origin)
                let presentation = selected.beginPresentation()
                defer { presentation.end() }
                Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: kind, selection: .peer), scope: selected.scope)
                PeerInfoAppActions.openSimilarPeerChatObserved(context, target, analyticsContext: selected)
            }
        }
        subscription.set((combineLatest(profileTheme, appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self, weak screen] colors, appearance in
            guard let self, let screen else { return }
            let palette = appearance.presentation.colors
            screen.set("plainList", .bool(palette.listBackground == palette.background))
            if self.bots {
                screen.set("profilePalette", colors.map { [
                    "background": .string($0.documentColor(\.backgroundColor)),
                    "text": .string($0.documentColor(\.textColor)),
                    "status": .string($0.documentColor(\.grayTextColor)),
                    "separator": .string($0.documentColor(\.borderColor)),
                    "accent": .string($0.documentColor(\.accentColor))
                ] } ?? .null)
            } else if self.rowTheme != colors {
                self.rowTheme = colors
                screen.set("hasProfileTheme", .bool(colors != nil))
                DispatchQueue.main.async { [weak screen] in screen.map { $0.loomView?.theme = $0.environment.refresh().theme } }
            }
        }))
    }

    func close() { subscription.dispose() }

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
