import Cocoa
import LoomCompiler
import LoomCore
import LoomTelegram
import SwiftSignalKit
import XCTest

struct PeerId: Equatable, Hashable {
    let value: Int64
    init(_ value: Int64) { self.value = value }
}

struct MessageId: Equatable, Hashable {
    let value: Int32
    init(_ value: Int32) { self.value = value }
}

struct Message: Equatable {
    let id: MessageId
    let text: String
}

func isEqualMessages(_ lhs: Message, _ rhs: Message) -> Bool {
    lhs == rhs
}

struct SearchMessagesState: Equatable {
    let offset: Int
}

struct Peer: Equatable {
    let id: PeerId
    let title: String
    let isGroup: Bool
    let isSupergroup: Bool
    let isMonoForum: Bool
    var compactDisplayTitle: String { title }
    init(_ id: Int64, _ title: String, isGroup: Bool = true, isSupergroup: Bool = false, isMonoForum: Bool = false) {
        self.id = PeerId(id)
        self.title = title
        self.isGroup = isGroup
        self.isSupergroup = isSupergroup
        self.isMonoForum = isMonoForum
    }
}

enum ChatLocation: Equatable {
    case peer(PeerId)
    var peerId: PeerId {
        switch self {
        case let .peer(id): return id
        }
    }
    var threadId: Int64? { nil }
}

struct ChatLocationUpdate: Equatable {
    let value: ChatLocation
}

enum ChatMode: Equatable {
    case history
    case scheduled
    case pinned
    var isThreadMode: Bool { false }
    var isTopicMode: Bool { false }
}

enum SearchFieldState: Equatable {
    case None
    case Focus
}

struct SearchState: Equatable {
    let state: SearchFieldState
    let request: String
    let responder: Bool
    init(state: SearchFieldState, request: String, responder: Bool = true) {
        self.state = state
        self.request = request
        self.responder = responder
    }
}

struct SearchInteractions {
    let stateModified: (SearchState, Bool) -> Void
    let textModified: (SearchState) -> Void
    let responderModified: (SearchState) -> Void
    init(_ stateModified: @escaping (SearchState, Bool) -> Void, _ textModified: @escaping (SearchState) -> Void, responderModified: @escaping (SearchState) -> Void = { _ in }) {
        self.stateModified = stateModified
        self.textModified = textModified
        self.responderModified = responderModified
    }
}

struct SearchMessagesResultState: Equatable {
    let query: String
    let messages: [Message]
    init(_ query: String, _ messages: [Message]) {
        self.query = query
        self.messages = messages
    }
}

struct EmojiTag: Equatable {
    struct Tag: Equatable {
        let reaction: String
    }
    let tag: Tag
}

enum LocationTag: Equatable {
    case customTag(String, Int?)
}

enum ReactionsMessageAttribute {
    static func messageTag(reaction: String) -> String { reaction }
}

enum TokenSearchState: Equatable {
    case none
    case from(query: String, complete: Bool)
    case emojiTag(tag: EmojiTag)
}

struct ChatSearchFieldToken: Equatable {}

enum ChatPresentationInputQuery: Equatable {
    case mention(query: String, includeRecent: Bool)
}

enum ChatPresentationInputQueryResult: Equatable {
    case searchMessages(([Message], SearchMessagesState?, (SearchMessagesState?) -> Void), [Peer], String)
    case mentions([Peer])

    static func == (lhs: ChatPresentationInputQueryResult, rhs: ChatPresentationInputQueryResult) -> Bool {
        switch (lhs, rhs) {
        case let (.searchMessages(l, lp, lq), .searchMessages(r, rp, rq)):
            return l.0 == r.0 && l.1 == r.1 && lp == rp && lq == rq
        case let (.mentions(l), .mentions(r)):
            return l == r
        default:
            return false
        }
    }
}

enum ChatSearchCountAnimation: Equatable {
    case none
    case appearance
    case text
    init(animated: Bool, previousTotal: Int, total: Int) {
        guard animated, total > 0 else { self = .none; return }
        self = previousTotal == 0 ? .appearance : .text
    }
}

