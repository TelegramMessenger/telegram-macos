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
    private(set) var awaitsSkin = true
    private let _searchValue = ValuePromise(SearchState(state: .None, request: nil), ignoreRepeated: true)
    private weak var handlersWindow: HandlerWindow?

    public var searchInteractions: SearchInteractions?

    public var externalScroll: ((PlatformInputEvent) -> Void)? {
        didSet { loom.onScroll = externalScroll.map { scroll in { if let event = $0.platformEvent { scroll(event) } } } }
    }

    init(frame frameRect: NSRect, searchTheme: SearchTheme?, imageScale: CGFloat) {
        self.searchTheme = searchTheme
        self.searchImageScale = imageScale
        self.loom = LoomSearchField(frame: frameRect, style: Self.style(searchTheme ?? presentation.search, imageScale: imageScale), editorOnly: true)
        loom.onWindowDeparture = { [weak self] in
            self?.removeHandlers()
        }
        loom.onState = { [weak self, weak loom] state, request, animated in
            guard let self, let loom else { return }
            let value = SearchState(state: state == .focus ? .Focus : .None, request: request, responder: loom.isResponder)
            if state == .none { self.removeHandlers() }
            self.searchInteractions?.stateModified(value, animated)
            self._searchValue.set(value)
        }
        loom.onText = { [weak self, weak loom] text in
            guard let self, let loom else { return }
            let value = SearchState(state: self.state, request: text, responder: loom.isResponder)
            self.searchInteractions?.textModified(value)
            self._searchValue.set(value)
        }
        loom.onResponder = { [weak self, weak loom] responder in
            guard let self, let loom else { return }
            let value = SearchState(state: self.state, request: loom.query, responder: responder)
            self.searchInteractions?.responderModified(value)
            self._searchValue.set(value)
            if responder { self.installHandlers() } else { self.removeHandlers() }
        }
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
        if case .userPreludeFallback = origin { awaitsSkin = true } else { awaitsSkin = false }
    }

    public var state: SearchFieldState {
        return loom.state == .focus ? .Focus : .None
    }

    public var query: String { loom.query }

    public var isEmpty: Bool { loom.isEmpty }

    public var input: LoomFocusTarget? { loom.textInput }

    public var searchValue: Signal<SearchState, NoError> {
        return _searchValue.get()
    }

    public var isLoading: Bool {
        get { loom.isLoading }
        set { loom.isLoading = newValue }
    }

    var embeddedInPill: Bool = false {
        didSet {
            guard oldValue != embeddedInPill else { return }
            loom.isLeftOriented = embeddedInPill
            refreshSearchStyle()
        }
    }

    private func refreshSearchStyle() {
        var style = ChatListSearchField.style(searchTheme ?? presentation.search, imageScale: searchImageScale)
        if embeddedInPill { style.background = PlatformColor.clear.cgColor }
        loom.style = style
    }

    public var searchImageScale: CGFloat = System.backingScale

    public var searchTheme: SearchTheme? {
        didSet { refreshSearchStyle() }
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
        if state == .Focus {
            cancelSearch()
        } else {
            change(state: .Focus, animated)
        }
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
        window.set(responder: { [weak loom] () -> LoomFocusTarget? in
            return loom?.textInput
        }, with: self, priority: .modal, ignoreKeys: [])
    }

    private func removeHandlers() {
        guard let window = handlersWindow else { return }
        window.removeAllHandlers(for: self)
        handlersWindow = nil
    }

    static func style(_ theme: SearchTheme, imageScale: CGFloat = System.backingScale) -> LoomSearchField.Style {
        return LoomSearchField.Style(background: theme.backgroundColor.cgColor, searchImage: theme.image(.iconSearchField, scale: imageScale), clearImage: theme.image(.iconSearchClear, scale: imageScale), placeholder: theme.placeholder(), textColor: theme.textColor.cgColor, placeholderColor: theme.placeholderColor.cgColor, font: .normal(LoomSkinHost.chat?.fontSize.map { CGFloat($0) } ?? .text), cornerRadius: 15, imageScale: imageScale)
    }
}
