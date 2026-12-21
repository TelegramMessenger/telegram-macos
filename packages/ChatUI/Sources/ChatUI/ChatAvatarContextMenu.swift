import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InputView
import InputDataUI
import LoomCore
import InputTextView
import ChatModeTypes
import TelegramContext
import TelegramTheme
import TelegramUtils

final class ChatAvatarMenuBinding {
    private var menuBinding = UUID()
    private var menuContext: ChatAvatarContextMenu.MenuContext?
    private var isMenuContextCurrent: () -> Bool = { false }

    func update(_ factory: (() -> LoomMenuHost?)?, context: ChatAvatarContextMenu.MenuContext? = nil, isCurrent: @escaping () -> Bool = { true }) -> (() -> LoomMenuHost?)? {
        if factory == nil || context == nil || menuContext != context {
            menuBinding = UUID()
        }
        menuContext = context
        isMenuContextCurrent = isCurrent
        let binding = menuBinding
        guard let factory else { return nil }
        return { [weak self] in
            guard let self, self.menuBinding == binding, self.isMenuContextCurrent(), let menu = factory() else { return nil }
            func guardActions(_ menu: LoomMenuHost) {
                for item in menu.items {
                    if let action = item.handler {
                        item.handler = { [weak self] in
                            guard let self, self.menuBinding == binding, self.isMenuContextCurrent() else { return }
                            action()
                        }
                    }
                    if let submenu = item.documentSubmenu {
                        guardActions(submenu)
                    }
                }
            }
            guardActions(menu)
            return menu
        }
    }
}

enum ChatAvatarContextMenu {
    struct ChatPeerMenuContext: Equatable {
        let id: PeerId
        let isGroup: Bool
        let isChannel: Bool
        let isMonoforum: Bool
        let participationStatus: TelegramChannelParticipationStatus?
        let isCreator: Bool
        let canBanMembers: Bool
        let canAddAdmins: Bool
        let canManageRanks: Bool

        init(_ peer: Peer) {
            let channel = peer as? TelegramChannel
            self.id = peer.id
            self.isGroup = peer.isGroup || peer.isSupergroup
            self.isChannel = peer.isChannel
            self.isMonoforum = peer.isMonoForum
            self.participationStatus = channel?.participationStatus
            self.isCreator = channel?.flags.contains(.isCreator) == true
            self.canBanMembers = channel?.hasPermission(.banMembers) == true
            self.canAddAdmins = channel?.hasPermission(.addAdmins) == true
            self.canManageRanks = channel?.hasPermission(.manageRanks) == true
        }
    }

    struct MenuContext: Equatable {
        let account: ObjectIdentifier
        let interaction: ObjectIdentifier
        let chatPeerId: PeerId
        let threadId: Int64?
        let mode: ChatMode
        let rowId: AnyHashable
        let messageId: MessageId?
        let peer: Peer
        let chatPeer: ChatPeerMenuContext?
        let hasStories: Bool

        static func == (lhs: MenuContext, rhs: MenuContext) -> Bool {
            return lhs.account == rhs.account && lhs.interaction == rhs.interaction
                && lhs.chatPeerId == rhs.chatPeerId && lhs.threadId == rhs.threadId && lhs.mode == rhs.mode
                && lhs.rowId == rhs.rowId && lhs.messageId == rhs.messageId
                && lhs.peer.isEqual(rhs.peer) && lhs.chatPeer == rhs.chatPeer && lhs.hasStories == rhs.hasStories
        }
    }

    static func menuContext(_ item: any ChatFloatingAvatarRow, peer: Peer) -> MenuContext {
        let interaction = item.chatInteraction
        return MenuContext(account: ObjectIdentifier(interaction.interactionContext.account), interaction: ObjectIdentifier(interaction), chatPeerId: interaction.peerId, threadId: interaction.chatLocation.threadId, mode: interaction.mode, rowId: item.stableId, messageId: item.message?.id, peer: peer, chatPeer: interaction.peer.map(ChatPeerMenuContext.init), hasStories: item.entry.additionalData.authorStoryStats != nil)
    }