struct ChatSearchRowButton {
    let id: String
    let image: CGImage?
    let enabled: Bool
    let label: String
}

enum ContainedViewLayoutTransition {
    case immediate
    case animated(duration: Double, curve: AnimationCurve)
    enum AnimationCurve {
        case easeOut
    }
    var isAnimated: Bool {
        if case .animated = self { return true }
        return false
    }
}

class View: NSView {}
final class Window: NSWindow {}

extension CGImage {
    var backingSize: NSSize { NSSize(width: width, height: height) }
}

enum FontSize {
    case text
}

extension NSFont {
    static func normal(_ size: FontSize) -> NSFont { NSFont.systemFont(ofSize: 13) }
}

extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.foregroundColor: color, .font: font])
    }
}

final class TextViewLayout {
    let attributedString: NSAttributedString
    private(set) var layoutSize: NSSize = .zero
    init(_ attributedString: NSAttributedString, maximumNumberOfLines: Int = 0) {
        self.attributedString = attributedString
    }
    func measure(width: CGFloat) {
        layoutSize = NSSize(width: CGFloat(attributedString.string.count) * 7, height: 16)
    }
}

struct SearchTheme {
    let backgroundColor: NSColor
    let searchImage: CGImage
    let clearImage: CGImage
    let placeholder: () -> String
    let textColor: NSColor
    let placeholderColor: NSColor
    init(_ backgroundColor: NSColor, _ searchImage: CGImage, _ clearImage: CGImage, _ placeholder: @escaping () -> String, _ textColor: NSColor, _ placeholderColor: NSColor) {
        self.backgroundColor = backgroundColor
        self.searchImage = searchImage
        self.clearImage = clearImage
        self.placeholder = placeholder
        self.textColor = textColor
        self.placeholderColor = placeholderColor
    }
}

struct ThemeColors {
    let grayBackground = NSColor.gray
    let grayText = NSColor.secondaryLabelColor
}

struct ThemeIcons {
    let chat_search_calendar = makeTestIcon()
    let chat_search_cancel = makeTestIcon()
    let chat_search_from = makeTestIcon()
    let chat_search_next = makeTestIcon()
    let chat_search_next_disabled = makeTestIcon()
    let chat_search_prev = makeTestIcon()
    let chat_search_prev_disabled = makeTestIcon()
}

func makeTestIcon() -> CGImage {
    let ctx = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return ctx.makeImage()!
}

final class TelegramPresentationTheme {
    let colors = ThemeColors()
    let icons = ThemeIcons()
    let search = SearchTheme(.gray, makeTestIcon(), makeTestIcon(), { "Search" }, .labelColor, .secondaryLabelColor)
}

var theme = TelegramPresentationTheme()

enum L {
    enum chat {
        static let searchFrom = "From:"
        static func searchCount(_ current: Int, _ total: Int) -> String { "\(current) of \(total)" }
    }
    enum voiceOver {
        static let commonPrevious = "Previous"
        static let commonNext = "Next"
        static let commonCancel = "Cancel"
        static let commonCalendar = "Calendar"
        static let chatSearchByMember = "Search by Member"
    }
}

final class AnalyticsPresentation {
    func end() {}
}

final class AnalyticsContext {
    func beginPresentation() -> AnalyticsPresentation { AnalyticsPresentation() }
}

final class Analytics {
    static let shared = Analytics()
    func captureContext(engine: Any, peerId: PeerId, inherited: AnalyticsContext) -> AnalyticsContext { inherited }
}

enum AppActionKind {
    case featureShowSavedTagsPremiumBoarding
}

enum AppActions {
    static func perform(_ action: AppActionKind, _ context: any AccountContextProtocol, _ payload: (AnalyticsContext, (() -> NSView?)?)) {}
}

protocol AccountContextProtocol: AnyObject {
    var engine: Int { get }
    var peerId: PeerId { get }
    var window: Window { get }
}

