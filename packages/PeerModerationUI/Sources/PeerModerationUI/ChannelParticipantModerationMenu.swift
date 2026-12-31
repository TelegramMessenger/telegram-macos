import Foundation
import LoomApp; import LoomUI
import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import ModerationRules

func moderationRole(_ participant: ChannelParticipant, accountPeerId: EnginePeer.Id) -> ModerationParticipantRole {
    switch participant {
    case .creator: .creator
    case let .member(_, _, admin?, _, _, _): .administrator(canEdit: admin.canBeEditedByAccountPeer, promotedByAccount: admin.promotedBy == accountPeerId)
    case .member: .member
    }
}

final class ChannelParticipantModerationMenu {
    let authorizedParticipant: Signal<ChannelParticipant?, NoError>
    private let mayOffer: (TelegramChannel, ChannelParticipant?) -> Bool
    private let disposable = MetaDisposable()
    private(set) var isAuthorized = false

    init(accountPeerId: EnginePeer.Id, member: EnginePeer, participant: Signal<(TelegramChannel?, ChannelParticipant?), NoError>, promoting: Bool = false) {
        let isUser = if case .user = member { true } else { false }
        let mayOffer = { (channel: TelegramChannel, participant: ChannelParticipant?) -> Bool in
            if promoting {
                guard let participant else { return channel.hasPermission(.addAdmins) && member.id != accountPeerId }
                return participant.peerId == member.id && ModerationEligibility.mayPromote(moderationRole(participant, accountPeerId: accountPeerId), canAddAdmins: channel.hasPermission(.addAdmins), isSelf: member.id == accountPeerId, accountIsCreator: channel.flags.contains(.isCreator))
            }
            let eligibility = ModerationEligibility(isChannel: channel.isChannel, canBanMembers: channel.hasPermission(.banMembers), isSelf: member.id == accountPeerId, isUserOrBot: isUser)
            guard let participant else { return eligibility.mayOffer }
            return participant.peerId == member.id && eligibility.mayModerate(moderationRole(participant, accountPeerId: accountPeerId), accountIsCreator: channel.flags.contains(.isCreator))
        }
        self.mayOffer = mayOffer
        self.authorizedParticipant = participant
        |> map { channel, participant -> ChannelParticipant? in
            channel.flatMap { mayOffer($0, participant) ? participant : nil }
        }
        |> then(.single(nil))
        |> take(1)
        |> timeout(10.0, queue: .mainQueue(), alternate: .single(nil))
        |> deliverOnMainQueue
    }

    func items(channel: TelegramChannel, participant: ChannelParticipant?, restrict: @escaping () -> Void, ban: @escaping () -> Void) -> [ContextMenuItem] {
        guard mayOffer(channel, participant) else {
            return []
        }
        let restrict = ChannelParticipantModerationMenuItem(L.chat.contextRestrict, authorization: self, handler: restrict, itemImage: "menu_restrict")
        let ban = ChannelParticipantModerationMenuItem(L.chat.contextBan, authorization: self, handler: ban, destructive: true, itemImage: "menu_ban")
        return authorize([restrict, ban])
    }

    func promoteItems(channel: TelegramChannel, promote: @escaping () -> Void) -> [ContextMenuItem] {
        guard mayOffer(channel, nil) else {
            return []
        }
        return authorize([ChannelParticipantModerationMenuItem(L.channel.memberPromote, authorization: self, handler: promote, itemImage: "menu_promote")])
    }

    private func authorize(_ items: [ChannelParticipantModerationMenuItem]) -> [ContextMenuItem] {
        let weakItems = items.map { item in { [weak item] in item } }
        disposable.set(authorizedParticipant.start(next: { [weak self] participant in
            let isAuthorized = participant != nil
            self?.isAuthorized = isAuthorized
            weakItems.forEach { $0()?.updateAuthorization(isAuthorized) }
        }))
        return items
    }

    deinit {
        disposable.dispose()
    }
}

private final class ChannelParticipantModerationMenuItem: ContextMenuItem {
    private let authorization: ChannelParticipantModerationMenu
    private var isAuthorized: Bool?

    init(_ title: String, authorization: ChannelParticipantModerationMenu, handler: @escaping () -> Void, destructive: Bool = false, itemImage: String?) {
        self.authorization = authorization
        super.init(title, handler: { [weak authorization] in
            guard authorization?.isAuthorized == true else { return }
            handler()
        }, destructive: destructive, itemImage: itemImage)
        self.isEnabled = false
    }

    override func didAttachToMenu() {
        if isAuthorized == false {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isAuthorized == false else { return }
                self.removeFromMenu(self)
            }
        }
    }

    func updateAuthorization(_ isAuthorized: Bool) {
        self.isAuthorized = isAuthorized
        self.isEnabled = isAuthorized
        if !isAuthorized {
            removeFromMenu(self)
        }
    }

    private func removeFromMenu(_ item: ContextMenuItem) {
        guard let menu = item.owningMenu else { return }
        var items: [ContextMenuItem] = []
        for current in menu.items where current !== item {
            if current.isSeparatorItem, items.last == nil || items.last?.isSeparatorItem == true {
                continue
            }
            items.append(current)
        }
        if items.last?.isSeparatorItem == true {
            items.removeLast()
        }
        menu.items = items
        if items.isEmpty, let parent = menu.parentItem {
            removeFromMenu(parent)
        }
    }
}

