import Cocoa
import AppAnalytics
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import ChatUI

public protocol ChatListForwardAction: NavigationModalAction {
    var messages: [Message] { get }
}

public protocol ChatListPeerInfoController: ViewController {
    var peerId: PeerId { get }
    var threadInfo: ThreadInfo? { get }
}

public protocol ChatListChatController: ViewController {
    func inheritAnalyticsContext(_ context: AnalyticsContext)
    var chatLocation: ChatLocation { get }
    var chatInteraction: ChatInteraction { get }
}

protocol ChatListControllerKind: ViewController {
    var mode: PeerListMode { get }
}

public struct ChatListCrashReportCard {
    public let id: String
    public let title: String
    public let info: String
    public let icon: CGImage?
    public let action: () -> Void
    public let dismiss: () -> Void

    public init(id: String, title: String, info: String, icon: CGImage?, action: @escaping () -> Void, dismiss: @escaping () -> Void) {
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

public enum ChatListInAppLink {
    case followResolvedName(link: String, username: String, postId: Int32?, forceProfile: Bool, context: any AccountContextProtocol, action: ChatInitialAction?, callback: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)
    case other
}

public extension AppAction where Input == (NavigationViewController, PeerId), Output == Void {
    static var chatListPushPeerInfo: Self { .init("chatList.pushPeerInfo") }
}

public extension AppAction where Input == ChatListFilter, Output == ViewController? {
    static var chatListMakeFilterController: Self { .init("chatList.makeFilterController") }
}

public extension AppAction where Input == Void, Output == ViewController {
    static var chatListMakeFiltersListController: Self { .init("chatList.makeFiltersListController") }
}

public extension AppAction where Input == (ChatListFilter, Int?, Bool?), Output == [ContextMenuItem] {
    static var chatListFilterContextMenuItems: Self { .init("chatList.filterContextMenuItems") }
}

public extension AppAction where Input == Void, Output == Void {
    static var chatListComposeCreateGroup: Self { .init("chatList.composeCreateGroup") }
    static var chatListComposeCreateSecretChat: Self { .init("chatList.composeCreateSecretChat") }
    static var chatListComposeCreateChannel: Self { .init("chatList.composeCreateChannel") }
    static var chatListOpenPrivacySettings: Self { .init("chatList.openPrivacySettings") }
    static var chatListUpdateGlobalPeer: Self { .init("chatList.updateGlobalPeer") }
    static var chatListCollapseOrExpandArchive: Self { .init("chatList.collapseOrExpandArchive") }
    static var chatListToggleHideArchive: Self { .init("chatList.toggleHideArchive") }
}

public extension AppAction where Input == (NavigationViewController?, ChatLocation, ChatFocusTarget?, ChatInitialAction?, Bool, Bool, ViewControllerStyle?, Bool), Output == Void {
    static var chatListNavigateToChat: Self { .init("chatList.navigateToChat") }
}

public extension AppAction where Input == (ChatLocation, ChatInitialAction?), Output == ViewController {
    static var chatListMakeChatController: Self { .init("chatList.makeChatController") }
}

public extension AppAction where Input == (ChatLocation, ChatMode, Atomic<ChatLocationContextHolder?>?), Output == ViewController {
    static var chatListMakeChatControllerWithMode: Self { .init("chatList.makeChatControllerWithMode") }
}

public extension AppAction where Input == ChatLocation, Output == ViewController {
    static var chatListMakeChatAdditionController: Self { .init("chatList.makeChatAdditionController") }
}

public extension AppAction where Input == (ChatLocation, ChatFocusTarget?, ChatInitialAction?), Output == ViewController {
    static var chatListMakeChatAdditionControllerWithFocus: Self { .init("chatList.makeChatAdditionControllerWithFocus") }
}

public extension AppAction where Input == (ChatLocation, ChatMode), Output == ViewController {
    static var chatListMakeChatAdditionControllerWithMode: Self { .init("chatList.makeChatAdditionControllerWithMode") }
}

public enum ChatListJoinCloudFolderMode {
    case joinChats(updates: ChatFolderUpdates, content: ChatFolderLinkContents, filter: ChatListFilter)
}

public extension AppAction where Input == ChatListJoinCloudFolderMode, Output == ModalViewController? {
    static var chatListMakeSharedFolderClosureController: Self { .init("chatList.makeSharedFolderClosureController") }
}

public extension AppAction where Input == EngineChatList.Group, Output == Void {
    static var chatListSetAnimateGroupNextTransition: Self { .init("chatList.setAnimateGroupNextTransition") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var chatListHidePromoItem: Self { .init("chatList.hidePromoItem") }
    static var chatListOpenPeerInNewWindow: Self { .init("chatList.openPeerInNewWindow") }
}

public extension AppAction where Input == (String, PeerId?, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Output == ChatListInAppLink {
    static var chatListInApp: Self { .init("chatList.inApp") }
}

public extension AppAction where Input == [Message], Output == ModalViewController? {
    static var chatListMakeForwardMessagesModal: Self { .init("chatList.makeForwardMessagesModal") }
}

public extension AppAction where Input == Void, Output == Node {
    static var chatListMakeTabBadgeNode: Self { .init("chatList.makeTabBadgeNode") }
    static var chatListMakeTabAllBadgeNode: Self { .init("chatList.makeTabAllBadgeNode") }
}

public extension AppAction where Input == Void, Output == ModalViewController? {
    static var chatListMakeSearchAdAboutController: Self { .init("chatList.makeSearchAdAboutController") }
}

public extension AppAction where Input == (NavigationViewController?, ChatLocation, ChatMode, ChatFocusTarget?, ChatInitialAction?, Atomic<ChatLocationContextHolder?>?, Bool, ViewControllerStyle?, AnalyticsContext?, (ViewController) -> Void), Output == Void {
    static var chatListNavigateToChatWithCallback: Self { .init("chatList.navigateToChatWithCallback") }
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

public extension AppAction where Input == Void, Output == NavigationViewController {
    static var chatListMainEffectiveNavigation: Self { .init("chatList.mainEffectiveNavigation") }
}

public extension AppAction where Input == (Bool, PeerListMode), Output == ViewController {
    static var chatListMakeChatListController: Self { .init("chatList.makeChatListController") }
}

public extension AppAction where Input == PeerId, Output == ViewController {
    static var chatListMakeCreateForumTopicController: Self { .init("chatList.makeCreateForumTopicController") }
}

public extension AppAction where Input == (PeerId, MessageHistoryThreadData, Int64), Output == ViewController {
    static var chatListMakeEditForumTopicController: Self { .init("chatList.makeEditForumTopicController") }
}

public extension AppAction where Input == String, Output == String {
    static var chatListFormatPhoneNumber: Self { .init("chatList.formatPhoneNumber") }
}

public extension AppAction where Input == Void, Output == Signal<ChatListCrashReportCard?, NoError> {
    static var chatListCrashReportCard: Self { .init("chatList.crashReportCard") }
}

public extension AppAction where Input == AccountRecordId, Output == Void {
    static var chatListOpenDemoAccount: Self { .init("chatList.openDemoAccount") }
}

public enum ChatListAppActions {
    public static func navigateToChatObserved(_ navigation: NavigationViewController?, _ context: any AccountContextProtocol, _ chatLocation: ChatLocation, _ mode: ChatMode, _ focusTarget: ChatFocusTarget?, _ initialAction: ChatInitialAction?, _ holder: Atomic<ChatLocationContextHolder?>?, _ additional: Bool, _ style: ViewControllerStyle?, analyticsContext: AnalyticsContext?, callback: @escaping (ViewController) -> Void) {
        let origin = ForumNavigationOrigin(context: context, peerId: chatLocation.peerId, inherited: analyticsContext)
        let presentation = origin.context?.beginPresentation()
        defer { presentation?.end() }
        let completed: (ViewController) -> Void = { controller in
            origin.perform {
                origin.bind(controller)
                callback(controller)
            }
        }
        AppActions.perform(.chatListNavigateToChatWithCallback, context, (navigation, chatLocation, mode, focusTarget, initialAction, holder, additional, style, origin.context, completed))
    }
}

public struct ChatListUIHooks {
    public let appPasslock: () -> Signal<Bool, NoError>?
    public let externalContext: (PeerId, AccountRecordId) -> (any AccountContextProtocol)?
    public let chatListFilterId: (ChatListFilter) -> Int32
    public var showRecentDownloadedGallery: (any AccountContextProtocol, Message, InteractionContentViewProtocol?) -> Void = { _, _, _ in }
    public var showQuickLookPreview: (any AccountContextProtocol, Media, ChatHistoryEntryId?, InteractionContentViewProtocol?) -> Void = { _, _, _, _ in }

    public init(appPasslock: @escaping () -> Signal<Bool, NoError>?,
                externalContext: @escaping (PeerId, AccountRecordId) -> (any AccountContextProtocol)?,
                chatListFilterId: @escaping (ChatListFilter) -> Int32) {
        self.appPasslock = appPasslock
        self.externalContext = externalContext
        self.chatListFilterId = chatListFilterId
    }

    private static var _shared: ChatListUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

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
    }

    public static let placeholder = ChatListUIHooks(appPasslock: {
        nil
    }, externalContext: { _, _ in
        nil
    }, chatListFilterId: { filter in
        filter.id
    })
}
