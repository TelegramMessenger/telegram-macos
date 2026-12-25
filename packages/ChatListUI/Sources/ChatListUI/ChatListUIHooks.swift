import Foundation; import LoomCore; import PlatformServices
import FeatureNavigation
import AppAnalytics
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import InputDataUI

public protocol ChatListPeerInfoController: AnyObject {
    var peerId: PeerId { get }
    var threadInfo: ThreadInfo? { get }
}

public protocol ChatListChatController: AnyObject {
    func inheritAnalyticsContext(_ context: AnalyticsContext)
    var chatLocation: ChatLocation { get }
}

protocol ChatListControllerKind: AnyObject {
    var retainsForumRail: Bool { get }
    var mode: PeerListMode { get }
    func collapseOrExpandArchive()
    func toggleHideArchive()
    func hidePromoItem(_ peerId: PeerId)
    func setAnimateGroupNextTransition(_ groupId: EngineChatList.Group)
}

public struct ChatListCrashReportCard {
    public let id: String
    public let title: String
    public let info: String
    public let icon: LoomPixelImage?
    public let action: () -> Void
    public let dismiss: () -> Void

    public init(id: String, title: String, info: String, icon: LoomPixelImage?, action: @escaping () -> Void, dismiss: @escaping () -> Void) {
        self.id = id
        self.title = title
        self.info = info
        self.icon = icon
        self.action = action
        self.dismiss = dismiss
    }
}

public struct ChatListAIAssistantItem: Equatable {
    public let peer: EnginePeer
    public let preview: String
    public let timestamp: Int32
    public let isOnline: Bool
    public let unread: Int
    public let unreadPeers: Set<PeerId>
    public let showsRow: Bool

    public init(peer: EnginePeer, preview: String, timestamp: Int32, isOnline: Bool, unread: Int = 0, unreadPeers: Set<PeerId> = [], showsRow: Bool = true) {
        self.unreadPeers = unreadPeers
        self.showsRow = showsRow
        self.peer = peer
        self.preview = preview
        self.timestamp = timestamp
        self.isOnline = isOnline
        self.unread = unread
    }
}

public struct ChatListAIChatItem: Equatable {
    public let id: Int32
    public let peer: EnginePeer
    public let title: String
    public let preview: String
    public let timestamp: Int32
    public let unread: Int
    public let pinned: Int32?

    public init(id: Int32, peer: EnginePeer, title: String, preview: String, timestamp: Int32, unread: Int, pinned: Int32? = nil) {
        self.pinned = pinned
        self.id = id
        self.peer = peer
        self.title = title
        self.preview = preview
        self.timestamp = timestamp
        self.unread = unread
    }
}

public extension AppAction where Input == (ChatListFilter, Int?, Bool?), Output == [ContextMenuItem] {
    static var chatListFilterContextMenuItems: Self { .init("chatList.filterContextMenuItems") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var chatListOpenPeerInNewWindow: Self { .init("chatList.openPeerInNewWindow") }
}

public extension AppAction where Input == Void, Output == Signal<ChatListAIAssistantItem?, NoError> {
    static var chatListAIAssistant: Self { .init("chatList.aiAssistant") }
}

public extension AppAction where Input == Bool, Output == Void {
    static var chatListOpenAIAssistant: Self { .init("chatList.openAIAssistant") }
}

public extension AppAction where Input == Void, Output == [ContextMenuItem] {
    static var chatListAIAssistantMenuItems: Self { .init("chatList.aiAssistantMenuItems") }
}

public extension AppAction where Input == Void, Output == Signal<[ChatListAIChatItem], NoError> {
    static var chatListAIChats: Self { .init("chatList.aiChats") }
}

public extension AppAction where Input == (Int32, Bool), Output == Void {
    static var chatListOpenAIChat: Self { .init("chatList.openAIChat") }
    static var chatListPinAIChat: Self { .init("chatList.pinAIChat") }
}

public extension AppAction where Input == Int32, Output == Void {
    static var chatListHideAIChat: Self { .init("chatList.hideAIChat") }
    static var chatListMarkAIChatRead: Self { .init("chatList.markAIChatRead") }
    static var chatListOpenAIChatProfile: Self { .init("chatList.openAIChatProfile") }
}

public extension AppAction where Input == PeerId, Output == Int32? {
    static var chatListOpenedAIChat: Self { .init("chatList.openedAIChat") }
}

public extension AppAction where Input == Void, Output == Signal<ChatListCrashReportCard?, NoError> {
    static var chatListCrashReportCard: Self { .init("chatList.crashReportCard") }
}

enum ChatListAppActions {
    static func navigateToChatObserved(_ context: any AccountContextProtocol, _ chatLocation: ChatLocation, _ mode: ChatMode, _ focusTarget: ChatFocusTarget?, _ initialAction: ChatInitialAction?, _ holder: Atomic<ChatLocationContextHolder?>?, _ additional: Bool, _ style: ViewControllerStyle?, analyticsContext: AnalyticsContext?, callback: @escaping (LoomScreenHost) -> Void) {
        let origin = ForumNavigationOrigin(context: context, peerId: chatLocation.peerId, inherited: analyticsContext)
        let presentation = origin.context?.beginPresentation()
        defer { presentation?.end() }
        let completed: (LoomScreenHost) -> Void = { controller in
            origin.perform {
                origin.bind(controller)
                callback(controller)
            }
        }
        context.openChat(chatLocation, mode: mode, focus: focusTarget, action: initialAction, holder: holder, additional: additional, style: style, analyticsContext: origin.context, opened: completed)
    }
}

public struct ChatListUIHooks {
    public let appPasslock: () -> Signal<Bool, NoError>?

    public init(appPasslock: @escaping () -> Signal<Bool, NoError>?) {
        self.appPasslock = appPasslock
    }

    private static var _shared: ChatListUIHooks?

    public static var shared: ChatListUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("ChatListUIHooks.install must be called before the chat list is used")
        return .placeholder
    }

    public static func install(_ hooks: ChatListUIHooks) {
        assert(Thread.isMainThread, "ChatListUIHooks.install must be called on the main thread")
        _shared = hooks
        AppActions.register(.featurePeerFolders, searchPeerFolderChoices)
        AppActions.register(.featureGeneralTopicIcon) { ForumUI.makeGeneralIconFile(color: $1) }
        AppActions.register(.featureAccountUnreadCount) { .single(0) |> then(accountBadgeCount($1, sharedContext: $0.sharedContext)) |> runOn(.mainQueue()) }
        AppActions.register(.chatOpenTopic) { context, topic in
            guard let action = topic.2 else { return ForumUI.open(topic.0, addition: true, context: context, threadId: topic.1) }
            _ = (ForumUI.openTopic(topic.1, peerId: topic.0, context: context, animated: true, addition: true, initialAction: action) |> take(1)).start()
        }
    }

    public static let placeholder = ChatListUIHooks(appPasslock: { nil })
}
