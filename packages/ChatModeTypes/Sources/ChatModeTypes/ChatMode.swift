import Foundation
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import Localization
import TelegramUtils
import InputView

public enum ReplyThreadMode : Equatable {
    case replies(origin: MessageId)
    case comments(origin: MessageId)
    case topic(origin: MessageId)
    case savedMessages(origin: MessageId)
    case saved(origin: MessageId)
    public var originId: MessageId {
        switch self {
        case let .replies(id), let .comments(id), let .topic(id), let .savedMessages(id), let .saved(id):
            return id
        }
    }
}

public enum ChatCustomContentsKind: Equatable {
    case greetingMessageInput
    case awayMessageInput
    case quickReplyMessageInput(shortcut: String)
    case welcomeMessages
    case searchHashtag(hashtag: String, onlyMy: Bool)
    case htmlDemo(title: String, status: String)
    case aiAssistant(title: String, status: String)
    public var allowsTextCopy: Bool {
        switch self {
        case .welcomeMessages, .aiAssistant:
            return true
        default:
            return false
        }
    }
    public var text: String {
        switch self {
        case .greetingMessageInput:
            return strings().chatTitleBusinessGreetingMessages
        case .awayMessageInput:
            return strings().chatTitleBusinessAwayMessages
        case .quickReplyMessageInput(let shortcut):
            return shortcut
        case .welcomeMessages:
            return strings().welcomeMessageTitle
        case let .searchHashtag(hashtag, _):
            return "#\(hashtag)"
        case let .htmlDemo(title, _):
            return title
        case let .aiAssistant(title, _):
            return title
        }
    }

    public var status: String {
        switch self {
        case let .htmlDemo(_, status):
            return status
        case let .aiAssistant(_, status):
            return status
        default:
            return ""
        }
    }

    public var isHTMLDemo: Bool {
        if case .htmlDemo = self {
            return true
        }
        return false
    }
    
    public var isAIAssistant: Bool {
        if case .aiAssistant = self {
            return true
        }
        return false
    }

    public var isLocalConversation: Bool {
        return isHTMLDemo || isAIAssistant
    }

    public var hashtag: String? {
        switch self {
        case let .searchHashtag(hashtag, _):
            return "#\(hashtag)"
        default:
            return nil
        }
    }
}

