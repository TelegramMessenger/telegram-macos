import AppAnalytics
import Foundation
import InputDataUI
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

public enum PeerRecommendation {
    public static func record(_ enginePeer: EnginePeer, subscribers: Int32?) -> Value {
        let peer = enginePeer._asPeer()
        var fields: LoomRecord = [
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer is TelegramUser ? peer.displayTitle : peer.rawDisplayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "nameMarks": .record(LoomPeerRecord.marks(peer, includeLiteMode: subscribers != nil))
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

final class RelatedPeersPage: LoomBoundLibrary {
    private let kind: AnalyticsEvents.PeerInfoRecommendationSelectKind?
    private let profileTheme: Signal<PeerInfoRowTheme?, NoError>
    private let standalone: Bool
    private let premium: Bool
    private var rowTheme: PeerInfoRowTheme?
    private let subscription = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        switch arguments.id {
        case "peerinfo.similarbots": kind = .bot
        case "channel.similar": kind = .channel
        case "profile.groupsincommon": kind = nil
        default: return nil
        }
        profileTheme = arguments.native("profileTheme") ?? .single(nil)
        standalone = arguments.state["standalone"] == true
        premium = kind != nil && arguments.context?.isPremium == true
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        guard let kind else { return }
        screen.state["premium"] = .bool(premium)
        if kind == .channel, let environment = screen.environment { screen.environment = Self.themedEnvironment(environment, profileTheme: { [weak self] in self?.rowTheme }) }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("page") { PeerInfoRequests() }
        screen.onPublish = { [weak screen, kind] value in
            guard let screen, let context = screen.account as? any AccountContextProtocol else { return }
            guard let kind else {
                if let id = EnginePeer.Id(loomArgument: value) {
                    PeerInfoAppActions.openRelatedPeerChatObserved(context, id, analyticsContext: screen.analyticsContext)
                }
                return
            }
            guard let origin = screen.analyticsContext else { return }
            if value == .string("premium") {
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: kind, selection: .premium), scope: origin.scope)
                context.showPremium(.recommended_channels, analyticsContext: origin)
            } else if let target = EnginePeer.Id(loomArgument: value) {
                let selected = Analytics.shared.captureContext(engine: context.engine, peerId: target, inherited: origin)
                let presentation = selected.beginPresentation()
                defer { presentation.end() }
                Analytics.shared.send(AnalyticsEvents.peerInfoRecommendationSelect(kind: kind, selection: .peer), scope: selected.scope)
                PeerInfoAppActions.openRelatedPeerChatObserved(context, target, analyticsContext: selected)
            }
        }
        guard let kind else {
            guard !standalone else { return }
            screen.isEmbeddedPage = true
            subscription.set((profileTheme |> deliverOnMainQueue).start(next: { [weak screen] value in
                screen?.set("profileColors", value.map { [
                    "text": .string(PeerInfoLoomRowsItem.hex($0.textColor)),
                    "background": .string(PeerInfoLoomRowsItem.hex($0.backgroundColor)),
                    "border": .string(PeerInfoLoomRowsItem.hex($0.borderColor))
                ] } ?? .null)
            }))
            return
        }
        subscription.set((combineLatest(profileTheme, appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self, weak screen] colors, appearance in
            guard let self, let screen else { return }
            let palette = appearance.presentation.colors
            screen.set("plainList", .bool(palette.listBackground == palette.background))
            if kind == .bot {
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
                DispatchQueue.main.async { [weak screen] in screen.map { $0.application?.update(context: $0.environment.refresh(), themeOnly: true) } }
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
