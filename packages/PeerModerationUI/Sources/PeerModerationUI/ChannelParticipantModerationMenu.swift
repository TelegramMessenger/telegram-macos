import Foundation
import LoomCore
import LoomUI
import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import ModerationRules

private func moderationEligibility(channel: TelegramChannel, accountPeerId: PeerId, member: Peer) -> ModerationEligibility {
    ModerationEligibility(isChannel: channel.isChannel, canBanMembers: channel.hasPermission(.banMembers), isSelf: member.id == accountPeerId, isUserOrBot: member.isUser || member.isBot)
}

private func canModerateChannelParticipant(channel: TelegramChannel, accountPeerId: PeerId, member: Peer, participant: ChannelParticipant?) -> Bool {
    let eligibility = moderationEligibility(channel: channel, accountPeerId: accountPeerId, member: member)
    guard eligibility.mayOffer, let participant, participant.peerId == member.id else { return false }
    let role: ModerationParticipantRole
    switch participant {
    case .creator:
        role = .creator
    case let .member(_, _, adminInfo, _, _, _):
        if let adminInfo {
            role = .administrator(canEdit: adminInfo.canBeEditedByAccountPeer, promotedByAccount: adminInfo.promotedBy == accountPeerId)
        } else {
            role = .member
        }
    }
    return eligibility.mayModerate(role, accountIsCreator: channel.flags.contains(.isCreator))
}

final class ChannelParticipantModerationMenu {
    let authorizedParticipant: Signal<ChannelParticipant?, NoError>
    private let accountPeerId: PeerId
    private let member: Peer
    private let disposable = MetaDisposable()
    private(set) var isAuthorized = false

    init(accountPeerId: PeerId, member: Peer, participant: Signal<(TelegramChannel?, ChannelParticipant?), NoError>) {
        self.accountPeerId = accountPeerId
        self.member = member
        self.authorizedParticipant = participant
        |> map { channel, participant -> ChannelParticipant? in
            guard let channel, canModerateChannelParticipant(channel: channel, accountPeerId: accountPeerId, member: member, participant: participant) else {
                return nil
            }
            return participant
        }
        |> then(.single(nil))
        |> take(1)
        |> timeout(10.0, queue: .mainQueue(), alternate: .single(nil))
        |> deliverOnMainQueue
    }

    func items(channel: TelegramChannel, participant: ChannelParticipant?, restrict: @escaping () -> Void, ban: @escaping () -> Void) -> [ContextMenuItem] {
        guard moderationEligibility(channel: channel, accountPeerId: accountPeerId, member: member).mayOffer else {
            return []
        }
        if let participant, !canModerateChannelParticipant(channel: channel, accountPeerId: accountPeerId, member: member, participant: participant) {
            return []
        }
        let restrict = ChannelParticipantModerationMenuItem(L.chat.contextRestrict, authorization: self, handler: restrict, itemImage: "menu_restrict")
        let ban = ChannelParticipantModerationMenuItem(L.chat.contextBan, authorization: self, handler: ban, destructive: true, itemImage: "menu_ban")
        disposable.set(authorizedParticipant.start(next: { [weak self, weak restrict, weak ban] participant in
            let isAuthorized = participant != nil
            self?.isAuthorized = isAuthorized
            restrict?.updateAuthorization(isAuthorized)
            ban?.updateAuthorization(isAuthorized)
        }))
        return [restrict, ban]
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

public func channelParticipantModerationMenuItems(context: any AccountContextProtocol, channel: TelegramChannel, member: Peer, participant: ChannelParticipant? = nil) -> [ContextMenuItem] {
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
                |> mapToSignal { _ in
                    return context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: member.id)
                    |> take(1)
                    |> timeout(10.0, queue: .mainQueue(), alternate: .single(nil))
                    |> map { participant -> ChannelParticipantModerationResult in
                        return channelParticipantHasBannedRights(participant, rights: rights) ? .verified : .unverified
                    }
                }
                _ = update.startStandalone(next: { success in
                    subscriber.putNext(success)
                }, completed: {
                    subscriber.putCompletion()
                })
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
