import AppAnalytics
import Foundation
import HostedRows
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public enum PeerModerationTagRankType {
    case none
    case admin
    case owner
}

public struct PeerModerationHooks {
    public var makeTagPreviewItem: (CGFloat, any AccountContextProtocol, Peer, String, PeerModerationTagRankType, String, TelegramPresentationTheme, @escaping () -> NSRect) -> HostedRowItem = { width, _, _, _, _, _, _, _ in
        HostedRowItem(NSSize(width: width + 40, height: 0), stableId: arc4random())
    }
    public var selectAddMembers: (any AccountContextProtocol, String) -> Signal<[PeerId], NoError> = { _, _ in .complete() }
    public var selectSearchChannelMember: (any AccountContextProtocol, PeerId, PeerChannelMemberCategoriesContextsManager, String, @escaping (Peer, @escaping () -> Void, RenderedChannelParticipant?) -> Signal<[ContextMenuItem], NoError>) -> Signal<PeerId?, NoError> = { _, _, _, _, _ in .complete() }

    public init() {}

    private static var _shared: PeerModerationHooks?

    public static var shared: PeerModerationHooks {
        return _shared ?? PeerModerationHooks()
    }

    public static func install(_ hooks: PeerModerationHooks) {
        assert(Thread.isMainThread, "PeerModerationHooks.install must be called on the main thread")
        _shared = hooks
    }
}

public extension AppAction where Input == (LoomNavigationHost, PeerId), Output == Void {
    static var peerModerationPushPeerInfo: Self { .init("peerModeration.pushPeerInfo") }
}