final class StubContext: AccountContextProtocol {
    let engine = 0
    let peerId = PeerId(1)
    let window = Window(contentRect: NSMakeRect(0, 0, 600, 400), styleMask: [.titled], backing: .buffered, defer: false)
}

enum ChatNavigationHooks {
    struct Shared {
        var makeCalendarModal: (any AccountContextProtocol, PeerId, Int64?, Date, @escaping (Date) -> Void) -> AnyObject? = { _, _, _, _, _ in nil }
    }
    static let shared = Shared()
}

func showModal(with controller: AnyObject, for window: Window) {}
func closeAllPopovers(for window: Window) {}

struct FocusMessageIdState {}
struct ChatFocusMessageId {
    let messageId: MessageId
}

struct ChatPresentationInterfaceState {
    var peer: Peer?
    var chatLocation: ChatLocation
}

final class ChatInteraction {
    let chatLocation: ChatLocation
    let interactionContext: any AccountContextProtocol
    let mode: ChatMode
    var presentation: ChatPresentationInterfaceState
    var inheritedAnalyticsContext: AnalyticsContext?
    var peerId: PeerId { chatLocation.peerId }
    let loadingMessage = Promise<Bool>(false)
    let locationPromise: ValuePromise<ChatLocationUpdate>
    var chatLocationUpdates: Signal<ChatLocationUpdate, NoError> { locationPromise.get() }
    var movePeerToInput: (Peer) -> Void = { _ in }
    var focusMessageId: (MessageId?, ChatFocusMessageId, FocusMessageIdState) -> Void = { _, _, _ in }
    var updateSearchRequest: (SearchMessagesResultState) -> Void = { _ in }
    var setLocationTag: (LocationTag?) -> Void = { _ in }

    init(chatLocation: ChatLocation, context: any AccountContextProtocol, mode: ChatMode) {
        self.chatLocation = chatLocation
        self.interactionContext = context
        self.mode = mode
        self.presentation = ChatPresentationInterfaceState(peer: nil, chatLocation: chatLocation)
        self.locationPromise = ValuePromise(ChatLocationUpdate(value: chatLocation))
    }

    func captureAnalyticsContext() -> AnalyticsContext { inheritedAnalyticsContext ?? AnalyticsContext() }

    func update(_ f: (ChatPresentationInterfaceState) -> ChatPresentationInterfaceState) {
        presentation = f(presentation)
    }
}

extension ChatPresentationInterfaceState {
    func updatedPeer(_ f: (Peer?) -> Peer?) -> ChatPresentationInterfaceState {
        var copy = self
        copy.peer = f(copy.peer)
        return copy
    }
}

struct ChatSearchInteractions {
    let searchRequest: (String, PeerId?, SearchMessagesState?, [EmojiTag]) -> Signal<([Message], SearchMessagesState?, Int32), NoError>
    let jump: (Message) -> Void
    let cancel: () -> Void
    let calendarAction: (Date) -> Void
}

struct ChatHeaderState {
    enum Main {
        case none
        case search(ChatSearchInteractions, Peer?, String?, [EmojiTag]?, EmojiTag?, ChatLocation)
    }
    let main: Main
}

final class ChatHeaderDocumentView: View {
    let panelAnchor = View()
    func anchor(for key: String, slot: String) -> NSView? { panelAnchor }
}

final class InputContextController {
    var onSearchMessageSelected: ((Message) -> Void)?
}

enum InputContextPosition {
    case below
}

final class InputContextHelper {
    var fullWidthInset: CGFloat = 0
    let controller = InputContextController()
    var shownResults: [ChatPresentationInputQueryResult?] = []
    init(chatInteraction: ChatInteraction, highlightInsteadOfSelect: Bool) {}
    func context(with result: ChatPresentationInputQueryResult?, for container: NSView, relativeView: NSView, position: InputContextPosition, selectIndex: Int?, animated: Bool, inset: CGFloat) {
        shownResults.append(result)
    }
    func updateLayout(animated: Bool) {}
}