private func channelParticipantHasBannedRights(_ participant: ChannelParticipant?, rights: TelegramChatBannedRights) -> Bool {
    guard case let .member(_, _, _, banInfo, _, _)? = participant else {
        return false
    }
    return ModerationRightsVerification.matches(
        expectedFlags: rights.flags,
        expectedUntilDate: rights.untilDate,
        received: banInfo.map { (flags: $0.rights.flags, untilDate: $0.rights.untilDate) },
        ignoredFlags: [.banSendMedia, TelegramChatBannedRightsFlags(rawValue: 1 << 1)],
        readMessagesFlag: .banReadMessages
    )
}

private enum ChannelParticipantModerationResult {
    case unauthorized
    case verified
    case unverified
}

func channelParticipantPromoteMenuItems(context: any AccountContextProtocol, channel: TelegramChannel, member: EnginePeer) -> [ContextMenuItem] {
    let peerId = channel.id
    let participant: Signal<(TelegramChannel?, ChannelParticipant?), NoError> = context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: member.id)
    |> map { (channel, $0) }
    let menu = ChannelParticipantModerationMenu(accountPeerId: context.peerId, member: member, participant: participant, promoting: true)
    let authorizedParticipant = menu.authorizedParticipant
    return menu.promoteItems(channel: channel, promote: {
        _ = authorizedParticipant.startStandalone(next: { participant in
            guard let participant else {
                LoomAppUI.info(L.unscoped.unknownError, for: context.hostWindow)
                return
            }
            if let controller = LoomScreens.modal("channel.admin", context: context, native: [
                "peerId": peerId,
                "adminId": member.id,
                "initialParticipant": participant,
            ]) {
                LoomScreens.present(controller, for: context.window)
            }
        })
    })
}

public func channelParticipantModerationMenuItems(context: any AccountContextProtocol, channel: TelegramChannel, member: EnginePeer, participant: ChannelParticipant? = nil) -> [ContextMenuItem] {
    let peerId = channel.id
    let currentParticipant = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> mapToSignal { peer -> Signal<(TelegramChannel?, ChannelParticipant?), NoError> in
        guard let channel = peer?._asPeer() as? TelegramChannel, !channel.isChannel, channel.hasPermission(.banMembers) else {
            return .single((nil, nil))
        }
        return context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: member.id)
        |> map { (channel, $0) }
    }
    let moderationMenu = ChannelParticipantModerationMenu(accountPeerId: context.peerId, member: member, participant: currentParticipant)
    let authorizedParticipant = moderationMenu.authorizedParticipant

    let updateRights: (TelegramChatBannedRights) -> Void = { rights in
        let update = authorizedParticipant |> mapToSignal { participant -> Signal<ChannelParticipantModerationResult, NoError> in
            guard participant != nil else {
                return .single(.unauthorized)
            }
            return Signal { subscriber in
                let update = context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peerId, memberId: member.id, bannedRights: rights)
                |> then(.single(()))
                |> map { _ -> Bool in true } |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
                |> mapToSignal { accepted -> Signal<ChannelParticipantModerationResult, NoError> in
                    guard accepted else { return .single(.unauthorized) }
                    return context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: member.id)
                    |> take(1)
                    |> timeout(10.0, queue: .mainQueue(), alternate: .single(nil))
                    |> map { participant -> ChannelParticipantModerationResult in
                        return channelParticipantHasBannedRights(participant, rights: rights) ? .verified : .unverified
                    }
                }
                _ = update.startStandalone(next: subscriber.putNext, completed: subscriber.putCompletion)
                return EmptyDisposable
            }
        }
        |> deliverOnMainQueue

        _ = pendingToast(update, for: context.hostWindow).startStandalone(next: { result in
            switch result {
            case .verified:
                LoomAppUI.success(for: context.hostWindow, seconds: 3.0)
            case .unauthorized:
                LoomAppUI.info(L.unscoped.unknownError, for: context.hostWindow)
            case .unverified:
                LoomAppUI.info(L.channelParticipant.controllerPermissionsUnverified, for: context.hostWindow)
            }
        })
    }

    return moderationMenu.items(channel: channel, participant: participant, restrict: {
        _ = pendingToast(authorizedParticipant, for: context.hostWindow).startStandalone(next: { participant in
            guard let participant = participant else {
                LoomAppUI.info(L.unscoped.unknownError, for: context.hostWindow)
                return
            }
            LoomScreens.present("peer.restricted", context: context, native: [
                "peerId": peerId,
                "memberId": member.id,
                "initialParticipant": participant,
                "updated": updateRights,
            ])
        })
    }, ban: {
        updateRights(TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max))
    })
}
