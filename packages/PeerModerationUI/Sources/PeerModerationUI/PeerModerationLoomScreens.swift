import AppAnalytics
import Foundation
import HostedRows
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import LoomUI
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
        HostedRowItem(NSSize(width: width + 40, height: 0), stableId: UInt32.random(in: .min ... .max))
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
    public static func validateDemotableParticipant(context: any AccountContextProtocol, participant: RenderedChannelParticipant?) -> Signal<Bool, NoError> {
        if let participant {
            let canDemote: Bool
            if case let .member(_, _, adminInfo, _, _, _) = participant.participant {
                canDemote = adminInfo.map { $0.canBeEditedByAccountPeer || $0.promotedBy == context.account.peerId } ?? true
            } else {
                canDemote = false
            }
            if !canDemote {
                LoomAppUI.info(L.channel.blacklistDemoteAdminError, for: context.hostWindow)
                return .single(false)
            }
        }
        return .single(true)
    }
}

final class PeerMembersSession: LoomBoundLibrary {
    private let peerId: PeerId

    init?(_ arguments: LoomScreenArguments) {
        guard let peerId = arguments.peer() else { return nil }
        self.peerId = peerId
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            guard let self, let screen = call.ownerScreen, let context = screen.account as? any AccountContextProtocol else { return call.reply(.null) }
            self.handle(command, args, call, screen: screen, context: context)
        }
    }

    private func handle(_ command: String, _ args: [Value], _ call: LoomCall, screen: LoomScreenController, context: any AccountContextProtocol) {
        let peerId = self.peerId
        let openInfo: (PeerId) -> Void = { [weak screen] id in
            if let nav = screen?.navigationController { AppActions.perform(.peerModerationPushPeerInfo, context, (nav, id)) }
        }
        let openEditTag: (RenderedChannelParticipant) -> Void = { participant in
            LoomScreens.present("channel.participant", context: context, native: ["peerId": peerId, "participant": participant])
        }
        switch command {
        case "pick":
            call.waiveTimeout()
            var picked = false
            let d = (PeerModerationHooks.shared.selectAddMembers(context, L.channelMembers.selectTitle) |> take(1) |> deliverOnMainQueue).start(next: { ids in
                picked = true
                call.reply(.list(ids.map { .string(String($0.toInt64())) }))
            }, completed: { if !picked { call.reply(.null) } })
            call.onCancel { d.dispose() }
            return
        case "editTag":
            if let raw = args.first?.asString.flatMap(Int64.init), let box: Atomic<[PeerId: RenderedChannelParticipant]> = screen.hostObject("peers.channelMembers.map"),
               let participant = box.with({ $0[PeerId(raw)] }) { openEditTag(participant) }
        case "search":
            let manager = context.peerChannelMemberCategoriesContextsManager
            let data = screen.loomView?.runtime.value(of: "data")
            _ = (PeerModerationHooks.shared.selectSearchChannelMember(context, peerId, manager, L.selectPeers.titleSearchMembers, { [self] peer, closeSearch, participant in
                guard let participant else {
                    return .single([ContextMenuItem(L.chat.contextPeerOpenInfo, handler: { closeSearch(); openInfo(peer.id) }, itemImage: "menu_open_profile")])
                }
                return .single(memberMenuItems(participant, data: data, accountId: context.peerId, beforeAction: closeSearch, openEditTag: openEditTag, removeMember: { memberId in
                    _ = manager.updateMemberBannedRights(peerId: peerId, memberId: memberId, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)).startStandalone()
                }, openInfo: openInfo))
            }) |> deliverOnMainQueue).start(next: { if let id = $0 { openInfo(id) } })
        default: break
        }
        call.reply(.null)
    }

    private func memberMenuItems(_ participant: RenderedChannelParticipant, data: Value?, accountId: PeerId, beforeAction: @escaping () -> Void, openEditTag: @escaping (RenderedChannelParticipant) -> Void, removeMember: @escaping (PeerId) -> Void, openInfo: @escaping (PeerId) -> Void) -> [ContextMenuItem] {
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

final class RestrictedMember: LoomBoundLibrary {
    private let participant: ChannelParticipant?
    private let updated: ((TelegramChatBannedRights) -> Void)?
    private let origin: AnalyticsContext

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let memberId = arguments.peer("memberId") else { return nil }
        participant = arguments.native("initialParticipant")
        updated = arguments.native("updated")
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
            .restricting(peerId: memberId)
            .restricting(peerId: participant?.peerId ?? memberId)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["reference"] = .int(Int(Date().timeIntervalSince1970))
        guard let participant else { return }
        if case .member = participant { screen.state["participant"] = "member" } else { screen.state["participant"] = "creator" }
        guard let ban = participant.banInfo else { return }
        screen.state.merge(["banFlags": .int(Int(ban.rights.flags.rawValue)), "banUntil": .int(Int(ban.rights.untilDate)),
                            "bannedBy": ban.restrictedBy.loomValue, "bannedAt": .int(Int(ban.timestamp))]) { $1 }
    }

    func attach(_ screen: LoomScreenController) {
        screen.analyticsContext = origin
        screen.hostModal?.analyticsContext = origin
    }

    func finish(_ result: Value) {
        guard case let .record(fields) = result, let flags = fields["flags"]?.asInt.flatMap(Int32.init(exactly:)),
              let until = fields["until"]?.asInt.flatMap(Int32.init(exactly:)) else { return }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        updated?(TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: flags), untilDate: until))
    }
}
