import Cocoa
import TGUIKit
import SwiftSignalKit
import ColorPalette
import LoomUI

public final class ChatListSearchField: View {
    private let loom: LoomSearchView
    private let _searchValue = ValuePromise(SearchState(state: .None, request: nil), ignoreRepeated: true)
    private weak var handlersWindow: Window?

    public var searchInteractions: SearchInteractions?

    public var externalScroll: ((NSEvent) -> Void)? {
        didSet { loom.onScroll = externalScroll }
    }

    required public init(frame frameRect: NSRect) {
        self.loom = LoomSearchView(frame: NSRect(origin: .zero, size: frameRect.size), style: ChatListSearchField.style(presentation.search, imageScale: System.backingScale))
        self.searchImageScale = System.backingScale
        super.init(frame: frameRect)
        loom.autoresizingMask = [.width, .height]
        addSubview(loom)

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

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        removeHandlers()
    }

    public var searchView: NSView { loom }

    public var state: SearchFieldState {
        return loom.state == .focus ? .Focus : .None
    }

    public var query: String { loom.query }

    public var isEmpty: Bool { loom.isEmpty }

    public var input: NSTextView { loom.textInput }

    public var searchValue: Signal<SearchState, NoError> {
        return _searchValue.get()
    }

    public var isLoading: Bool {
        get { loom.isLoading }
        set { loom.isLoading = newValue }
    }

    public var searchImageScale: CGFloat = System.backingScale

    var cornerRadius: CGFloat = 15 {
        didSet {
            guard oldValue != cornerRadius else { return }
            loom.style.cornerRadius = cornerRadius
        }
    }

    public var searchTheme: SearchTheme? {
        didSet {
            if let searchTheme {
                loom.style = ChatListSearchField.style(searchTheme, imageScale: searchImageScale, cornerRadius: cornerRadius)
            }
        }
    }

    public func setBorder(color: NSColor, width: CGFloat) {
        let layer = searchView.layer
        layer?.borderWidth = width
        layer?.borderColor = color.cgColor
    }

    public func change(state: SearchFieldState, _ animated: Bool) {
        if state == .Focus { isHidden = false }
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

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: searchView, frame: size.bounds)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if searchView.frame.size != newSize { searchView.frame = bounds }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { removeHandlers() }
    }

    private func installHandlers() {
        guard let window = window as? Window else { return }
        removeHandlers()
        handlersWindow = window
        window.set(escape: { [weak self] _ -> KeyHandlerResult in
            guard let self else { return .rejected }
            self.setString("")
            return self.changeResponder() ? .invoked : .rejected
        }, with: self, priority: .modal)
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            return self?.state == .Focus ? .invokeNext : .rejected
        }, with: self, for: .RightArrow, priority: .modal)
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            return self?.state == .Focus ? .invokeNext : .rejected
        }, with: self, for: .LeftArrow, priority: .modal)
        window.set(responder: { [weak loom] () -> NSResponder? in
            return loom?.textInput
        }, with: self, priority: .modal)
    }

    private func removeHandlers() {
        guard let window = handlersWindow else { return }
        window.removeAllHandlers(for: self)
        window.removeObserver(for: self)
        handlersWindow = nil
    }

    static func style(_ theme: SearchTheme, imageScale: CGFloat = System.backingScale, cornerRadius: CGFloat = 15) -> LoomSearchView.Style {
        return LoomSearchView.Style(background: theme.backgroundColor.cgColor, searchImage: theme.searchImage, clearImage: theme.clearImage, placeholder: theme.placeholder(), textColor: theme.textColor, placeholderColor: theme.placeholderColor, font: .normal(.text), cornerRadius: cornerRadius, imageScale: imageScale)
    }
}
