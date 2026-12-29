import ChatCore
import ChatHistoryModel
import ChatListUI
import ChatMessageContent
import ChatModeTypes
import ChatUI
import FeatureScreensUI
import Foundation
import InputDataUI
import LockdownDialogs
import LoomUI
import LoomStore
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public protocol AppAccountContext: AccountContextProtocol, DiceCacheContextProviding, LoomUIContextProviding, SidebarUIEnvironment, FolderSharingUIEnvironment, LoomAppDataAccountProviding {
    var loomStore: LoomStore { get }
    var layout: SplitViewState { get set }
    var visibleRecentlyPeerUsed: [EnginePeer.Id] { get }
    var bindings: AccountContextBindings { get set }
    var autologinToken: String? { get }
}

public extension AccountContextProtocol {
    func activateAccountWindow() {
        Platform.current.application.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

public extension AppAccountContext {
    func openChat(peerId: EnginePeer.Id, draft: String?) {
        let action: ChatInitialAction? = draft.map { .inputText(text: ChatTextInputState(inputText: $0), behavior: .automatic) }
        let navigation = bindings.rootNavigation()
        if let current = ChatController<Self>.binding(navigation.controller), current.chatLocation.peerId == peerId {
            if let action { current.chatInteraction.invokeInitialAction(action: action) }
        } else {
            openChat(.peer(peerId), in: navigation, action: action)
        }
        activateAccountWindow()
    }

    func focusChatMessage(_ id: EngineMessage.Id, in navigation: LoomNavigationHost? = nil, additional: Bool = false, reuse: (ChatMode) -> Bool = { $0 == .history }) {
        let navigation = navigation ?? bindings.rootNavigation()
        let focus = ChatFocusTarget(messageId: id, string: nil)
        if let chat = chatSession(navigation.controller), chat.chatLocation.peerId == id.peerId, reuse(chat.mode) {
            chat.chatInteraction.focusMessageId(nil, focus, .CenterEmpty)
        } else {
            openChat(.peer(id.peerId), in: navigation, focus: focus, additional: additional)
        }
    }

    func withHistoryChat(peerId: EnginePeer.Id, focus: ChatFocusTarget? = nil, apply: @escaping (ChatController<Self>) -> Void) {
        let navigation = bindings.rootNavigation()
        if let chat = ChatController<Self>.binding(navigation.controller), chat.chatLocation.peerId == peerId, chat.mode == .history {
            apply(chat)
        } else {
            openChat(.peer(peerId), in: navigation, focus: focus, opened: { page in
                guard let chat = ChatController<Self>.binding(page) else { return }
                DispatchQueue.main.async { apply(chat) }
            })
        }
        activateAccountWindow()
    }

    func navigateToThread(_ threadId: EngineMessage.Id, fromId: EngineMessage.Id) {
        let signal = fetchAndPreloadReplyThreadInfo(context: self, subject: .channelPost(threadId))
        _ = withLoomSpinner(signal |> take(1), progress: LoomSpinnerBinding.current, window: window).saying(.post, in: window).start(next: { [weak self] result in
            guard let self else { return }
            confirmLockdownChatNavigation(context: self, peerId: result.message.peerId) { self.pushReplyThread(result, fromId: fromId) }
        })
    }

    func pushReplyThread(_ result: ThreadInfo, fromId: EngineMessage.Id) {
        let mode: ReplyThreadMode = result.isChannelPost ? .comments(origin: fromId) : .replies(origin: fromId)
        LoomScreens.open("chat.screen", context: self, native: ["location": ChatLocation.thread(result.message), "mode": ChatMode.thread(mode: mode), "focus": ChatFocusTarget(messageId: fromId) as Any, "holder": result.contextHolder as Any], presentation: .push)
    }
}
