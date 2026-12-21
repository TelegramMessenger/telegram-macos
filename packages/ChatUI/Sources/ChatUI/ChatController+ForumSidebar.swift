import LoomAppKit; import FoundationUtils
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import LocalAnimations
import InputDataUI
import TelegramContext
import TelegramUtils

extension ChatController {
    func chatSidebarKind(_ state: ChatPresentationInterfaceState) -> ChatSidebarKind? {
        let standardMode = switch mode {
        case .history, .thread: true
        default: false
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
                }, itemImage: isMuted ? MenuAnimation.menu_unmuted.rawValue : MenuAnimation.menu_mute.rawValue)
            case .newTopic:
                return ContextMenuItem(L.forumTopic.titleCreate, handler: { [weak self] in
                    guard let self, !self.context.isFrozen, self.context.bindings.rootNavigation().controller === self.page,
                          (self.chatInteraction.presentation.mainPeer as? TelegramChannel)?.hasPermission(.createTopics) == true else { return }
                    if self.genericView.forumSidebarOpen {
                        self.forumSidebarController?.handle("createTopic")
                    } else {
                        ChatUIHooks.shared.createForumTopic(peerId, self.context)
                    }
                }, itemImage: MenuAnimation.menu_edit.rawValue)
            case .addMembers:
                return ContextMenuItem(L.chat.controllerAddMembers, handler: { [weak self] in
                    guard let self else { return }
                    self.forumMemberSelectionDisposable.set(ChatUIHooks.shared.addForumMembers?(self.context, peerId))
                }, itemImage: MenuAnimation.menu_add_member.rawValue)
            case .markAllRead:
                return ContextMenuItem(L.chatList.contextMaskAsRead, handler: { [weak self] in
                    guard let self else { return }
                    _ = self.context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false).start()
                }, itemImage: MenuAnimation.menu_read.rawValue)
            }
        }
        return items
    }

    func openSavedDirectory() -> Bool {
        guard LoomSkinHost.presents("peerinfo.root"), let peerView = currentPeerView,
              let page = ForumSidebarSession<Context>.make(context: context, directory: true),
              let session = page.pageSession as? ForumSidebarSession<Context> else { return false }
        savedDirectory = session
        populate(session, chatInteraction.presentation, .savedMessages, peerView)
        return LoomSkinHost.present("peerinfo.root", controller: page, in: context.window)
    }

    func updateForumSidebar(_ value: ChatPresentationInterfaceState) {
        guard let peerView = currentPeerView else { forumSidebarController = nil; return }
        if let savedDirectory { populate(savedDirectory, value, .savedMessages, peerView) }
        guard let kind = chatSidebarKind(value),
              let page = forumSidebarController ?? ForumSidebarSession<Context>.make(context: context),
              let sidebar = page.pageSession as? ForumSidebarSession<Context> else { forumSidebarController = nil; return }
        forumSidebarController = page
        populate(sidebar, value, kind, peerView)
    }

    private func populate(_ sidebar: ForumSidebarSession<Context>, _ value: ChatPresentationInterfaceState, _ kind: ChatSidebarKind, _ peerView: PeerView) {
        var peers = peerView.peers.mapValues(EnginePeer.init)
        if let accountPeer = value.accountPeer { peers[accountPeer.id] = EnginePeer(accountPeer) }
        let parent = EngineRenderedPeer(peerId: value.chatLocation.peerId, peers: peers, associatedMedia: [:])
        let title = kind == .savedMessages ? L.peer.savedMessages : parent.chatOrMonoforumMainPeer?._asPeer().displayTitle ?? value.mainPeer?.displayTitle ?? ""
        sidebar.update(owner: self, items: value.monoforumTopics, selected: value.chatLocation.threadId, title: title, kind: kind, parent: parent)
    }

    func selectSidebarChat(threadId: Int64?, messageId: MessageId?) {
        guard context.bindings.rootNavigation().controller === self.page else { return }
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
            let controller = ChatController.makePage(context: context, chatLocation: location, mode: mode, focusTarget: messageId.map { ChatFocusTarget(messageId: $0, string: nil) })
            guard let chat = ChatController.binding(controller) else { return }
            chat.inheritedSidebarOpen = genericView.forumSidebarOpen && forumSidebarController?.isTrailingOverlay == false
            let navigation = context.bindings.rootNavigation()
            controller.navigationController = navigation
            controller.loadViewIfNeeded(navigation.bounds)
            sidebarFocusDisposable.set((controller.ready.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak navigation] _ in
                guard let self, let navigation, navigation.controller === self.page else { return }
                guard self.confirmDiscardRecordingIfNeeded(confirmed: { [weak self] in
                    self?.selectSidebarChat(threadId: threadId, messageId: messageId)
                }) else { return }
                chat.forumSidebarController = self.forumSidebarController
                chat.updateForumSidebar(chat.chatInteraction.presentation)
                if let page = self.page { navigation.removeImmediately(page, upNext: false) }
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
