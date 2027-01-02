import Foundation; import LoomApp; import PlatformServices
import FeatureNavigation
import AppAnalytics
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import InputDataUI

public protocol ChatListPeerInfoController: AnyObject {
    var peerId: EnginePeer.Id { get }
    var threadInfo: ThreadInfo? { get }
}

protocol ChatListControllerKind: AnyObject {
    var retainsForumRail: Bool { get }
    var mode: PeerListMode { get }
    func collapseOrExpandArchive()
    func toggleHideArchive()
    func hidePromoItem(_ peerId: EnginePeer.Id)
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
    public let unread: Int
    public let unreadPeers: Set<EnginePeer.Id>
    public let showsRow: Bool

    var previewMessages: [EngineMessage] {
        ChatListSyntheticPreview.messages(peer: peer._asPeer(), text: preview, timestamp: timestamp)
    }

    public init(peer: EnginePeer, preview: String, timestamp: Int32, unread: Int = 0, unreadPeers: Set<EnginePeer.Id> = [], showsRow: Bool = true) {
        self.unreadPeers = unreadPeers
        self.showsRow = showsRow
        self.peer = peer
        self.preview = preview
        self.timestamp = timestamp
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

    var previewMessages: [EngineMessage] {
        ChatListSyntheticPreview.messages(peer: peer._asPeer(), text: preview, id: id + 1, timestamp: timestamp, allowEmpty: true)
    }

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

public extension AppAction {
    static var chatListFilterContextMenuItems: AppAction<(ChatListFilter, Int?, Bool?), [ContextMenuItem]> { .init("chatList.filterContextMenuItems") }
    static var chatListOpenPeerInNewWindow: AppAction<EnginePeer.Id, Void> { .init("chatList.openPeerInNewWindow") }
    static var chatListAIAssistant: AppAction<Void, Signal<ChatListAIAssistantItem?, NoError>> { .init("chatList.aiAssistant") }
    static var chatListOpenAIAssistant: AppAction<Bool, Void> { .init("chatList.openAIAssistant") }
    static var chatListAIAssistantMenuItems: AppAction<Void, [ContextMenuItem]> { .init("chatList.aiAssistantMenuItems") }
    static var chatListAIChats: AppAction<Void, Signal<[ChatListAIChatItem], NoError>> { .init("chatList.aiChats") }
    static var chatListOpenAIChat: AppAction<(Int32, Bool), Void> { .init("chatList.openAIChat") }
    static var chatListPinAIChat: AppAction<(Int32, Bool), Void> { .init("chatList.pinAIChat") }
    static var chatListHideAIChat: AppAction<Int32, Void> { .init("chatList.hideAIChat") }
    static var chatListMarkAIChatRead: AppAction<Int32, Void> { .init("chatList.markAIChatRead") }
    static var chatListOpenAIChatProfile: AppAction<Int32, Void> { .init("chatList.openAIChatProfile") }
    static var chatListOpenedAIChat: AppAction<EnginePeer.Id, Int32?> { .init("chatList.openedAIChat") }
    static var chatListCrashReportCard: AppAction<Void, Signal<ChatListCrashReportCard?, NoError>> { .init("chatList.crashReportCard") }
}

enum ChatListAppActions {
    static func navigateToChatObserved(_ context: any AccountContextProtocol, _ chatLocation: ChatLocation, _ mode: ChatMode, _ focusTarget: ChatFocusTarget?, _ initialAction: ChatInitialAction?, _ holder: Atomic<ChatLocationContextHolder?>?, _ additional: Bool, _ style: ViewControllerStyle?, analyticsContext: AnalyticsContext?, cancelled: @escaping () -> Void = {}, callback: @escaping (LoomScreenHost) -> Void) {
        let origin = ForumNavigationOrigin(context: context, peerId: chatLocation.peerId, inherited: analyticsContext)
        let presentation = origin.context?.beginPresentation()
        defer { presentation?.end() }
        let completed: (LoomScreenHost) -> Void = { controller in
            origin.perform {
                origin.bind(controller)
                callback(controller)
            }
        }
        context.openChat(chatLocation, mode: mode, focus: focusTarget, action: initialAction, holder: holder, additional: additional, style: style, analyticsContext: origin.context, cancelled: cancelled, opened: completed)
    }
}

public func installChatListActions() {
    AppActions.register(.featurePeerFolders) { searchPeerFolderChoices(context: $0, peer: $1) }
    AppActions.register(.featureAccountUnreadCount) { .single(0) |> then(accountBadgeCount($1, sharedContext: $0.sharedContext)) |> runOn(.mainQueue()) }
    AppActions.register(.chatOpenTopic) { context, topic in
        guard let action = topic.2 else { return ForumUI.open(topic.0, addition: true, context: context, threadId: topic.1) }
        _ = (ForumUI.openTopic(topic.1, peerId: topic.0, context: context, animated: true, addition: true, initialAction: action) |> take(1)).start()
    }
}
