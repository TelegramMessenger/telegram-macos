import PlatformServices; import Foundation
import FoundationUtils; import TelegramTheme
import SwiftSignalKit
import ColorPalette
import LoomUI
import InputDataUI
import LoomCore

public final class ChatListSearchField {
    private static let documentID = "chatlist.search-field"
    private static let bundled: Document = (try? LoomScreenSource.bundled(id: documentID, bundle: .module).bundledDocument()) ?? Document(nodes: [Node(kind: .spacer)])

    let loom: LoomSearchField
    private lazy var chrome: LoomView = loom.makeLoomPresentation(document: Self.bundled)
    private var resolved: Document?
    private var changes: LoomOverrideWatcher.Subscription?
    private let _searchValue = ValuePromise(SearchState(state: .None, request: nil), ignoreRepeated: true)
    private weak var handlersWindow: HandlerWindow?

    public var searchInteractions: SearchInteractions?

    public var externalScroll: ((PlatformInputEvent) -> Void)? {
        didSet { loom.onScroll = externalScroll.map { scroll in { if let event = $0.platformEvent { scroll(event) } } } }
    }

    init(frame frameRect: NSRect) {
        self.loom = LoomSearchField(frame: frameRect, style: Self.currentStyle(), editorOnly: true)
        loom.onWindowDeparture = { [weak self] in self?.removeHandlers() }
        loom.onState = { [weak self] state, request, animated in
            guard let self else { return }
            if state == .none { removeHandlers() }
            publish(SearchState(state: state == .focus ? .Focus : .None, request: request, responder: loom.isResponder)) { $0.stateModified($1, animated) }
        }
        loom.onText = { [weak self] text in
            guard let self else { return }
            publish(SearchState(state: state, request: text, responder: loom.isResponder)) { $0.textModified($1) }
        }
        loom.onResponder = { [weak self] responder in
            guard let self else { return }
            publish(SearchState(state: state, request: loom.query, responder: responder)) { $0.responderModified($1) }
            if responder { installHandlers() } else { removeHandlers() }
        }
    }

    private func publish(_ value: SearchState, _ report: (SearchInteractions, SearchState) -> Void) {
        if let searchInteractions { report(searchInteractions, value) }
        _searchValue.set(value)
    }

    deinit {
        removeHandlers()
    }

    public var searchView: LoomView { chrome }

    func place(_ placement: Double) {
        _ = chrome.handle("searchPlacement", [.double(placement)])
    }

    func attach(_ environment: LoomUIEnvironment) {
        let (document, origin) = environment.resolver.resolve(id: Self.documentID, bundled: Self.bundled)
        let context = LoomSkinHost.style?(Self.documentID, environment.refreshTheme(), origin) ?? environment.context
        if resolved == document { chrome.update(theme: context) }
        else { chrome.update(context: context, document: document); resolved = document }
        changes = changes ?? environment.resolver.directory.map(LoomOverrideWatcher.shared)?.observe(id: Self.documentID, prepare: {}) { [weak self] _ in self?.attach(environment) }
    }

    public var state: SearchFieldState {
        return loom.state == .focus ? .Focus : .None
    }

    public var query: String { loom.query }

    public var isEmpty: Bool { loom.isEmpty }

    public var input: LoomFocusTarget? { loom.textInput }

    public var searchValue: Signal<SearchState, NoError> { _searchValue.get() }

    public var isLoading: Bool { get { loom.isLoading } set { loom.isLoading = newValue } }

    var embeddedInPill: Bool = false {
        didSet {
            guard oldValue != embeddedInPill else { return }
            loom.isLeftOriented = embeddedInPill
            refreshSearchStyle()
        }
    }

    private static func currentStyle() -> LoomSearchField.Style {
        style(SearchTheme(theme.colors.background, theme.search.iconColor, { LoomKeyNames.label(L.chatList.searchPlaceholder) }, theme.search.textColor, theme.search.placeholderColor),
              imageScale: theme.scaleFactor)
    }

    func refreshSearchStyle() {
        var style = Self.currentStyle()
        if embeddedInPill { style.background = PlatformColor.clear.cgColor }
        loom.style = style
    }

    public func change(state: SearchFieldState, _ animated: Bool) {
        loom.change(state: state == .Focus ? .focus : .none, animated: animated)
    }

    public func setString(_ string: String) {
        loom.setString(string)
    }

    public func cancel(_ animated: Bool) {
        loom.cancel(animated)
    }

    public func cancelSearch() {
        loom.cancelSearch()
    }

    public func changeResponder(_ animated: Bool = true) -> Bool {
        if state == .Focus { cancelSearch() } else { change(state: .Focus, animated) }
        return true
    }

    private func installHandlers() {
        guard let window = loom.window as? HandlerWindow else { return }
        removeHandlers()
        handlersWindow = window
        window.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            self.setString("")
            return self.changeResponder() ? .invoked : .rejected
        }
        let arrowHandler: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] _ in
            self?.state == .Focus ? .invokeNext : .rejected
        }
        window.set(.RightArrow, nil, with: self, priority: .modal, arrowHandler)
        window.set(.LeftArrow, nil, with: self, priority: .modal, arrowHandler)
        window.set(responder: { [weak loom] in loom?.textInput }, with: self, priority: .modal, ignoreKeys: [])
    }

    private func removeHandlers() {
        handlersWindow?.removeAllHandlers(for: self)
        handlersWindow = nil
    }

    static func style(_ theme: SearchTheme, imageScale: CGFloat = System.backingScale) -> LoomSearchField.Style {
        return LoomSearchField.Style(background: theme.backgroundColor.cgColor, searchImage: theme.image(.iconSearchField, scale: imageScale), clearImage: theme.image(.iconSearchClear, scale: imageScale), placeholder: theme.placeholder(), textColor: theme.textColor.cgColor, placeholderColor: theme.placeholderColor.cgColor, font: .normal(LoomSkinHost.chat?.fontSize.map { CGFloat($0) } ?? .text), cornerRadius: 15, imageScale: imageScale)
    }
}
