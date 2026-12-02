import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import LocalAnimations
import Localization
import MessageUtils
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatController {
    func chatSidebarKind(_ state: ChatPresentationInterfaceState) -> ChatSidebarKind? {
        let standardMode: Bool
        switch mode {
        case .history, .thread:
            standardMode = true
        default:
            standardMode = false
        }
        let peer = state.mainPeer as? TelegramChannel
        let mainChannel = currentPeerView.flatMap(peerViewMonoforumMainPeer)
        return ChatSidebarKind.resolve(isStandardMode: standardMode, isSavedMessages: state.chatLocation.peerId == context.peerId && (mode == .history || mode.isSavedMessagesThread), isMonoforum: peer?.flags.contains(.isMonoforum) == true, canManageDirect: mainChannel?.groupAccess.canManageDirect == true, isGroupSidebar: peer?.flags.contains(.displayForumAsSidebar) == true, hasChats: state.monoforumState == .sidebar, isThread: state.chatLocation.threadId != nil)
    }

    func forumSidebarMenuItems() -> [ContextMenuItem] {
        let state = chatInteraction.presentation
        guard !context.isFrozen, let kind = chatSidebarKind(state), let peerView = currentPeerView,
              let channel = peerViewMainPeer(peerView) as? TelegramChannel else { return [] }
        let peerId = channel.id
        let isMuted = (peerView.notificationSettings as? TelegramPeerNotificationSettings)?.isRemovedFromTotalUnreadCount(default: state.mutedByDefault) == true
        let actions = ForumSidebarMenuPolicy.actions(kind: kind, canCreateTopics: channel.hasPermission(.createTopics), canInviteMembers: channel.hasPermission(.inviteMembers))
        let items = actions.map { action -> ContextMenuItem in
            switch action {
            case .mute:
                return ContextMenuItem(isMuted ? L.chatList.contextUnmute : L.chatList.contextMute, handler: { [weak self] in
                    guard let self else { return }
                    _ = self.context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: isMuted ? 0 : Int32.max).start()
                }, itemImage: isMuted ? MenuAnimation.menu_unmuted.value : MenuAnimation.menu_mute.value)
            case .newTopic:
                return ContextMenuItem(L.forumTopic.titleCreate, handler: { [weak self] in
                    guard let self, !self.context.isFrozen, self.context.bindings.rootNavigation().controller === self,
                          (self.chatInteraction.presentation.mainPeer as? TelegramChannel)?.hasPermission(.createTopics) == true else { return }
                    if self.genericView.forumSidebarOpen {
                        self.forumSidebarController?.performNewTopic()
                    } else {
                        ChatUIHooks.shared.createForumTopic(peerId, self.context)
                    }
                }, itemImage: MenuAnimation.menu_edit.value)
            case .addMembers:
                return ContextMenuItem(L.chat.controllerAddMembers, handler: { [weak self] in
                    guard let self else { return }
                    self.forumMemberSelectionDisposable.set(ChatUIHooks.shared.addForumMembers?(self.context, peerId))
                }, itemImage: MenuAnimation.menu_add_member.value)
            case .markAllRead:
                return ContextMenuItem(L.chatList.contextMaskAsRead, handler: { [weak self] in
                    guard let self else { return }
                    _ = self.context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false).start()
                }, itemImage: MenuAnimation.menu_read.value)
            }
        }
        return items
    }

    func updateForumSidebar(_ value: ChatPresentationInterfaceState) {
        let sidebarKind = chatSidebarKind(value)
        if let sidebarKind, let peerView = currentPeerView {
            let controller = forumSidebarController ?? ForumSidebarController(context: context)
            forumSidebarController = controller
            controller.onDismiss = { [weak self] in self?.genericView.setForumSidebarOpen(false) }
            controller.onNavigationChanged = { [weak self, weak controller] in
                guard let self else { return }
                ChatUIHooks.shared.updateForumSidebarPane?(self.context, self, controller, self.genericView.forumSidebarOpen)
            }
            controller.onSelect = { [weak self] threadId, messageId in
                self?.selectSidebarChat(threadId: threadId, messageId: messageId)
            }
            controller.onNewTopic = { [weak self] in
                guard let self, !self.context.isFrozen, self.context.bindings.rootNavigation().controller === self, let channel = self.chatInteraction.presentation.mainPeer as? TelegramChannel, channel.hasPermission(.createTopics) else { return }
                let peerId = channel.id
                ChatUIHooks.shared.createForumTopic(peerId, self.context)
            }
            var peers = peerView.peers.mapValues(EnginePeer.init)
            if let accountPeer = value.accountPeer { peers[accountPeer.id] = EnginePeer(accountPeer) }
            let parentPeer = EngineRenderedPeer(peerId: value.chatLocation.peerId, peers: peers, associatedMedia: [:])
            let title = sidebarKind == .savedMessages ? L.peer.savedMessages : parentPeer.chatOrMonoforumMainPeer?._asPeer().displayTitle ?? value.mainPeer?.displayTitle ?? ""
            controller.set(items: value.monoforumTopics.filter { $0.item != nil }, selectedThreadId: value.chatLocation.threadId, title: title, peerId: value.chatLocation.peerId, kind: sidebarKind, parentPeer: parentPeer)
        } else {
            forumSidebarController = nil
        }
    }

    func selectSidebarChat(threadId: Int64?, messageId: MessageId?) {
        guard context.bindings.rootNavigation().controller === self else { return }
        sidebarFocusDisposable.set(nil)
        if chatLocation.threadId == threadId {
            if let messageId {
                chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
            }
            return
        }
        if chatLocation.peerId == context.peerId {
            let location: ChatLocation
            let mode: ChatMode
            if let threadId {
                location = .makeSaved(context.peerId, threadId: threadId, isMonoforum: false)
                mode = .thread(mode: .savedMessages(origin: makeThreadIdMessageId(peerId: context.peerId, threadId: threadId)))
            } else {
                location = .peer(context.peerId)
                mode = .history
            }
            let controller = ChatController(context: context, chatLocation: location, mode: mode, focusTarget: messageId.map { ChatFocusTarget(messageId: $0, string: nil) })
            controller.inheritedSidebarOpen = genericView.forumSidebarOpen && forumSidebarController?.isCompactOverlay == false
            let navigation = context.bindings.rootNavigation()
            controller.navigationController = navigation
            controller.loadViewIfNeeded(navigation.bounds)
            sidebarFocusDisposable.set((controller.ready.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak navigation] _ in
                guard let self, let navigation, navigation.controller === self else { return }
                guard self.confirmDiscardRecordingIfNeeded(confirmed: { [weak self] in
                    self?.selectSidebarChat(threadId: threadId, messageId: messageId)
                }) else { return }
                controller.forumSidebarController = self.forumSidebarController
                controller.updateForumSidebar(controller.chatInteraction.presentation)
                navigation.removeImmediately(self, upNext: false)
                navigation.push(controller, false, style: ViewControllerStyle.none)
            }))
        } else {
            if let messageId {
                sidebarFocusDisposable.set((chatLocationValue |> filter { $0.threadId == threadId } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
                    self?.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                }))
            }
            chatInteraction.updateChatLocationThread(threadId)
        }
    }

}