public protocol ChatCustomContentsProtocol: AnyObject {
    var kind: ChatCustomContentsKind { get }
    var emptyNote: (title: String, text: String)? { get }
    var pasteTokenPattern: NSRegularExpression? { get }
    func pasteToken(for text: String) -> String?
    func pasteTokenInfo(_ token: String) -> (title: String, accessibilityLabel: String, text: String)?
    func webWidget(_ message: Message) -> ChatCustomWebWidget?
    var setupPanel: Signal<ChatCustomSetupPanel?, NoError> { get }
    var messageLimit: Int? { get }
    var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> { get }

    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?],NoError>
    func deleteMessages(ids: [EngineMessage.Id])
    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool)
    
    func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError>

    
    func hashtagSearchUpdate(query: String)
    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void { get set }

    func loadMore()

    var kindUpdated: Signal<Void, NoError> { get }
    var avatarPeer: Peer? { get }
    var companionPeer: Peer? { get }
    var headerAgentPeers: [Peer] { get }
    func openHeaderProfile(in navigation: NavigationViewController?) -> Bool
    func authorAvatarPeers(_ message: Message) -> [Peer]
    func showsAuthor(_ message: Message) -> Bool
    func openAuthor(_ peerId: PeerId) -> Bool
    func messageMenuItems(_ message: Message) -> [ContextMenuItem]
    func sideAction(_ message: Message) -> ChatCustomSideAction?
    func activity(_ message: Message) -> ChatCustomActivity?
    func dissolvesOnRemoval(_ id: MessageId) -> Bool
    func isThinking(_ message: Message) -> Bool
    func isStreaming(_ message: Message) -> Bool
    func thinkingLine(_ message: Message) -> ChatThinkingLine?
    var isAnswering: Bool { get }
    func stopAnswering()

    func widgetRequest(messageId: MessageId, data: String, completion: @escaping (Result<String?, ChatCustomWidgetRequestError>) -> Void) -> Bool
    var widgetMaximumHeight: CGFloat? { get }
    var prefersDictation: Bool { get }
    var inputLockedReason: String? { get }
    var inputPlaceholder: String? { get }
    var headerActions: [ChatCustomHeaderAction] { get }
    var headerMenuItems: [ContextMenuItem] { get }
    var headerTitleAction: (() -> Void)? { get }
    var headerAvatarBadge: Signal<Int, NoError> { get }
    var pinnedMessages: Signal<[Message], NoError> { get }
    var inputChips: Signal<[ChatCustomInputChip], NoError> { get }
    var maxReadIndex: MessageIndex? { get }
    var unreadAnchorUpdated: Signal<MessageIndex, NoError> { get }
    var acceptsStagedFiles: Bool { get }
    var stagedFiles: Signal<[ChatCustomStagedFile], NoError> { get }
    var hasStagedFiles: Bool { get }
    func stageFiles(_ urls: [URL])
    func removeStagedFile(_ id: Int)
    func editStagedFile(_ id: Int)
    func sendStagedFiles(caption: String, replyTo: MessageId?)
    func stageMedia(_ media: [Media]) -> Bool
    func toggleChecklistItem(_ messageId: MessageId, item: Int32) -> Bool
    var allowsReplies: Bool { get }
    var replyRequest: Signal<MessageId?, NoError> { get }
    func replyRequestHandled()
    var inputTextRequest: Signal<String?, NoError> { get }
    func inputTextRequestHandled()
    func setReplyAccess(current: @escaping () -> MessageId?, clear: @escaping () -> Void)
    func focusExternalMessage(_ id: MessageId) -> Bool
    func replyPanelTitle(_ id: MessageId) -> String?
    var isWorking: Bool { get }
    var thinkingStatus: String? { get }
    var canForwardMessages: Bool { get }
    func forwardObject(_ ids: [MessageId]) -> ShareObject?
    func keyboardCallback(messageId: MessageId, data: MemoryBuffer?) -> Bool
    var actionChips: Signal<[ChatCustomActionChip], NoError> { get }
    func messageActionChips(_ message: Message) -> [ChatCustomActionChip]
    var actionChipsToggle: Signal<ChatCustomActionChipsToggle?, NoError> { get }
    var inputCommands: Signal<[BotCommand], NoError>? { get }
}

public struct ChatCustomSetupPanel: Equatable {
    public let title: String
    public let text: String
    public let progress: Double?
    public let actionTitle: String
    public let action: () -> Void

    public init(title: String, text: String, progress: Double? = nil, actionTitle: String, action: @escaping () -> Void) {
        self.title = title
        self.text = text
        self.progress = progress
        self.actionTitle = actionTitle
        self.action = action
    }

    public static func == (lhs: ChatCustomSetupPanel, rhs: ChatCustomSetupPanel) -> Bool {
        return lhs.title == rhs.title && lhs.text == rhs.text && lhs.progress == rhs.progress && lhs.actionTitle == rhs.actionTitle
    }
}

public struct ChatCustomWebWidget {
    public let key: AnyHashable
    public let html: String
    public let rules: String
    public let bridgeScript: String
    public let messageHandler: String
    public let width: CGFloat
    public let height: CGFloat
    public let allowsNavigation: (URL?, Bool) -> Bool
    public let resized: (CGFloat) -> Void
    public let activate: () -> [AnyHashable]
    public let release: () -> Void
    public let stateScript: () -> String?
    public let stateChanged: (Any?) -> Void
    public let flushState: () -> Void
    public let snapshot: URL?

    public init(key: AnyHashable, html: String, rules: String, bridgeScript: String, messageHandler: String, width: CGFloat, height: CGFloat, allowsNavigation: @escaping (URL?, Bool) -> Bool, resized: @escaping (CGFloat) -> Void, activate: @escaping () -> [AnyHashable], release: @escaping () -> Void, stateScript: @escaping () -> String? = { nil }, stateChanged: @escaping (Any?) -> Void = { _ in }, flushState: @escaping () -> Void = {}, snapshot: URL? = nil) {
        self.stateScript = stateScript
        self.stateChanged = stateChanged
        self.flushState = flushState
        self.snapshot = snapshot
        self.key = key
        self.html = html
        self.rules = rules
        self.bridgeScript = bridgeScript
        self.messageHandler = messageHandler
        self.width = width
        self.height = height
        self.allowsNavigation = allowsNavigation
        self.resized = resized
        self.activate = activate
        self.release = release
    }

