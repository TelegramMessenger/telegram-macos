import Cocoa
import ColorPalette
import Strings
import ChatCore
import LoomAppKit; import FoundationUtils
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TelegramUtils

enum TokenSearchState : Equatable {
    case none
    case from(query: String, complete: Bool)
    case emojiTag(tag: EmojiTag)
}

final class ChatSearchView: NSObject {
    private static let editorPolicy = (try? LoomScreenSource.bundled(id: "chat.header.search-editor-policy", bundle: ChatCoreBundle.bundle).bundledDocument()) ?? Document(nodes: [Node(kind: .spacer)])

    let field: LoomSearchField
    let startTextInset: CGFloat = 25
    var searchInteractions: SearchInteractions?
    private weak var handlersWindow: Window?
    private var policyRuntime: LoomRuntime?
    private(set) var tokens = Value.list([])
    private var tokensWidth: CGFloat = 0
    let tokenPromise: ValuePromise<TokenSearchState> = ValuePromise(.none, ignoreRepeated: true)
    var tokenState: TokenSearchState = .none {
        didSet { updateTokens(); tokenPromise.set(tokenState) }
    }

    var searchTheme: SearchTheme? {
        didSet { field.style = .init(searchTheme ?? presentation.search); field.clearAccessibilityLabel = localizedString("VoiceOver.Search.Clear") }
    }
    var state: SearchFieldState { field.state == .focus ? .Focus : .None }
    var query: String { field.query }
    var window: NSWindow? { field.window }
    var isLoading: Bool { get { field.isLoading } set { field.isLoading = newValue } }
    var placeholderTextInset: CGFloat { startTextInset + tokensWidth }

    lazy var presentationView: LoomView = {
        let document = (try? LoomScreenSource.bundled(id: "chat.header.search-field", bundle: ChatCoreBundle.bundle).bundledDocument()) ?? Document(nodes: [Node(kind: .spacer)])
        return field.makeLoomPresentation(document: document)
    }()

    init(frame: NSRect) {
        field = LoomSearchField(frame: frame, style: .init(presentation.search), editorOnly: true)
        super.init()
        field.installEditorPolicy(Self.editorPolicy)
        field.clearAccessibilityLabel = localizedString("VoiceOver.Search.Clear")
        field.onWindowDeparture = { [weak self] in self?.removeHandlers() }
        field.onState = { [weak self] _, request, animated in
            guard let self else { return }
            let value = SearchState(state: self.state, request: request, responder: self.field.isResponder)
            if value.state == .None { self.removeHandlers() }
            self.searchInteractions?.stateModified(value, animated)
            self.updateClearButton()
        }
        field.onText = { [weak self] text in
            guard let self else { return }
            self.searchInteractions?.textModified(SearchState(state: self.state, request: text, responder: self.field.isResponder))
            if self.state == .Focus, self.query.isEmpty, let window = self.window, window.firstResponder !== self.field.textInput {
                window.makeFirstResponder(self.field.textInput)
            }
            if self.searchPolicy("fieldTracksSender", [.string(self.tokenMode), .bool(self.fromToken.complete)])?.isTruthy == true {
                self.tokenState = .from(query: self.query, complete: false)
            }
            self.updateClearButton()
        }
        field.onResponder = { [weak self] responder in
            guard let self else { return }
            self.searchInteractions?.responderModified(SearchState(state: self.state, request: self.query, responder: responder))
            if responder { self.installHandlers() } else { self.removeHandlers() }
        }
        field.onCommand = { [weak self] selector in
            guard let self else { return false }
            if selector == #selector(NSResponder.cancelOperation(_:)) { return self.escape() }
            guard selector == #selector(NSResponder.deleteBackward(_:)) else { return false }
            let command = self.searchPolicy("fieldCommand", [.bool(true), .string(self.query), .string(self.tokenMode)])?.asString
            if command == "cancel" { self.cancelSearch() }
            return command == "cancel" || command == "swallow"
        }
        field.onCancel = { [weak self] in self?.cancelSearch() }
    }

    deinit { removeHandlers() }

