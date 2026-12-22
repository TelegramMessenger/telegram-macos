import LoomUI; import FoundationUtils
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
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

    func openSavedDirectory() -> Bool {
        guard LoomSkinHost.presents("peerinfo.root"), let peerView = currentPeerView,
              let page = LoomScreens.controller("forum.sidebar", context: context, state: ["directory": true]) as? LoomScreenController,
              let session = page.pageSession as? ForumSidebarSession<Context> else { return false }
        savedDirectory = session
        populate(session, chatInteraction.presentation, .savedMessages, peerView)
        return LoomSkinHost.present("peerinfo.root", controller: page, in: context.window)
    }

    func updateForumSidebar(_ value: ChatPresentationInterfaceState) {
        guard let peerView = currentPeerView else { forumSidebarController = nil; return }
        if let savedDirectory { populate(savedDirectory, value, .savedMessages, peerView) }
        guard let kind = chatSidebarKind(value),
              let page = forumSidebarController ?? (LoomScreens.controller("forum.sidebar", context: context) as? LoomScreenController),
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
        cancel(.sidebarFocus)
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
            let controller = LoomScreens.controller("chat.screen", context: context, native: ["location": location, "mode": mode, "focus": messageId.map { ChatFocusTarget(messageId: $0, string: nil) } as Any]) as! LoomScreenController
            guard let chat = ChatController.binding(controller) else { return }
            chat.inheritedSidebarOpen = genericView.forumSidebarOpen && forumSidebarController?.isTrailingOverlay == false
            let navigation = context.bindings.rootNavigation()
            controller.navigationController = navigation
            controller.loadViewIfNeeded(navigation.bounds)
            run(.sidebarFocus, (controller.ready.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak navigation] _ in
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
                run(.sidebarFocus, (chatLocationValue |> filter { $0.threadId == threadId } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
                    self?.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                }))
            }
            chatInteraction.updateChatLocationThread(threadId)
        }
    }

}