    public static let suspendNotification = Notification.Name("ChatCustomWebWidgetSuspend")
}

public struct ChatCustomActionChipsToggle: Equatable {
    public let isShown: Bool
    public let tap: (NSView) -> Void
    public let menu: (NSView) -> [ContextMenuItem]

    public init(isShown: Bool, tap: @escaping (NSView) -> Void, menu: @escaping (NSView) -> [ContextMenuItem] = { _ in [] }) {
        self.isShown = isShown
        self.tap = tap
        self.menu = menu
    }

    public static func == (lhs: ChatCustomActionChipsToggle, rhs: ChatCustomActionChipsToggle) -> Bool {
        return lhs.isShown == rhs.isShown
    }
}

public struct ChatCustomActionChip: Equatable {
    public enum Style: Equatable {
        case pinned
        case suggested
        case add
    }

    public let id: String
    public let title: String
    public let icon: String
    public let iconFileId: Int64?
    public let style: Style
    public let isRunning: Bool
    public let tap: (NSView) -> Void
    public let menu: (NSView) -> [ContextMenuItem]

    public init(id: String, title: String, icon: String, iconFileId: Int64? = nil, style: Style, isRunning: Bool = false, tap: @escaping (NSView) -> Void, menu: @escaping (NSView) -> [ContextMenuItem] = { _ in [] }) {
        self.id = id
        self.title = title
        self.icon = icon
        self.iconFileId = iconFileId
        self.style = style
        self.isRunning = isRunning
        self.tap = tap
        self.menu = menu
    }

    public static func == (lhs: ChatCustomActionChip, rhs: ChatCustomActionChip) -> Bool {
        return lhs.id == rhs.id && lhs.title == rhs.title && lhs.icon == rhs.icon && lhs.iconFileId == rhs.iconFileId && lhs.style == rhs.style && lhs.isRunning == rhs.isRunning
    }
}

public struct ChatCustomStagedFile: Equatable {
    public let id: Int
    public let url: URL
    public let isImage: Bool
    public let name: String
    public let size: Int64
    public let duration: Double?
    public let media: Media?

    public init(id: Int, url: URL, isImage: Bool, name: String? = nil, size: Int64 = 0, duration: Double? = nil, media: Media? = nil) {
        self.id = id
        self.url = url
        self.isImage = isImage
        self.name = name ?? url.lastPathComponent
        self.size = size
        self.duration = duration
        self.media = media
    }

    public var isLocal: Bool {
        return media == nil
    }

    public static func ==(lhs: ChatCustomStagedFile, rhs: ChatCustomStagedFile) -> Bool {
        if lhs.id != rhs.id || lhs.url != rhs.url || lhs.isImage != rhs.isImage || lhs.name != rhs.name || lhs.size != rhs.size || lhs.duration != rhs.duration {
            return false
        }
        switch (lhs.media, rhs.media) {
        case (nil, nil):
            return true
        case let (lhs?, rhs?):
            return lhs.isEqual(to: rhs)
        default:
            return false
        }
    }
}

public struct ChatCustomActivity: Equatable {
    public enum State: Equatable {
        case running
        case done
        case failed
        case stopped
    }

    public struct Step: Equatable {
        public let icon: String
        public let title: String
        public let detail: String?
        public let start: Int32
        public let end: Int32?
        public let finished: Bool
        public let input: String?
        public let output: String?
        public let progress: String?
        public let fraction: Double?
        public let group: String?

        public init(icon: String, title: String, detail: String?, start: Int32, end: Int32?, finished: Bool, input: String? = nil, output: String? = nil, progress: String? = nil, fraction: Double? = nil, group: String? = nil) {
            self.icon = icon
            self.title = title
            self.detail = detail
            self.start = start
            self.end = end
            self.finished = finished
            self.input = input
            self.output = output
            self.progress = progress
            self.fraction = fraction
            self.group = group
        }

