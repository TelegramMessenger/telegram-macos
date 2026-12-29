import ChatHistoryModel
import ChatListUI
import ChatMessageContent
import ChatModeTypes
import FeatureScreensUI
import Foundation
import InputDataUI
import LockdownDialogs
import LoomUI
import LoomStore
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

public extension AppAccountContext {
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
