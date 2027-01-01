import PlatformServices; import Foundation
import FoundationUtils
import SwiftSignalKit
import LoomUI
import InputDataUI
import LoomApp; import LoomCore

public final class ChatListSearchField {
    private static let documentID = "chatlist.search-field"
    private static let bundled: Document = (try? LoomScreenSource.bundled(id: documentID, bundle: .module).bundledDocument()) ?? Document(nodes: [Node(kind: .spacer)])

    let page: LoomApplicationPage
    public var searchView: any LoomPageView { page.platformView }
    private var resolved: Document?
    private var changes: LoomOverrideWatcher.Subscription?
    private let _searchValue = ValuePromise(SearchState(state: .None, request: nil), ignoreRepeated: true)
    private weak var handlersWindow: HandlerWindow?

    public var searchInteractions: SearchInteractions?
    public var externalScroll: ((PlatformInputEvent) -> Void)?

    init(frame: NSRect) {
        page = LoomApplicationPage(id: Self.documentID, document: Self.bundled, context: LoomUIContext(theme: .light, localize: localizedString),
                                   initialState: ["width": .double(frame.width), "height": .double(frame.height)], frame: frame, trust: .app)
        page.startSources()
        searchView.backgroundToken = "clear"
        searchView.onHostScrollWheel = { [weak self] event in
            guard let scroll = self?.externalScroll else { return false }
            if let event = event.platformEvent { scroll(event) }
            return true
        }
        searchView.onWindowWillChange = { [weak self] _ in self?.removeHandlers() }
        searchView.onWindowChange = { [weak self] _ in if let self, state == .Focus, searchView.window != nil { takeKeyboard() } }
        page.onEvent = { [weak self] event, values in self?.report(event, animated: values.first?.isTruthy == true) }
    }

    private func report(_ event: String, animated: Bool) {
        guard event != "searchFocus" else { return takeKeyboard() }
        let value = SearchState(state: state, request: event == "searchState" && state == .None ? nil : query, responder: isResponder)
        if event == "searchResponder", isResponder { installHandlers() } else if !isResponder || state == .None { removeHandlers() }
        switch event {
        case "searchState":
            searchInteractions?.stateModified(value, animated)
            if state == .None, isResponder { _ = searchView.window?.makeFirstResponder(nil) }
        case "searchText":
            searchInteractions?.textModified(value)
            if state == .Focus, query.isEmpty, !isResponder { takeKeyboard() }
        default: searchInteractions?.responderModified(value)
        }
        _searchValue.set(value)
    }

    deinit { removeHandlers() }

    func place(_ placement: Double, hint: String) {
        page.handle("searchPlacement", [.double(placement), .string(hint)])
    }

    func attach(_ environment: LoomUIEnvironment) {
        let (document, origin) = environment.resolver.resolve(id: Self.documentID, bundled: Self.bundled)
        let context = LoomSkinHost.style?(Self.documentID, environment.refreshTheme(), origin) ?? environment.context
        if resolved == document { page.update(context: context, themeOnly: true) }
        else { page.reload(context: context, document: document); resolved = document }
        changes = changes ?? environment.resolver.directory.map(LoomOverrideWatcher.shared)?.observe(id: Self.documentID, prepare: {}) { [weak self] _ in self?.attach(environment) }
    }

    public var state: SearchFieldState { page.value(of: "open")?.isTruthy == true ? .Focus : .None }
    public var query: String { page.value(of: "query")?.asString ?? "" }
    public var isEmpty: Bool { query.isEmpty }
    public var input: LoomFocusTarget? { searchView.textInputResponder(id: "search") }
    public var searchValue: Signal<SearchState, NoError> { _searchValue.get() }
    public var isLoading: Bool {
        get { page.value(of: "loading")?.isTruthy == true }
        set { page.set(["loading": .bool(newValue)]) }
    }
    private var isResponder: Bool { page.value(of: "typing")?.isTruthy == true }

    private func takeKeyboard() { _ = searchView.focusField(id: "search", selectAll: false) }

    public func change(state: SearchFieldState, _ animated: Bool) {
        guard state != self.state else { return }
        page.handle("searchOpen", [.bool(state == .Focus), .bool(animated)])
        if state == .Focus { takeKeyboard() }
    }

    public func setString(_ string: String) { page.handle("searchQuery", [.string(string)]) }

    public func cancel(_ animated: Bool) { change(state: .None, animated) }
    public func cancelSearch() { query.isEmpty ? cancel(true) : setString("") }
    func toggle() { state == .Focus ? cancelSearch() : change(state: .Focus, true) }

    private func installHandlers() {
        guard let window = searchView.window as? HandlerWindow else { return }
        removeHandlers()
        handlersWindow = window
        window.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in
            self?.setString("")
            self?.toggle()
            return self == nil ? .rejected : .invoked
        }
        [.RightArrow, .LeftArrow].forEach {
            window.set($0, nil, with: self, priority: .modal) { [weak self] _ in self?.state == .Focus ? .invokeNext : .rejected }
        }
        window.set(responder: { [weak self] in self?.input }, with: self, priority: .modal, ignoreKeys: [])
    }

    private func removeHandlers() {
        handlersWindow?.removeAllHandlers(for: self)
        handlersWindow = nil
    }
}