        public var key: String {
            return "\(start)|\(title)"
        }

        public var hasIO: Bool {
            return input?.isEmpty == false || output?.isEmpty == false
        }

        public func with(input: String?, output: String?) -> Step {
            return Step(icon: icon, title: title, detail: detail, start: start, end: end, finished: finished, input: input, output: output, progress: progress, fraction: fraction, group: group)
        }
    }

    public let state: State
    public let headline: String
    public let title: String?
    public let start: Int32
    public let end: Int32?
    public let total: Int
    public let steps: [Step]
    public struct Compaction: Equatable {
        public let count: Int
        public let summary: String
        public let error: String?
        public let earlier: Int
        public let showsEarlier: Bool
        public let concealing: Bool

        public init(count: Int, summary: String, error: String?, earlier: Int = 0, showsEarlier: Bool = false, concealing: Bool = false) {
            self.count = count
            self.summary = summary
            self.error = error
            self.earlier = earlier
            self.showsEarlier = showsEarlier
            self.concealing = concealing
        }
    }

    public let canStop: Bool
    public let canRetry: Bool
    public let hasDetails: Bool
    public let compaction: Compaction?

    public init(state: State, headline: String, title: String?, start: Int32, end: Int32?, total: Int, steps: [Step], canStop: Bool, canRetry: Bool, hasDetails: Bool, compaction: Compaction? = nil) {
        self.state = state
        self.headline = headline
        self.title = title
        self.start = start
        self.end = end
        self.total = total
        self.steps = steps
        self.canStop = canStop
        self.canRetry = canRetry
        self.hasDetails = hasDetails
        self.compaction = compaction
    }

    public static let stopRequest = "stop"
    public static let retryRequest = "retry"
    public static let detailsRequest = "details"
}

public struct ChatThinkingLine {
    public let text: String
    public let peers: [Peer]

    public init(text: String, peers: [Peer]) {
        self.text = text
        self.peers = peers
    }
}

public struct ChatCustomSideAction {
    public enum State: Equatable {
        case ready
        case working
        case done
        case unavailable
    }

    public struct Button {
        public let symbol: String
        public let state: State
        public let label: String
        public let invoke: () -> Void

        public init(symbol: String, state: State, label: String, invoke: @escaping () -> Void) {
            self.symbol = symbol
            self.state = state
            self.label = label
            self.invoke = invoke
        }
    }

    public let buttons: [Button]
    public let menu: () -> [ContextMenuItem]

    public init(buttons: [Button], menu: @escaping () -> [ContextMenuItem] = { [] }) {
        self.buttons = buttons
        self.menu = menu
    }
}

public struct ChatCustomInputChip: Equatable {
    public let id: String
    public let title: String
    public let symbol: String?
    public let isOn: Bool
    public let toggle: (() -> Void)?
    public let menu: () -> [ContextMenuItem]

    public init(id: String, title: String, symbol: String? = nil, isOn: Bool = false, toggle: (() -> Void)? = nil, menu: @escaping () -> [ContextMenuItem] = { [] }) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.isOn = isOn
        self.toggle = toggle
        self.menu = menu
    }

    public static func == (lhs: ChatCustomInputChip, rhs: ChatCustomInputChip) -> Bool {
        return lhs.id == rhs.id && lhs.title == rhs.title && lhs.symbol == rhs.symbol && lhs.isOn == rhs.isOn && (lhs.toggle == nil) == (rhs.toggle == nil)
    }
}

public struct ChatCustomHeaderAction {
    public let icon: () -> CGImage?
    public let accessibilityLabel: String
    public let handler: (_ button: NSView, _ chatView: NSView) -> Void
    public let showsInPlainLayout: Bool

    public init(icon: @escaping () -> CGImage?, accessibilityLabel: String, showsInPlainLayout: Bool = false, handler: @escaping (_ button: NSView, _ chatView: NSView) -> Void) {
        self.icon = icon
        self.accessibilityLabel = accessibilityLabel
        self.showsInPlainLayout = showsInPlainLayout
        self.handler = handler
    }
}

public enum ChatCustomWidgetRequestError: Error {
    case timeout
    case notAllowed
    case failed
}

