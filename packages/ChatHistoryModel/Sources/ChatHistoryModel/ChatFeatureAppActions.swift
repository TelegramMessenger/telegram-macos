import Cocoa
import ChatModeTypes
import InputDataUI
import Postbox
import SwiftSignalKit
import LoomAppKit
import LoomUI
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AppAction {
    static var chatExecuteInAppLink: AppAction<(NSString, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Void> { .init("chat.executeInAppLink") }
    static var chatShowStories: AppAction<(Bool, StoryInitialIndex?, Bool), Void> { .init("chat.showStories") }
    static var chatNavigateToChatWithFocus: AppAction<(ChatLocation, ChatFocusTarget?, ChatInitialAction?), Void> { .init("chat.navigateToChatWithFocus") }
    static var chatRemoveThreadInteractively: AppAction<(PeerId, Int64?, PeerId?), Signal<Bool, NoError>> { .init("chat.removeThreadInteractively") }
    static var chatCloseDeletedSavedChat: AppAction<Int64, Void> { .init("chat.closeDeletedSavedChat") }
    static var chatConfirmDiscardRecording: AppAction<() -> Void, Bool> { .init("chat.confirmDiscardRecording") }
    static var chatHandleReselect: AppAction<Bool, Bool> { .init("chat.handleReselect") }
    static var chatFocusHashtagSearchMessage: AppAction<(String, Bool, Message), Bool> { .init("chat.focusHashtagSearchMessage") }
    static var chatShowHashtagSearchMessages: AppAction<(String, Bool, (SearchMessagesResult, SearchMessagesState)?), Void> { .init("chat.showHashtagSearchMessages") }
    static var chatFocusMessage: AppAction<(PeerId, ChatFocusTarget, Bool, Bool), Bool> { .init("chat.focusMessage") }
    static var chatFocusOrInvokeTopic: AppAction<(PeerId, Int64, Bool, MessageId?, ChatInitialAction?, (() -> Void)?), Bool> { .init("chat.focusOrInvokeTopic") }
    static var chatResolveUsername: AppAction<String, Signal<Peer?, NoError>> { .init("chat.resolveUsername") }
    static var chatListTakeInteractiveStatus: AppAction<Void, (fileId: Int64?, rect: NSRect?)?> { .init("chatList.takeInteractiveStatus") }
    static var chatListSetReactionStatus: AppAction<(TelegramMediaFile, TelegramUser, Int32, Int32?, NSRect?, StarGift.UniqueGift?), Void> { .init("chatList.setReactionStatus") }
    static var chatMakePage: AppAction<(PeerId, ChatFocusTarget?), LoomScreenController> { .init("chat.makePage") }
    static var chatMakeEventLogInteraction: AppAction<(PeerId, Peer), ChatEventLogInteractionHandle> { .init("chat.makeEventLogInteraction") }
    static var chatMakeCompactEventLogServiceItem: AppAction<ChatEventLogCompactServiceInput, AnyObject?> { .init("chat.makeCompactEventLogServiceItem") }
    static var chatMakeEventLogHistory: AppAction<ChatEventLogHistoryRequest, ChatEventLogHistoryHandle?> { .init("chat.makeEventLogHistory") }
}

public final class ChatEventLogInteractionHandle {
    public let raw: AnyObject?
    public let interactionContext: any AccountContextProtocol
    private let peerHandler: () -> Peer?
    private let getOpenInfo: () -> (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void
    private let setOpenInfo: (@escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Void
    private let getExecuteReplymarkup: () -> (MessageId) -> Void
    private let setExecuteReplymarkup: (@escaping (MessageId) -> Void) -> Void
    private let setRevealMedia: (@escaping (Message) -> Void) -> Void
    private let setFocusMessageId: (@escaping (MessageId?, ChatFocusTarget, TableScrollState) -> Void) -> Void
    private let setInlineAudioPlayer: (@escaping (AnyObject) -> Void) -> Void
    private let peerInfoLinkHandler: (PeerId, Bool) -> Any
    private let mentionLinks: (String) -> [(range: NSRange, value: Any)]

    public init(raw: AnyObject?, peerId _: PeerId, interactionContext: any AccountContextProtocol, peer: @escaping () -> Peer?, getOpenInfo: @escaping () -> (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, setOpenInfo: @escaping (@escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Void, getExecuteReplymarkup: @escaping () -> (MessageId) -> Void, setExecuteReplymarkup: @escaping (@escaping (MessageId) -> Void) -> Void, setRevealMedia: @escaping (@escaping (Message) -> Void) -> Void, setFocusMessageId: @escaping (@escaping (MessageId?, ChatFocusTarget, TableScrollState) -> Void) -> Void, setInlineAudioPlayer: @escaping (@escaping (AnyObject) -> Void) -> Void, peerInfoLink: @escaping (PeerId, Bool) -> Any, mentionLinks: @escaping (String) -> [(range: NSRange, value: Any)]) {
        self.raw = raw
        self.interactionContext = interactionContext
        self.peerHandler = peer
        self.getOpenInfo = getOpenInfo
        self.setOpenInfo = setOpenInfo
        self.getExecuteReplymarkup = getExecuteReplymarkup
        self.setExecuteReplymarkup = setExecuteReplymarkup
        self.setRevealMedia = setRevealMedia
        self.setFocusMessageId = setFocusMessageId
        self.setInlineAudioPlayer = setInlineAudioPlayer
        self.peerInfoLinkHandler = peerInfoLink
        self.mentionLinks = mentionLinks
    }

    public var peer: Peer? { peerHandler() }
    public var openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void { get { getOpenInfo() } set { setOpenInfo(newValue) } }
    public var executeReplymarkup: (MessageId) -> Void { get { getExecuteReplymarkup() } set { setExecuteReplymarkup(newValue) } }
    public var revealMedia: (Message) -> Void { get { { _ in } } set { setRevealMedia(newValue) } }
    public var focusMessageId: (MessageId?, ChatFocusTarget, TableScrollState) -> Void { get { { _, _, _ in } } set { setFocusMessageId(newValue) } }
    public var inlineAudioPlayer: (AnyObject) -> Void { get { { _ in } } set { setInlineAudioPlayer(newValue) } }
    public func peerInfoLink(peerId: PeerId, openChat: Bool) -> Any { peerInfoLinkHandler(peerId, openChat) }
    public func mentionAndHashtagLinks(_ text: String) -> [(range: NSRange, value: Any)] { mentionLinks(text) }

    public static func fallback(context: any AccountContextProtocol, peerId: PeerId, peer: Peer) -> ChatEventLogInteractionHandle {
        var openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { _, _, _, _ in }
        var executeReplymarkup: (MessageId) -> Void = { _ in }
        return ChatEventLogInteractionHandle(raw: nil, peerId: peerId, interactionContext: context, peer: { peer }, getOpenInfo: { openInfo }, setOpenInfo: { openInfo = $0 }, getExecuteReplymarkup: { executeReplymarkup }, setExecuteReplymarkup: { executeReplymarkup = $0 }, setRevealMedia: { _ in }, setFocusMessageId: { _ in }, setInlineAudioPlayer: { _ in }, peerInfoLink: { _, _ in "" }, mentionLinks: { _ in [] })
    }
}

public enum ChatEventLogRow {
    case message(ChatHistoryEntry, identity: AnyHashable? = nil, revision: Int = 0)
    case item(id: AnyHashable, version: AnyHashable, make: (NSSize) -> AnyObject)
}

public struct ChatEventLogText {
    public let text: LoomCoreTextBackend.Label.SpanText
    public let lineLimit: Int
    public let alignment: NSTextAlignment

    public init(_ text: LoomCoreTextBackend.Label.SpanText, lineLimit: Int, alignment: NSTextAlignment) {
        self.text = text; self.lineLimit = lineLimit; self.alignment = alignment
    }
}

public struct ChatEventLogCompactServiceBlock {
    public let peer: Peer
    public let name: ChatEventLogText
    public let date: ChatEventLogText
    public let content: ChatEventLogText
    public let panel: (header: ChatEventLogText, content: ChatEventLogText)?

    public init(peer: Peer, name: ChatEventLogText, date: ChatEventLogText, content: ChatEventLogText, panel: (header: ChatEventLogText, content: ChatEventLogText)?) {
        self.peer = peer; self.name = name; self.date = date; self.content = content; self.panel = panel
    }
}

public struct ChatEventLogCompactServiceInput {
    public let size: NSSize
    public let stableId: AnyHashable
    public let interaction: ChatEventLogInteractionHandle
    public let text: ChatEventLogText
    public let block: ChatEventLogCompactServiceBlock?
    public let image: TelegramMediaImage?
    public let imageArguments: TransformImageArguments?
    public let accessibilityLabel: String?
    public let menu: () -> [ContextMenuItem]

    public init(size: NSSize, stableId: AnyHashable, interaction: ChatEventLogInteractionHandle, text: ChatEventLogText, block: ChatEventLogCompactServiceBlock?, image: TelegramMediaImage?, imageArguments: TransformImageArguments?, accessibilityLabel: String?, menu: @escaping () -> [ContextMenuItem]) {
        self.size = size; self.stableId = stableId; self.interaction = interaction; self.text = text; self.block = block
        self.image = image; self.imageArguments = imageArguments; self.accessibilityLabel = accessibilityLabel; self.menu = menu
    }
}

public struct ChatEventLogHistoryRequest {
    public let interaction: ChatEventLogInteractionHandle
    public let environment: LoomUIEnvironment?
    public let frame: NSRect?
    public let insets: NSEdgeInsets
    public let compact: Bool

    public init(interaction: ChatEventLogInteractionHandle, environment: LoomUIEnvironment? = nil, frame: NSRect? = nil, insets: NSEdgeInsets = NSEdgeInsets(), compact: Bool = true) {
        self.interaction = interaction; self.environment = environment; self.frame = frame; self.insets = insets; self.compact = compact
    }
}

public final class ChatEventLogHistoryHandle {
    public let view: NSView
    private let setNearTopHandler: ((() -> Void)?) -> Void
    private let scrollToLatestHandler: () -> Void
    private let updateHandler: ([ChatEventLogRow], Bool) -> Void

    public init(view: NSView, isReady _: @escaping () -> Bool, setNearTop: @escaping ((() -> Void)?) -> Void, scrollToLatest: @escaping () -> Void, update: @escaping ([ChatEventLogRow], Bool) -> Void) {
        self.view = view; self.setNearTopHandler = setNearTop
        self.scrollToLatestHandler = scrollToLatest; self.updateHandler = update
    }

    public var nearTop: (() -> Void)? { get { nil } set { setNearTopHandler(newValue) } }
    public func scrollToLatestOnNextUpdate() { scrollToLatestHandler() }
    public func update(_ rows: [ChatEventLogRow], invalidate: Bool = false) { updateHandler(rows, invalidate) }
}

public struct ChatHTMLDemoPreview {
    public let peer: Peer
    public let previewText: String

    public init(id _: String, peer: Peer, previewText: String) {
        self.peer = peer; self.previewText = previewText
    }
}

public struct ChatHTMLDemoHooks {
    public var chatIds: () -> [String]
    public var chatPreview: (String) -> ChatHTMLDemoPreview?
    public var makeCache: () -> AnyObject?
    public var makeContents: (AnyObject?, String, PeerId, String, @escaping () -> Void, @escaping (String) -> Void) -> ChatCustomContentsProtocol?

    public init(
        chatIds: @escaping () -> [String] = { [] },
        chatPreview: @escaping (String) -> ChatHTMLDemoPreview? = { _ in nil },
        makeCache: @escaping () -> AnyObject? = { nil },
        makeContents: @escaping (AnyObject?, String, PeerId, String, @escaping () -> Void, @escaping (String) -> Void) -> ChatCustomContentsProtocol? = { _, _, _, _, _, _ in nil }
    ) {
        self.chatIds = chatIds; self.chatPreview = chatPreview; self.makeCache = makeCache; self.makeContents = makeContents
    }

    public private(set) static var shared = ChatHTMLDemoHooks()
    public static func install(_ hooks: ChatHTMLDemoHooks) { shared = hooks }
}