    static func photoContextMenu(_ item: any ChatFloatingAvatarRow, peer: Peer, setOpenProgress: @escaping (Signal<Never, NoError>) -> Void) -> () -> LoomMenuHost? {
        let chatInteraction = item.chatInteraction
        let authorStoryStats = item.entry.additionalData.authorStoryStats
        return { [weak chatInteraction] in
            let chatPeer = chatInteraction?.peer
            let mode = chatInteraction?.mode
            let isLog = chatInteraction?.isLogInteraction == true
            var facts: [String: Value] = [
                "hasStories": .bool(authorStoryStats != nil),
                "hasMessage": .bool(item.message?.id != nil),
                "peerIsChannel": .bool(peer.isChannel),
                "peerHasUsername": .bool(peer.addressName != nil),
                "chatIsGroup": .bool(chatPeer?.isGroup == true),
                "chatIsSupergroup": .bool(chatPeer?.isSupergroup == true),
                "chatMonoForum": .bool(chatPeer?.isMonoForum == true),
                "log": .bool(isLog),
                "historyMode": .bool(mode.map { $0 == .history || $0.isThreadMode || $0.isTopicMode } ?? false),
                "admin": .null,
            ]
            var actions: [String: () -> Void] = [
                "openInfo": {
                    chatInteraction?.openInfoFromMessage(peer.id, false, nil, nil, message: item.message)
                },
                "sendMessage": {
                    chatInteraction?.openInfoFromMessage(peer.id, true, nil, nil, message: item.message)
                },
                "mention": {
                    let text: Updated_ChatTextInputState
                    if let addressName = peer.addressName {
                        text = Updated_ChatTextInputState(string: "@\(addressName) ")
                    } else {
                        let title = peer.compactDisplayTitle
                        let mention: [ChatTextInputAttribute] = peer.isUser ? [.uid(0 ..< title.utf16.count, peer.id.id._internalGetInt64Value())] : []
                        text = Updated_ChatTextInputState(string: title + " ", attributes: mention)
                    }
                    _ = chatInteraction?.appendText(text)
                },
                "search": {
                    chatInteraction?.searchPeerMessages(peer)
                },
            ]
            if let messageId = item.message?.id {
                actions["openStory"] = {
                    chatInteraction?.openChatPeerStories(messageId, peer.id, { signal in
                        setOpenProgress(signal)
                    })
                }
            }
            var custom: [String: () -> [ContextMenuItem]] = [:]
            if let channel = chatPeer as? TelegramChannel, let context = chatInteraction?.interactionContext, peer.id != context.peerId {
                facts["admin"] = .record([
                    "broadcast": .bool(channel.isChannel),
                    "isSelf": .bool(peer.id == context.peerId),
                    "canEditRank": .bool(channel.hasPermission(.editRank)),
                    "canManageRanks": .bool(channel.hasPermission(.manageRanks)),
                    "canBan": .bool(channel.hasPermission(.banMembers)),
                    "canAddAdmins": .bool(channel.hasPermission(.addAdmins)),
                ])
                let authorId = peer.id
                let peerId = channel.id

                let fetchParticipant = context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: authorId)
                    |> mapToSignal { participant -> Signal<RenderedChannelParticipant?, NoError> in
                        guard let participant = participant else { return .single(nil) }
                        return context.engine.loadedChatPeer(authorId) |> map { peer in
                            return RenderedChannelParticipant(participant: participant, peer: .init(peer))
                        }
                    }
                    |> take(1)
                    |> deliverOnMainQueue

                actions["editTag"] = {
                    _ = fetchParticipant.start(next: { rendered in
                        if let rendered {
                            ChatHistoryUIHooks.shared.showChannelParticipant(context, peerId, rendered, nil, .automatic)
                        }
                    })
                }
                custom["moderation"] = {
                    ChatHistoryUIHooks.shared.participantModerationMenuItems(context, channel, peer, nil)
                }
                actions["restrict"] = {
                    _ = fetchParticipant.start(next: { rendered in
                        let updated: (TelegramChatBannedRights) -> Void = { updatedRights in
                            _ = context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peerId, memberId: authorId, bannedRights: updatedRights).start()
                        }
                        if let rendered = rendered, let controller = LoomScreens.modal("peer.restricted", context: context, native: [
                            "peerId": peerId,
                            "memberId": authorId,
                            "initialParticipant": rendered.participant,
                            "updated": updated,
                        ]) {
                            LoomScreens.present(controller, for: context.window)
                        }
                    })
                }
                actions["promote"] = {
                    _ = fetchParticipant.start(next: { rendered in
                        if let rendered = rendered {
                            if let controller = LoomScreens.modal("channel.admin", context: context, native: [
                                "peerId": peerId,
                                "adminId": authorId,
                                "initialParticipant": rendered.participant,
                            ]) {
                                LoomScreens.present(controller, for: context.window)
                            }
                        }
                    })
                }
            }
            let items = LoomMenuHost.items("chat.avatar.menu", bundle: .module, data: .record(LoomRecord(facts)), custom: { fields in
                custom[fields["custom"]?.text ?? ""]?() ?? []
            }, pick: { id in
                actions[id.text]?()
            })
            return LoomMenuHost.menu(items)
        }
    }
}