public extension ChatCustomContentsProtocol {
    var maxReadIndex: MessageIndex? {
        return nil
    }

    var emptyNote: (title: String, text: String)? {
        return nil
    }

    var pasteTokenPattern: NSRegularExpression? {
        return nil
    }

    func pasteToken(for text: String) -> String? {
        return nil
    }

    func pasteTokenInfo(_ token: String) -> (title: String, accessibilityLabel: String, text: String)? {
        return nil
    }

    func webWidget(_ message: Message) -> ChatCustomWebWidget? {
        return nil
    }

    var setupPanel: Signal<ChatCustomSetupPanel?, NoError> {
        return .single(nil)
    }

    var inputCommands: Signal<[BotCommand], NoError>? {
        return nil
    }

    var replyRequest: Signal<MessageId?, NoError> {
        return .single(nil)
    }

    func replyRequestHandled() {
    }

    var inputTextRequest: Signal<String?, NoError> {
        return .single(nil)
    }

    func inputTextRequestHandled() {
    }

    func setReplyAccess(current: @escaping () -> MessageId?, clear: @escaping () -> Void) {
    }

    func focusExternalMessage(_ id: MessageId) -> Bool {
        return false
    }

    func replyPanelTitle(_ id: MessageId) -> String? {
        return nil
    }

    var isWorking: Bool {
        return false
    }

    var thinkingStatus: String? {
        return nil
    }

    var canForwardMessages: Bool {
        return false
    }

    func forwardObject(_ ids: [MessageId]) -> ShareObject? {
        return nil
    }

    func keyboardCallback(messageId: MessageId, data: MemoryBuffer?) -> Bool {
        return false
    }

    func widgetRequest(messageId: MessageId, data: String, completion: @escaping (Result<String?, ChatCustomWidgetRequestError>) -> Void) -> Bool {
        return false
    }

    var widgetMaximumHeight: CGFloat? {
        return nil
    }

    var prefersDictation: Bool {
        return false
    }

    var inputLockedReason: String? {
        return nil
    }

    var inputPlaceholder: String? {
        return nil
    }

    var headerActions: [ChatCustomHeaderAction] {
        return []
    }

    var headerMenuItems: [ContextMenuItem] {
        return []
    }

    var unreadAnchorUpdated: Signal<MessageIndex, NoError> {
        return .never()
    }

    var headerTitleAction: (() -> Void)? {
        return nil
    }

    var headerAvatarBadge: Signal<Int, NoError> {
        return .single(0)
    }

    var pinnedMessages: Signal<[Message], NoError> {
        return .single([])
    }

    var inputChips: Signal<[ChatCustomInputChip], NoError> {
        return .single([])
    }

    var acceptsStagedFiles: Bool {
        return false
    }

    var stagedFiles: Signal<[ChatCustomStagedFile], NoError> {
        return .single([])
    }

    var hasStagedFiles: Bool {
        return false
    }

    func stageFiles(_ urls: [URL]) {
    }

    func removeStagedFile(_ id: Int) {
    }

    func editStagedFile(_ id: Int) {
    }

    func sendStagedFiles(caption: String, replyTo: MessageId?) {
    }

    func stageMedia(_ media: [Media]) -> Bool {
        return false
    }

    func toggleChecklistItem(_ messageId: MessageId, item: Int32) -> Bool {
        return false
    }

    var allowsReplies: Bool {
        return false
    }

    var actionChips: Signal<[ChatCustomActionChip], NoError> {
        return .single([])
    }

    func messageActionChips(_ message: Message) -> [ChatCustomActionChip] {
        return []
    }

    var actionChipsToggle: Signal<ChatCustomActionChipsToggle?, NoError> {
        return .single(nil)
    }

    var kindUpdated: Signal<Void, NoError> {
        return .never()
    }

    var avatarPeer: Peer? {
        return nil
    }

    func authorAvatarPeers(_ message: Message) -> [Peer] {
        return []
    }

    func showsAuthor(_ message: Message) -> Bool {
        return false
    }

    func openAuthor(_ peerId: PeerId) -> Bool {
        return false
    }

    func messageMenuItems(_ message: Message) -> [ContextMenuItem] {
        return []
    }

