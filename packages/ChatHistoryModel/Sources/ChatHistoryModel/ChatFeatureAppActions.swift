import Cocoa
import ChatModeTypes
import InputDataUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AppAction where Input == (NSString, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Output == Void {
    static var chatExecuteInAppLink: Self { .init("chat.executeInAppLink") }
}

public extension AppAction where Input == (Bool, StoryInitialIndex?, Bool), Output == Void {
    static var chatShowStories: Self { .init("chat.showStories") }
}

public extension AppAction where Input == (NavigationViewController?, ChatLocation, ChatFocusTarget?, ChatInitialAction?), Output == Void {
    static var chatNavigateToChatWithFocus: Self { .init("chat.navigateToChatWithFocus") }
}

public extension AppAction where Input == (PeerId, Int64?, PeerId?), Output == Signal<Bool, NoError> {
    static var chatRemoveThreadInteractively: Self { .init("chat.removeThreadInteractively") }
}

public extension AppAction where Input == Int64, Output == Void {
    static var chatCloseDeletedSavedChat: Self { .init("chat.closeDeletedSavedChat") }
}

public extension AppAction where Input == (ViewController, () -> Void), Output == Bool {
    static var chatConfirmDiscardRecording: Self { .init("chat.confirmDiscardRecording") }
}

public extension AppAction where Input == (NavigationViewController, Bool), Output == Bool {
    static var chatHandleReselect: Self { .init("chat.handleReselect") }
}

public extension AppAction where Input == (ViewController?, String, Bool, Message), Output == Bool {
    static var chatFocusHashtagSearchMessage: Self { .init("chat.focusHashtagSearchMessage") }
}

public extension AppAction where Input == (NavigationViewController, String, Bool, (SearchMessagesResult, SearchMessagesState)?), Output == Void {
    static var chatShowHashtagSearchMessages: Self { .init("chat.showHashtagSearchMessages") }
}

public extension AppAction where Input == LoomUIEnvironment?, Output == ImageButton {
    static var chatMakeScrollUpButton: Self { .init("chat.makeScrollUpButton") }
}

public extension AppAction where Input == NavigationModalAction, Output == Bool {
    static var chatIsInlineResultAction: Self { .init("chat.isInlineResultAction") }
}

public extension AppAction where Input == (ViewController?, PeerId, ChatFocusTarget, Bool, Bool), Output == Bool {
    static var chatFocusMessage: Self { .init("chat.focusMessage") }
}

public extension AppAction where Input == (ViewController?, PeerId, Int64, Bool, MessageId?, ChatInitialAction?, (() -> Void)?), Output == Bool {
    static var chatFocusOrInvokeTopic: Self { .init("chat.focusOrInvokeTopic") }
}

public extension AppAction where Input == String, Output == Signal<Peer?, NoError> {
    static var chatResolveUsername: Self { .init("chat.resolveUsername") }
}

public extension AppAction where Input == Void, Output == (fileId: Int64?, rect: NSRect?)? {
    static var chatListTakeInteractiveStatus: Self { .init("chatList.takeInteractiveStatus") }
}

public extension AppAction where Input == (TelegramMediaFile, TelegramUser, Int32, Int32?, NSRect?, StarGift.UniqueGift?), Output == Void {
    static var chatListSetReactionStatus: Self { .init("chatList.setReactionStatus") }
}

public extension AppAction where Input == (NSRect, Int64, () -> Void), Output == View {
    static var chatListMakeCustomReactionEffectView: Self { .init("chatList.makeCustomReactionEffectView") }
}

public final class ChatEventLogInteractionHandle {
    public let raw: AnyObject?
    public let peerId: PeerId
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
    private let detectLinksHandler: (NSMutableAttributedString, NSColor) -> Void

    public init(
        raw: AnyObject?,
        peerId: PeerId,
        interactionContext: any AccountContextProtocol,
        peer: @escaping () -> Peer?,
        getOpenInfo: @escaping () -> (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void,
        setOpenInfo: @escaping (@escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Void,
        getExecuteReplymarkup: @escaping () -> (MessageId) -> Void,
        setExecuteReplymarkup: @escaping (@escaping (MessageId) -> Void) -> Void,
        setRevealMedia: @escaping (@escaping (Message) -> Void) -> Void,
        setFocusMessageId: @escaping (@escaping (MessageId?, ChatFocusTarget, TableScrollState) -> Void) -> Void,
        setInlineAudioPlayer: @escaping (@escaping (AnyObject) -> Void) -> Void,
        peerInfoLink: @escaping (PeerId, Bool) -> Any,
        detectLinks: @escaping (NSMutableAttributedString, NSColor) -> Void
    ) {
        self.raw = raw
        self.peerId = peerId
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
        self.detectLinksHandler = detectLinks
    }

    public var peer: Peer? {
        peerHandler()
    }

    public var openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void {
        get { getOpenInfo() }
        set { setOpenInfo(newValue) }
    }

    public var executeReplymarkup: (MessageId) -> Void {
        get { getExecuteReplymarkup() }
        set { setExecuteReplymarkup(newValue) }
    }

    public var revealMedia: (Message) -> Void {
        get { { _ in } }
        set { setRevealMedia(newValue) }
    }

    public var focusMessageId: (MessageId?, ChatFocusTarget, TableScrollState) -> Void {
        get { { _, _, _ in } }
        set { setFocusMessageId(newValue) }
    }

    public var inlineAudioPlayer: (AnyObject) -> Void {
        get { { _ in } }
        set { setInlineAudioPlayer(newValue) }
    }

    public func peerInfoLink(peerId: PeerId, openChat: Bool) -> Any {
        peerInfoLinkHandler(peerId, openChat)
    }

    public func detectMentionsAndHashtags(_ attributedString: NSMutableAttributedString, color: NSColor) {
        detectLinksHandler(attributedString, color)
    }

    public static func fallback(context: any AccountContextProtocol, peerId: PeerId, peer: Peer) -> ChatEventLogInteractionHandle {
        var openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { _, _, _, _ in }
        var executeReplymarkup: (MessageId) -> Void = { _ in }
        return ChatEventLogInteractionHandle(
            raw: nil,
            peerId: peerId,
            interactionContext: context,
            peer: { peer },
            getOpenInfo: { openInfo },
            setOpenInfo: { openInfo = $0 },
            getExecuteReplymarkup: { executeReplymarkup },
            setExecuteReplymarkup: { executeReplymarkup = $0 },
            setRevealMedia: { _ in },
            setFocusMessageId: { _ in },
            setInlineAudioPlayer: { _ in },
            peerInfoLink: { _, _ in "" },
            detectLinks: { _, _ in }
        )
    }
}

public enum ChatEventLogRow {
    case message(ChatHistoryEntry, identity: AnyHashable? = nil, revision: Int = 0)
    case item(id: AnyHashable, version: AnyHashable, make: (NSSize) -> AnyObject)
}

public struct ChatEventLogCompactServiceBlock {
    public let peer: Peer
    public let name: TextViewLayout
    public let date: TextViewLayout
    public let content: TextViewLayout
    public let panel: (header: TextViewLayout, content: TextViewLayout)?

    public init(peer: Peer, name: TextViewLayout, date: TextViewLayout, content: TextViewLayout, panel: (header: TextViewLayout, content: TextViewLayout)?) {
        self.peer = peer
        self.name = name
        self.date = date
        self.content = content
        self.panel = panel
    }
}

public struct ChatEventLogCompactServiceInput {
    public let size: NSSize
    public let stableId: AnyHashable
    public let interaction: ChatEventLogInteractionHandle
    public let text: TextViewLayout
    public let block: ChatEventLogCompactServiceBlock?
    public let image: TelegramMediaImage?
    public let imageArguments: TransformImageArguments?
    public let accessibilityLabel: String?
    public let menu: () -> [ContextMenuItem]

    public init(size: NSSize, stableId: AnyHashable, interaction: ChatEventLogInteractionHandle, text: TextViewLayout, block: ChatEventLogCompactServiceBlock?, image: TelegramMediaImage?, imageArguments: TransformImageArguments?, accessibilityLabel: String?, menu: @escaping () -> [ContextMenuItem]) {
        self.size = size
        self.stableId = stableId
        self.interaction = interaction
        self.text = text
        self.block = block
        self.image = image
        self.imageArguments = imageArguments
        self.accessibilityLabel = accessibilityLabel
        self.menu = menu
    }
}

public final class ChatEventLogRowsHandle {
    private let setViewHandler: (AnyObject?) -> Void
    private let updateRowsHandler: ([ChatEventLogRow], Bool) -> [Int]
    public let media: Any
    public let measure: Any

    public init(setView: @escaping (AnyObject?) -> Void, updateRows: @escaping ([ChatEventLogRow], Bool) -> [Int], media: Any, measure: Any) {
        self.setViewHandler = setView
        self.updateRowsHandler = updateRows
        self.media = media
        self.measure = measure
    }

    public func setView(_ view: AnyObject?) {
        setViewHandler(view)
    }

    public func updateRows(_ rows: [ChatEventLogRow], invalidate: Bool = false) -> [Int] {
        updateRowsHandler(rows, invalidate)
    }
}

public struct ChatEventLogHistoryRequest {
    public let interaction: ChatEventLogInteractionHandle
    public let environment: LoomUIEnvironment?
    public let frame: NSRect?
    public let insets: NSEdgeInsets
    public let compact: Bool

    public init(interaction: ChatEventLogInteractionHandle, environment: LoomUIEnvironment? = nil, frame: NSRect? = nil, insets: NSEdgeInsets = NSEdgeInsets(), compact: Bool = true) {
        self.interaction = interaction
        self.environment = environment
        self.frame = frame
        self.insets = insets
        self.compact = compact
    }
}

public final class ChatEventLogHistoryHandle {
    public let view: NSView
    private let isReadyHandler: () -> Bool
    private let setNearTopHandler: ((() -> Void)?) -> Void
    private let scrollToLatestHandler: () -> Void
    private let updateHandler: ([ChatEventLogRow], Bool) -> Void

    public init(view: NSView, isReady: @escaping () -> Bool, setNearTop: @escaping ((() -> Void)?) -> Void, scrollToLatest: @escaping () -> Void, update: @escaping ([ChatEventLogRow], Bool) -> Void) {
        self.view = view
        self.isReadyHandler = isReady
        self.setNearTopHandler = setNearTop
        self.scrollToLatestHandler = scrollToLatest
        self.updateHandler = update
    }

    public var isReady: Bool {
        isReadyHandler()
    }

    public var nearTop: (() -> Void)? {
        get { nil }
        set { setNearTopHandler(newValue) }
    }

    public func scrollToLatestOnNextUpdate() {
        scrollToLatestHandler()
    }

    public func update(_ rows: [ChatEventLogRow], invalidate: Bool = false) {
        updateHandler(rows, invalidate)
    }
}

public extension AppAction where Input == PeerId, Output == (ViewController, Signal<Bool, NoError>) {
    static var chatMakeControllerWithReady: Self { .init("chat.makeControllerWithReady") }
}

public extension AppAction where Input == (NavigationViewController, PeerId, ChatFocusTarget), Output == Void {
    static var chatPushAdditionController: Self { .init("chat.pushAdditionController") }
}

public extension AppAction where Input == (PeerId, Peer), Output == ChatEventLogInteractionHandle {
    static var chatMakeEventLogInteraction: Self { .init("chat.makeEventLogInteraction") }
}

public extension AppAction where Input == ChatEventLogCompactServiceInput, Output == AnyObject? {
    static var chatMakeCompactEventLogServiceItem: Self { .init("chat.makeCompactEventLogServiceItem") }
}

public extension AppAction where Input == ChatEventLogInteractionHandle, Output == ChatEventLogRowsHandle? {
    static var chatMakeEventLogRows: Self { .init("chat.makeEventLogRows") }
}

public extension AppAction where Input == ChatEventLogInteractionHandle, Output == Bool {
    static var chatIsEventLogHistoryEnabled: Self { .init("chat.isEventLogHistoryEnabled") }
}

public extension AppAction where Input == ChatEventLogHistoryRequest, Output == ChatEventLogHistoryHandle? {
    static var chatMakeEventLogHistory: Self { .init("chat.makeEventLogHistory") }
}

public extension AppAction where Input == (String, Int32), Output == [Media] {
    static var chatEventLogBenchMedia: Self { .init("chat.eventLogBenchMedia") }
}

public extension AppAction where Input == Void, Output == [String] {
    static var chatEventLogBenchTexts: Self { .init("chat.eventLogBenchTexts") }
}

public extension AppAction where Input == ([ChatEventLogRow], [ChatEventLogRow], ChatEventLogInteractionHandle, CGFloat), Output == Void {
    static var chatEventLogBenchFrameReport: Self { .init("chat.eventLogBenchFrameReport") }
}

public struct ChatHTMLDemoPreview {
    public let id: String
    public let peer: Peer
    public let previewText: String

    public init(id: String, peer: Peer, previewText: String) {
        self.id = id
        self.peer = peer
        self.previewText = previewText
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
        self.chatIds = chatIds
        self.chatPreview = chatPreview
        self.makeCache = makeCache
        self.makeContents = makeContents
    }

    private static var installed = ChatHTMLDemoHooks()

    public static var shared: ChatHTMLDemoHooks {
        installed
    }

    public static func install(_ hooks: ChatHTMLDemoHooks) {
        installed = hooks
    }
}