final class ChatSearchView: View {
    let tokenPromise = ValuePromise<TokenSearchState>(.none)
    var tokenState: TokenSearchState = .none {
        didSet { tokenPromise.set(tokenState) }
    }
    var searchInteractions: SearchInteractions?
    var isLoading = false
    var searchTheme: SearchTheme = theme.search
    var state: SearchFieldState = .None
    var query: String = ""
    var tokens: [ChatSearchFieldToken] = []
    let input = NSTextField()

    func setString(_ value: String) {
        query = value
        state = .Focus
        searchInteractions?.textModified(SearchState(state: .Focus, request: value, responder: true))
    }

    func initToken() {
        tokenState = .from(query: "", complete: false)
    }

    func completeToken(_ title: String) {
        tokenState = .from(query: title, complete: true)
    }

    func completeEmojiToken(_ tag: EmojiTag) {
        tokenState = .emojiTag(tag: tag)
    }

    func cancelEmojiToken(animated: Bool) {
        if case .emojiTag = tokenState {
            tokenState = .none
        }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {}
    func change(state: SearchFieldState, _ animated: Bool) { self.state = state }
    func change(size: NSSize, animated: Bool) { setFrameSize(size) }
}

final class ChatSearchRowLoomView: View {
    let documentKey = "search"
    let fieldSlot = View()
    var handlers: [LoomChatHeaderAction: () -> Void] = [:]
    let runtime: LoomRuntime
    private var pushPanel: ((Value) -> Void)?