    func sideAction(_ message: Message) -> ChatCustomSideAction? {
        return nil
    }

    func activity(_ message: Message) -> ChatCustomActivity? {
        return nil
    }

    func dissolvesOnRemoval(_ id: MessageId) -> Bool {
        return false
    }

    func isThinking(_ message: Message) -> Bool {
        return false
    }

    func isStreaming(_ message: Message) -> Bool {
        return false
    }

    func thinkingLine(_ message: Message) -> ChatThinkingLine? {
        return nil
    }

    var headerAgentPeers: [Peer] {
        return []
    }

    func openHeaderProfile(in navigation: NavigationViewController?) -> Bool {
        return false
    }

    var companionPeer: Peer? {
        return nil
    }

    var isAnswering: Bool {
        return false
    }

    func stopAnswering() {
    }
}

public class ChatCustomLinkContent  {
    public var link: String
    public var text: ChatTextInputState
    public var name: String {
        didSet {
            interfaceUpdate?()
        }
    }

    
    public var editName: (()->Void)? = nil
    public var interfaceUpdate:(()->Void)? = nil
    public var saveText:((ChatTextInputState)->Void)? = nil

    public init(link: String, name: String, text: ChatTextInputState) {
        self.link = link
        self.name = name
        self.text = text
    }
}

public enum ChatMode : Equatable {
    public static func == (lhs: ChatMode, rhs: ChatMode) -> Bool {
        switch lhs {
        case .history:
            if case .history = rhs {
                return true
            } else {
                return false
            }
        case .scheduled:
            if case .scheduled = rhs {
                return true
            } else {
                return false
            }
        case .pinned:
            if case .pinned = rhs {
                return true
            } else {
                return false
            }
        case let .thread(mode):
            if case .thread(mode) = rhs {
                return true
            } else {
                return false
            }
        case .customChatContents:
            if case .customChatContents = rhs {
                return true
            } else {
                return false
            }
        case .customLink:
            if case .customLink = rhs {
                return true
            } else {
                return false
            }
        case .preview:
            if case .preview = rhs {
                return true
            } else {
                return false
            }
        }
    }
    
    case history
    case scheduled
    case pinned
    case preview
    case thread(mode: ReplyThreadMode)
    case customChatContents(contents: ChatCustomContentsProtocol)
    case customLink(contents: ChatCustomLinkContent)
    
    public var customChatContents: ChatCustomContentsProtocol? {
        switch self {
        case let .customChatContents(contents):
            return contents
        default:
            return nil
        }
    }
    
    public var customChatLink: ChatCustomLinkContent? {
        switch self {
        case let .customLink(contents):
            return contents
        default:
            return nil
        }
    }

    public var threadMode: ReplyThreadMode? {
        switch self {
        case let .thread(mode):
            return mode
        default:
            return nil
        }
    }
    public var isSavedMessagesThread: Bool {
        switch self {
        case let .thread(mode):
            switch mode {
            case .savedMessages:
                return true
            default:
                return false
            }
        default:
            return false
        }
    }
    public var isSavedMode: Bool {
        switch self {
        case let .thread(mode):
            switch mode {
            case .saved:
                return true
            default:
                return false
            }
        default:
            return false
        }
    }
    
    
    public func activityCategory(_ threadId: Int64?) -> PeerActivitySpace.Category {
        let activityCategory: PeerActivitySpace.Category
        if let threadId {
            activityCategory = .thread(threadId)
        } else {
            activityCategory = .global
        }
        return activityCategory
    }
    
    public var tagMask: MessageTags? {
        switch self {
        case .pinned:
            return .pinned
        default:
            return nil
        }
    }
    
    public var isThreadMode: Bool {
        switch self {
        case let .thread(mode):
            switch mode {
            case .topic, .savedMessages:
                return false
            default:
                return true
            }
        default:
            return false
        }
    }
    public var isTopicMode: Bool {
        switch self {
        case let .thread(mode):
            switch mode {
            case .topic:
                return true
            default:
                return false
            }
        default:
            return false
        }
    }
    
    public var originId: MessageId? {
        switch self {
        case let .thread(mode):
            return mode.originId
        default:
            return nil
        }
    }
}
