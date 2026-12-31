import Foundation
import Strings
import ChatCore
import FoundationUtils
import InputDataUI
import LoomApp
import LoomUI
import TelegramTheme
import TelegramUtils

enum TokenSearchState : Equatable {
    case none
    case from(query: String, complete: Bool)
    case emojiTag(tag: EmojiTag)
}

final class ChatSearchView {
    let presentationView: LoomView
    var onSearch: ((_ event: String, SearchState) -> Void)?
    private weak var handlersWindow: HandlerWindow?
    private var policyRuntime: Rules?
    private var emojiTag: EmojiTag?

    init(frame: CGRect) {
        let document = (try? LoomScreenSource.bundled(id: "chat.header.search-field", bundle: ChatCoreBundle.bundle).bundledDocument()) ?? Document(nodes: [Node(kind: .spacer)])
        presentationView = LoomView(document: document, context: InputDataUIHooks.loomEnvironment(theme)?.context ?? LoomUIContext(theme: .light, localize: localizedString),
                                    initialState: ["width": .double(frame.width), "height": .double(frame.height), "scale": .double(System.backingScale)],
                                    frame: frame, trust: .app, rendersInitially: false)
        presentationView.backgroundToken = "clear"
        presentationView.onWindowWillChange = { [weak self] _ in self?.removeHandlers() }
        presentationView.onWindowChange = { [weak self] _ in if let self, state == .Focus, presentationView.window != nil { takeKeyboard() } }
        presentationView.onEmit = { [weak self] event, _ in self?.report(event) }
    }

    deinit { removeHandlers() }

    var state: SearchFieldState { value("open")?.isTruthy == true ? .Focus : .None }
    var query: String { value("query")?.asString ?? "" }
    var tokens: Value { value("tokens") ?? .list([]) }
    var input: LoomFocusTarget? { presentationView.textInputResponder(id: "search") }
    var isLoading: Bool { get { value("loading")?.isTruthy == true } set { presentationView.set("loading", .bool(newValue)) } }
    var tokenState: TokenSearchState {
        switch value("mode")?.asString {
        case "from": .from(query: value("member")?.asString ?? "", complete: value("complete")?.isTruthy == true)
        case "tag": emojiTag.map { .emojiTag(tag: $0) } ?? .none
        default: .none
        }
    }
    private var isResponder: Bool { value("typing")?.isTruthy == true }

    func updateTheme(_ theme: TelegramPresentationTheme) { if let context = InputDataUIHooks.loomEnvironment(theme)?.context { presentationView.update(theme: context) } }
    private func value(_ name: String) -> Value? { presentationView.value(of: name) }
    private func takeKeyboard() { _ = presentationView.focusField(id: "search") }

    private func report(_ event: String) {
        let value = SearchState(state: state, request: event == "searchState" && state == .None ? nil : query, responder: isResponder)
        switch event {
        case "searchFocus": takeKeyboard()
        case "searchState":
            if state == .None { removeHandlers() }
            onSearch?(event, value)
            if state == .None, isResponder { _ = presentationView.window?.makeFirstResponder(nil) }
        case "searchText":
            onSearch?(event, value)
            if state == .Focus, query.isEmpty, !isResponder { takeKeyboard() }
        default:
            onSearch?(event, value)
            if isResponder { installHandlers() } else { removeHandlers() }
        }
    }

    func change(state: SearchFieldState, _ animated: Bool) {
        _ = presentationView.handle("searchOpen", [.bool(state == .Focus), .bool(animated)])
        if state == .Focus, !isResponder { takeKeyboard() }
    }
    func setWidth(_ width: CGFloat, animated: Bool) {
        guard presentationView.frame.width != width else { return }
        _ = presentationView.handle("searchResize", [.bool(animated)])
        presentationView.setFrameSize(NSSize(width: width, height: presentationView.frame.height))
    }
    func setString(_ string: String) { _ = presentationView.handle("searchQuery", [.string(string)]) }

    private func installHandlers() {
        guard let window = presentationView.window as? HandlerWindow else { return }
        removeHandlers()
        handlersWindow = window
        window.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in self?.presentationView.handle("searchEscape", []) == true ? .invoked : .rejected }
        for key in [KeyboardKey.RightArrow, .LeftArrow, .Tab] { window.set(key, nil, with: self, priority: .modal) { [weak self] _ in self?.state != .Focus ? .rejected : key == .Tab ? .invoked : .invokeNext } }
        window.set(responder: { [weak self] in self?.input }, with: self, priority: .modal, ignoreKeys: [])
    }

    private func removeHandlers() {
        handlersWindow?.removeAllHandlers(for: self)
        handlersWindow = nil
    }

    func searchPolicy(_ event: String, _ arguments: [Value]) -> Value? {
        #if DEBUG
        let shouldReload = true
        #else
        let shouldReload = policyRuntime == nil
        #endif
        if shouldReload, let document = try? LoomScreenSource.bundled(id: "chat.header.search-policy", bundle: ChatCoreBundle.bundle).bundledDocument(), policyRuntime?.document != document {
            policyRuntime = Rules(document: document, libraries: .standard, trust: .app)
        }
        return policyRuntime?.run(event, arguments, reading: "output")
    }

    func initToken(words: String? = nil) {
        _ = presentationView.handle("searchSender", [words.map { .string($0) } ?? .null])
        if !isResponder { takeKeyboard() }
    }

    func completeToken(_ name: String) { _ = presentationView.handle("searchMember", [.string(name)]) }
    func completeEmojiToken(_ tag: EmojiTag) { emojiTag = tag; showToken("tag", animated: true) }
    func cancelEmojiToken(animated: Bool) { showToken("none", animated: animated) }
    private func showToken(_ kind: String, animated: Bool) {
        _ = presentationView.handle("searchToken", [.string(kind)])
        change(state: .Focus, animated)
        onSearch?("searchText", .init(state: state, request: query, responder: true))
    }
}