    func change(state: SearchFieldState, _ animated: Bool) { field.change(state: state == .Focus ? .focus : .none, animated: animated) }
    func setString(_ string: String) { _ = field.textInput; field.setString(string) }

    private func escape() -> Bool {
        setString("")
        if state == .Focus { cancelSearch() } else { change(state: .Focus, true) }
        return true
    }

    private func installHandlers() {
        guard let window = window as? Window else { return }
        removeHandlers()
        handlersWindow = window
        window.set(escape: { [weak self] _ in self?.escape() == true ? .invoked : .rejected }, with: self, priority: .modal)
        window.set(handler: { [weak self] _ in self?.state == .Focus ? .invokeNext : .rejected }, with: self, for: .RightArrow, priority: .modal)
        window.set(handler: { [weak self] _ in self?.state == .Focus ? .invokeNext : .rejected }, with: self, for: .LeftArrow, priority: .modal)
        window.set(responder: { [weak self] in self?.field.textInput }, with: self, priority: .modal)
    }

    private func removeHandlers() {
        guard let window = handlersWindow else { return }
        window.removeAllHandlers(for: self)
        window.removeObserver(for: self)
        handlersWindow = nil
    }

    func searchPolicy(_ event: String, _ arguments: [Value]) -> Value? {
        let shouldReload = {
            #if DEBUG
            return true
            #else
            return policyRuntime == nil
            #endif
        }()
        if shouldReload, let document = try? LoomScreenSource.bundled(id: "chat.header.search-policy", bundle: ChatCoreBundle.bundle).bundledDocument(), policyRuntime?.document != document {
            policyRuntime = LoomRuntime(document: document, libraries: .standard, trust: .app)
        }
        guard let policyRuntime, policyRuntime.handle(event, arguments) else { return nil }
        return policyRuntime.value(of: "output")
    }

    private var tokenMode: String {
        switch tokenState { case .none: "none"; case .from: "from"; case .emojiTag: "tag" }
    }
    private var fromToken: (name: String, complete: Bool) {
        if case let .from(name, complete) = tokenState { return (name, complete) }
        return ("", false)
    }

    private func updateTokens() {
        let (member, complete) = fromToken
        if case let .record(layout)? = searchPolicy("fieldTokens", [.record([
            "mode": .string(tokenMode), "complete": .bool(complete), "from": .string("\(L.chat.searchFrom) "), "member": .string(member),
            "start": .double(startTextInset + 10), "height": .double(presentationView.frame.height), "scale": .double(System.backingScale),
        ])]) {
            tokensWidth = layout["inset"]?.asFiniteDouble ?? 0
            tokens = layout["tokens"] ?? .list([])
        }
        field.hasTokens = tokenState != .none
        field.tokensWidth = tokensWidth
        updateClearButton()
    }

    private func updateClearButton() {
        field.isClearHidden = !(searchPolicy("fieldClear", [.bool(state == .Focus), .bool(field.isEmpty)])?.isTruthy == true)
    }

    func cancelSearch() {
        let (name, complete) = fromToken
        switch searchPolicy("fieldCancel", [.string(tokenMode), .string(name), .bool(complete), .string(query)])?.asString {
        case "clear": setString(""); return
        case "clearSender": setString(""); tokenState = .from(query: "", complete: false)
        case "sender": tokenState = .from(query: "", complete: false)
        case "remove": tokenState = .none
        default: field.cancelSearch(); return
        }
        searchInteractions?.textModified(.init(state: state, request: query, responder: true))
    }

    func initToken() { tokenState = .from(query: "", complete: false); setString(""); change(state: .Focus, false) }
    func completeToken(_ name: String) { tokenState = .from(query: name, complete: true); setString("") }
    func completeEmojiToken(_ tag: EmojiTag) { tokenState = .emojiTag(tag: tag); change(state: .Focus, true); searchInteractions?.textModified(.init(state: state, request: query, responder: true)) }
    func cancelEmojiToken(animated: Bool) { tokenState = .none; change(state: .Focus, animated); searchInteractions?.textModified(.init(state: state, request: query, responder: true)) }
}
