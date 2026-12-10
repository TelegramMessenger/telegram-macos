import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import BasicAlerts
import InputDataUI

private func canModerateChannelParticipant(channel: TelegramChannel, accountPeerId: PeerId, member: Peer, participant: ChannelParticipant?) -> Bool {
    guard !channel.isChannel, channel.hasPermission(.banMembers), member.id != accountPeerId, member.isUser || member.isBot,
          let participant = participant, participant.peerId == member.id else {
        return false
    }
    switch participant {
    case .creator:
        return false
    case let .member(_, _, adminInfo, _, _, _):
        if let adminInfo = adminInfo {
            return channel.flags.contains(.isCreator) || adminInfo.canBeEditedByAccountPeer || adminInfo.promotedBy == accountPeerId
        }
        return true
    }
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
        guard !channel.isChannel, channel.hasPermission(.banMembers), member.id != accountPeerId, member.isUser || member.isBot else {
            return []
        }
        if let participant, !canModerateChannelParticipant(channel: channel, accountPeerId: accountPeerId, member: member, participant: participant) {
            return []
        }
        let restrict = ChannelParticipantModerationMenuItem(L.chat.contextRestrict, authorization: self, handler: restrict, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_restrict"))
        let ban = ChannelParticipantModerationMenuItem(L.chat.contextBan, authorization: self, handler: ban, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_ban"))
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

private final class ChannelParticipantModerationMenuItem: ContextMenuItem, NSMenuItemValidation {
    private let authorization: ChannelParticipantModerationMenu
    private var isAuthorized: Bool?

    init(_ title: String, authorization: ChannelParticipantModerationMenu, handler: @escaping () -> Void, itemMode: AppMenu.ItemMode = .normal, itemImage: ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)?) {
        self.authorization = authorization
        super.init(title, handler: { [weak authorization] in
            guard authorization?.isAuthorized == true else { return }
            handler()
        }, itemMode: itemMode, itemImage: itemImage)
        self.isEnabled = false
    }

    required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var menu: NSMenu? {
        didSet {
            if menu != nil, isAuthorized == false {
                DispatchQueue.main.async { [weak self] in
                    if let self {
                        self.removeFromMenu(self)
                    }
                }
            }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        return authorization.isAuthorized
    }

    func updateAuthorization(_ isAuthorized: Bool) {
        self.isAuthorized = isAuthorized
        self.isEnabled = isAuthorized
        self.redraw?()
        if !isAuthorized {
            removeFromMenu(self)
        }
    }

    private func removeFromMenu(_ item: NSMenuItem) {
        guard let menu = item.menu as? ContextMenu else { return }
        var items: [NSMenuItem] = []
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
        if items.isEmpty, let parent = menu.supermenu?.items.first(where: { $0.submenu === menu }) {
            removeFromMenu(parent)
        }
    }
}

private func channelParticipantHasBannedRights(_ participant: ChannelParticipant?, rights: TelegramChatBannedRights) -> Bool {
    guard case let .member(_, _, _, banInfo, _, _)? = participant else {
        return false
    }
    var expectedFlags = rights.flags
    expectedFlags.remove(.banSendMedia)
    expectedFlags.remove(TelegramChatBannedRightsFlags(rawValue: 1 << 1))
    guard let banInfo = banInfo else {
        return expectedFlags.isEmpty
    }
    let expectedUntilDate = rights.untilDate == 0 ? Int32.max : rights.untilDate
    let actualUntilDate = banInfo.rights.untilDate == 0 ? Int32.max : banInfo.rights.untilDate
    if rights.flags.contains(.banReadMessages) {
        return banInfo.rights.flags.contains(.banReadMessages) && actualUntilDate == expectedUntilDate
    }
    return banInfo.rights.flags == expectedFlags && (expectedFlags.isEmpty || actualUntilDate == expectedUntilDate)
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

        _ = showModalProgress(signal: update, for: context.window).startStandalone(next: { result in
            switch result {
            case .verified:
                _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 3.0).startStandalone()
            case .unauthorized:
                alert(for: context.window, info: L.unscoped.unknownError)
            case .unverified:
                alert(for: context.window, info: L.channelParticipant.controllerPermissionsUnverified)
            }
        })
    }

    return moderationMenu.items(channel: channel, participant: participant, restrict: {
        _ = showModalProgress(signal: authorizedParticipant, for: context.window).startStandalone(next: { participant in
            guard let participant = participant else {
                alert(for: context.window, info: L.unscoped.unknownError)
                return
            }
            if let controller = LoomScreens.modal("peer.restricted", context: context, native: [
                "peerId": peerId,
                "memberId": member.id,
                "initialParticipant": participant,
                "updated": updateRights,
            ]) {
                showModal(with: controller, for: context.window)
            }
        })
    }, ban: {
        updateRights(TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max))
    })
}