public enum PeerModerationLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("channel.participant", bundle: .module, requiresAccount: true, make: participant)
        for id in ["peer.blocklist", "peer.permissions"] {
            LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { _, arguments in
                guard let peerId = Self.peerId(from: arguments, key: "peerId") else { return nil }
                return LoomScreenConfiguration(state: ["peerId": .string(String(peerId.toInt64()))])
            }
        }
        LoomScreenRegistry.registerScreen("peer.members", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.account as? any AccountContextProtocol, let peerId = Self.peerId(from: arguments, key: "peerId") else { return nil }
            let libraries = LoomTelegramLibraries.requests { [weak context] command, args, call in
                guard let context, let screen = call.ownerScreen else { return call.reply(.null) }
                let openInfo: (PeerId) -> Void = { [weak screen] id in
                    if let nav = screen?.navigationController { AppActions.perform(.peerModerationPushPeerInfo, context, (nav, id)) }
                }
                let openEditTag: (RenderedChannelParticipant) -> Void = { participant in
                    LoomScreens.present("channel.participant", context: context, state: ["peerId": .string(String(peerId.toInt64()))], native: ["participant": participant])
                }
                if command == "pick" {
                    call.waiveTimeout()
                    var picked = false
                    let d = (PeerModerationHooks.shared.selectAddMembers(context, L.channelMembers.selectTitle) |> take(1) |> deliverOnMainQueue).start(next: { ids in
                        picked = true
                        call.reply(.list(ids.map { .string(String($0.toInt64())) }))
                    }, completed: { if !picked { call.reply(.null) } })
                    call.onCancel { d.dispose() }
                } else if command == "editTag", let raw = args.first?.asString.flatMap(Int64.init),
                          let box: Atomic<[PeerId: RenderedChannelParticipant]> = screen.hostObject("peers.channelMembers.map"),
                          let participant = box.with({ $0[PeerId(raw)] }) {
                    openEditTag(participant)
                    call.reply(.null)
                } else if command == "search" {
                    let manager = context.peerChannelMemberCategoriesContextsManager
                    let data = screen.loomView?.runtime.value(of: "data")
                    _ = (PeerModerationHooks.shared.selectSearchChannelMember(context, peerId, manager, L.selectPeers.titleSearchMembers, { peer, closeSearch, participant in
                        guard let participant else {
                            return .single([ContextMenuItem(L.chat.contextPeerOpenInfo, handler: { closeSearch(); openInfo(peer.id) }, itemImage: "menu_open_profile")])
                        }
                        return .single(Self.memberMenuItems(participant, data: data, accountId: context.peerId, beforeAction: closeSearch, openEditTag: openEditTag, removeMember: { memberId in
                            _ = manager.updateMemberBannedRights(peerId: peerId, memberId: memberId, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)).startStandalone()
                        }, openInfo: openInfo))
                    }) |> deliverOnMainQueue).start(next: { if let id = $0 { openInfo(id) } })
                    call.reply(.null)
                } else {
                    call.reply(.null)
                }
            }
            return LoomScreenConfiguration(state: ["peerId": .string(String(peerId.toInt64()))], libraries: libraries)
        }
        LoomScreenRegistry.registerScreen("peer.restricted", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.account as? any AccountContextProtocol, let peerId = Self.peerId(from: arguments, key: "peerId"), let memberId = Self.peerId(from: arguments, key: "memberId") else { return nil }
            let participant = arguments.native("initialParticipant", as: ChannelParticipant.self)
            let updated = arguments.native("updated", as: ((TelegramChatBannedRights) -> Void).self) ?? { _ in }
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext", as: AnalyticsContext.self) ?? Analytics.shared.unresolvedContext())
                .restricting(peerId: memberId)
                .restricting(peerId: participant?.peerId ?? memberId)
            let ban = participant?.banInfo
            return LoomScreenConfiguration(state: [
                "peerId": .string(String(peerId.toInt64())), "memberId": .string(String(memberId.toInt64())),
                "participant": .string(participant.map { if case .member = $0 { "member" } else { "creator" } } ?? ""),
                "banFlags": ban.map { .int(Int($0.rights.flags.rawValue)) } ?? .null, "banUntil": ban.map { .int(Int($0.rights.untilDate)) } ?? .null,
                "bannedBy": ban.map { .string(String($0.restrictedBy.toInt64())) } ?? .null, "bannedAt": ban.map { .int(Int($0.timestamp)) } ?? .null,
                "reference": .int(Int(Date().timeIntervalSince1970)),
            ], onResult: { value in
                guard case let .record(fields) = value, let flags = fields["flags"]?.asInt.flatMap(Int32.init(exactly:)),
                      let until = fields["until"]?.asInt.flatMap(Int32.init(exactly:)) else { return }
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                updated(TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: flags), untilDate: until))
            }, configure: { controller in
                controller.analyticsContext = origin
                (controller as? LoomScreenModal)?.screen.analyticsContext = origin
            })
        }
    }

    private static func peerId(from arguments: LoomScreenArguments, key: String) -> PeerId? {
        arguments.native(key, as: PeerId.self)
            ?? arguments.state[key]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state[key]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }

    public static func validateDemotableParticipant(context: any AccountContextProtocol, participant: RenderedChannelParticipant?) -> Signal<Bool, NoError> {
        if let participant {
            let canDemote: Bool
            if case let .member(_, _, adminInfo, _, _, _) = participant.participant {
                canDemote = adminInfo.map { $0.canBeEditedByAccountPeer || $0.promotedBy == context.account.peerId } ?? true
            } else {
                canDemote = false
            }
            if !canDemote {
                LoomAppUI.info(L.channel.blacklistDemoteAdminError, for: context.window)
                return .single(false)
            }
        }
        return .single(true)
    }

    private static func memberMenuItems(_ participant: RenderedChannelParticipant, data: Value?, accountId: PeerId, beforeAction: @escaping () -> Void, openEditTag: @escaping (RenderedChannelParticipant) -> Void, removeMember: @escaping (PeerId) -> Void, openInfo: @escaping (PeerId) -> Void) -> [ContextMenuItem] {
        var items = [ContextMenuItem(L.chat.contextPeerOpenInfo, handler: { beforeAction(); openInfo(participant.peer.id) }, itemImage: "menu_open_profile")]
        guard case let .record(fields)? = data else { return items }
        if fields["isChannel"]?.isTruthy != true, fields["canManageRanks"]?.isTruthy == true || (participant.peer.id == accountId && fields["canEditOwnRank"]?.isTruthy == true) {
            items.insert(ContextMenuItem(L.channel.memberEditTag, handler: { beforeAction(); openEditTag(participant) }, itemImage: "menu_tag_rename"), at: 0)
        }
        if case let .member(id, _, adminInfo, _, _, _) = participant.participant, id != accountId,
           adminInfo.map({ fields["isCreator"]?.isTruthy == true || $0.promotedBy == accountId }) ?? (fields["canBanMembers"]?.isTruthy == true) {
            items.append(contentsOf: [ContextMenuItem.separator(), ContextMenuItem(L.confirm.delete, handler: { beforeAction(); removeMember(participant.peer.id) }, destructive: true, itemImage: "menu_delete")])
        }
        return items
    }
}