    init(loomDir: URL) throws {
        let source = try String(contentsOf: loomDir.appendingPathComponent("chat.header.search.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var capturePush: ((Value) -> Void)?
        var captureRow: ChatSearchRowLoomView?
        libraries.implementSource("chatHeader.panel") { _, _, push in
            capturePush = push
            return {}
        }
        for action in LoomChatHeaderAction.allCases {
            libraries.implementAction("chatHeader." + action.rawValue) { _, _ in
                captureRow?.handlers[action]?()
            }
        }
        let document = try LoomCompiler.compile(
            source,
            prelude: LoomPrelude.telegram,
            libraries: libraries,
            trust: .app,
            modules: LoomScreenBuild.moduleFiles(root: loomDir)
        )
        self.runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        super.init(frame: NSMakeRect(0, 0, 600, 40))
        captureRow = self
        runtime.activateSources()
        self.pushPanel = capturePush
        runtime.set("width", .double(600))
        _ = runtime.flush()
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateLocalizationAndTheme(theme: TelegramPresentationTheme) {}

    func update(searchWidth: CGFloat, leading: [ChatSearchRowButton], count: (text: String, width: CGFloat, textSize: NSSize, shown: Bool)?, trailing: [ChatSearchRowButton], tokens: [ChatSearchFieldToken] = [], context: (any AccountContextProtocol)? = nil, countAnimation: ChatSearchCountAnimation = .none) {
        var buttons: [Value] = []
        for button in leading + trailing {
            let size = button.image?.backingSize ?? NSSize(width: 20, height: 20)
            buttons.append(.record([
                "id": .string(button.id),
                "icon": .string(""),
                "w": .double(Double(size.width)),
                "h": .double(Double(size.height)),
                "y": .double(10),
                "enabled": .bool(button.enabled),
                "label": .string(button.label),
            ]))
            if button.id == leading.last?.id, let count, count.width > 0 {
                buttons.append(.record([
                    "id": .string("count"),
                    "w": .double(Double(count.width)),
                    "h": .double(20),
                    "fadeIn": .bool(false),
                ]))
            }
        }
        pushPanel?(.record([
            "searchWidth": .double(Double(searchWidth)),
            "buttons": .list(buttons),
            "count": .string(count?.text ?? ""),
            "countX": .double(0),
            "countY": .double(2),
            "countShown": .bool(count?.shown ?? false),
            "countTextFade": .bool(false),
            "tokens": .list([]),
        ]))
        _ = runtime.flush()
    }

    func element(_ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    func tap(_ id: String) throws {
        let target = try XCTUnwrap(element(id))
        XCTAssertFalse(target.style.disabled)
        let action = try XCTUnwrap(target.style.onTap)
        runtime.perform(action: action, on: target)
        _ = runtime.flush()
    }
}

final class ChatSearchTagsLoomView: View {
    let documentKey = "tags"
    func update(tags: [EmojiTag], selected: [EmojiTag], context: any AccountContextProtocol, analyticsContext: AnalyticsContext, callback: @escaping (EmojiTag?) -> Void) {}
    func updateLocalizationAndTheme(theme: TelegramPresentationTheme) {}
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {}
}

enum ChatSearchTagsLoom {
    static func make(_ chatInteraction: ChatInteraction, frame: NSRect, document: ChatHeaderDocumentView? = nil) -> ChatSearchTagsLoomView? { nil }
}

enum ChatHeaderLoomPanels {
    static var makeSearchRowError: Error?
    static func makeSearchRow(_ chatInteraction: ChatInteraction, document: ChatHeaderDocumentView?) -> ChatSearchRowLoomView? {
        do {
            return try ChatSearchRowLoomView(loomDir: URL(fileURLWithPath: __LOOM_DIR__))
        } catch {
            makeSearchRowError = error
            return nil
        }
    }
}

var mentionLookupHook: ((String) -> Signal<(ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?, NoError>)?

func chatContextQueryForSearchMention(chatLocations: [ChatLocation], _ query: ChatPresentationInputQuery, currentQuery: ChatPresentationInputQuery?, context: any AccountContextProtocol, includeSelf: Bool) -> (ChatPresentationInputQuery?, Signal<(ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?, NoError>)? {
    guard case let .mention(text, _) = query, currentQuery != query, let hook = mentionLookupHook else { return nil }
    return (query, hook(text))
}

final class ChatSearchLateResultTests: XCTestCase {
    private func drain(_ seconds: Double = 0.05) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    override func tearDown() {
        mentionLookupHook = nil
        ChatHeaderLoomPanels.makeSearchRowError = nil
        super.tearDown()
    }

    func testLateResultAndLateMentionAfterCancelAreIgnored() throws {
        let context = StubContext()
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(1)), context: context, mode: .history)
        interaction.presentation.peer = Peer(1, "Project Updates", isGroup: true)
        let container = View(frame: NSMakeRect(0, 0, 600, 400))
        let document = ChatHeaderDocumentView(frame: NSMakeRect(0, 0, 600, 40))
        container.addSubview(document)

        var requests: [(String, PeerId?)] = []
        var jumps: [MessageId] = []
        var highlights: [SearchMessagesResultState] = []
        var loadingHistory: [Bool] = []
        var cancellations = 0
        var searchDisposed = 0
        var mentionCreated = 0
        var mentionDisposed = 0
        var searchSubscriber: Subscriber<([Message], SearchMessagesState?, Int32), NoError>?
        var mentionSubscribers: [Subscriber<(ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?, NoError>] = []

        interaction.updateSearchRequest = { highlights.append($0) }
        let loadingDisposable = (interaction.loadingMessage.get() |> deliverOnMainQueue).start(next: { loadingHistory.append($0) })
        defer { loadingDisposable.dispose() }

        mentionLookupHook = { _ in
            Signal { subscriber in
                mentionCreated += 1
                mentionSubscribers.append(subscriber)
                return ActionDisposable { mentionDisposed += 1 }
            }
        }

        var controller: ChatSearchController?
        let operations = ChatSearchInteractions(
            searchRequest: { query, peer, _, _ in
                requests.append((query, peer))
                if query == "late" {
                    return Signal { subscriber in
                        searchSubscriber = subscriber
                        return ActionDisposable { searchDisposed += 1 }
                    }
                }
                return .single(([Message(id: MessageId(1), text: query)], SearchMessagesState(offset: 0), 1))
            },
            jump: { message in jumps.append(message.id) },
            cancel: {
                cancellations += 1
                controller?.remove(animated: false)
            },
            calendarAction: { _ in }
        )

        let state = ChatHeaderState(main: .search(operations, nil, nil, nil, nil, interaction.chatLocation))
        controller = ChatSearchController(interaction, state: state, width: 600, document: document)
        if let error = ChatHeaderLoomPanels.makeSearchRowError {
            XCTFail("Failed to compile chat.header.search.loom: \(error)")
        }
        let search = try XCTUnwrap(controller)
        let row = try XCTUnwrap(search.rowLoom)
        search.updateLayout(size: NSMakeSize(600, 40), transition: .immediate)
        search.applySearchResponder(false)
        search.searchView.setString("late")
        drain(0.45)

        XCTAssertEqual(requests.last?.0, "late")
        XCTAssertNotNil(searchSubscriber)
        XCTAssertFalse(mentionSubscribers.isEmpty)
        XCTAssertEqual(loadingHistory.last, true)
        XCTAssertEqual(searchDisposed, 0)

        let jumpsBeforeClose = jumps.count
        try row.tap("cancel")
        drain(0.05)

        XCTAssertEqual(cancellations, 1)
        XCTAssertEqual(searchDisposed, 1)
        XCTAssertEqual(mentionDisposed, mentionCreated)
        XCTAssertEqual(loadingHistory.last, false)
        XCTAssertEqual(highlights.last, SearchMessagesResultState("", []))

        let highlightsAfterClose = highlights.count
        let loadingAfterClose = loadingHistory.count
        searchSubscriber?.putNext(([Message(id: MessageId(99), text: "Late result")], SearchMessagesState(offset: 0), 1))
        for subscriber in mentionSubscribers {
            subscriber.putNext({ _ in .mentions([Peer(2, "Late Mention")]) })
        }
        drain(0.2)

        XCTAssertEqual(jumps.count, jumpsBeforeClose)
        XCTAssertEqual(highlights.count, highlightsAfterClose)
        XCTAssertEqual(loadingHistory.count, loadingAfterClose)
        XCTAssertEqual(loadingHistory.last, false)
        _ = search
    }

    func testActiveResultJumpsHighlightsAndUpdatesCountInLoomRow() throws {
        let context = StubContext()
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(1)), context: context, mode: .history)
        interaction.presentation.peer = Peer(1, "Project Updates", isGroup: true)
        let container = View(frame: NSMakeRect(0, 0, 600, 400))
        let document = ChatHeaderDocumentView(frame: NSMakeRect(0, 0, 600, 40))
        container.addSubview(document)

        var jumps: [MessageId] = []
        var highlights: [SearchMessagesResultState] = []
        var searchSubscriber: Subscriber<([Message], SearchMessagesState?, Int32), NoError>?

        interaction.updateSearchRequest = { highlights.append($0) }

        let operations = ChatSearchInteractions(
            searchRequest: { _, _, _, _ in
                Signal { subscriber in
                    searchSubscriber = subscriber
                    return EmptyDisposable
                }
            },
            jump: { message in jumps.append(message.id) },
            cancel: {},
            calendarAction: { _ in }
        )

        let state = ChatHeaderState(main: .search(operations, nil, nil, nil, nil, interaction.chatLocation))
        let search = try XCTUnwrap(ChatSearchController(interaction, state: state, width: 600, document: document))
        let row = try XCTUnwrap(search.rowLoom)
        search.updateLayout(size: NSMakeSize(600, 40), transition: .immediate)
        search.searchView.setString("found")
        drain(0.45)

        let messages = [Message(id: MessageId(7), text: "found 1"), Message(id: MessageId(8), text: "found 2")]
        searchSubscriber?.putNext((messages, SearchMessagesState(offset: 0), 2))
        drain(0.1)

        XCTAssertEqual(jumps, [MessageId(7)])
        XCTAssertEqual(highlights.last, SearchMessagesResultState("found", messages))
        XCTAssertNotNil(row.element("count"))
        XCTAssertEqual(row.element("count")?.style.accessibilityLabel, "1 of 2")
        search.remove(animated: false)
    }
}
