import Foundation; import PlatformServices
import ColorPalette
import Colors
import Strings
import TelegramTheme
import LoomCore
import LoomTelegram
import LoomUI
public struct LoomSearchBandStyle {
    let background: PlatformColor?, text: PlatformColor?, ink: PlatformColor?
    public init(background: PlatformColor?, text: PlatformColor?, ink: PlatformColor?) { (self.background, self.text, self.ink) = (background, text, ink) }
}
final class LoomSearchBand {
    let screen: LoomEmbeddedScreen
    var view: any LoomPageView { screen.platformView }
    var height: CGFloat { screen.document.meta["height"]?.asDouble ?? 0 }
    var input: LoomFocusTarget? { view.textInputResponder(id: "editor") }
    var onCancel: (() -> Void)?
    var onQuery: ((String) -> Void)?
    var onHidden: (() -> Void)?
    init?(environment: LoomUIEnvironment) {
        guard let screen = LoomEmbeddedScreen(.bundled(id: "ui.search-band", bundle: .module), environment: environment, account: nil, frame: .zero) else { return nil }
        self.screen = screen
        view.clipsContent(false)
        screen.onEvent = { [weak self] event, values in
            switch event {
            case "cancel": self?.onCancel?()
            case "query": self?.onQuery?(values.first?.asString ?? "")
            default: self?.onHidden?()
            }
        }
    }
    func applyTheme(_ style: LoomSearchBandStyle? = nil) {
        func hex(_ color: PlatformColor?) -> Value { .string(color.flatMap { LoomColorHex.clampedSRGB($0.cgColor) } ?? "") }
        screen.set("embedded", .bool(style != nil))
        screen.set("fill", hex(style?.background))
        screen.set("words", hex(style?.text))
        screen.set("ink", hex(style?.ink))
        view.updateNow()
    }
    func focus() {
        view.updateNow()
        _ = view.focusField(id: "editor", selectAll: false)
    }
}
final class LoomPasteHandlerNode {
    static let top = NSMapTable<AnyObject, LoomPasteHandlerNode>.weakToWeakObjects()
    weak var controller: LoomScreenController?
    var isActive = true
    let previous: (() -> Bool)?
    var previousNode: LoomPasteHandlerNode?
    init(controller: LoomScreenController, previous: (() -> Bool)?, previousNode: LoomPasteHandlerNode?) {
        (self.controller, self.previous, self.previousNode) = (controller, previous, previousNode)
    }
    static func unwindIfTop(_ node: LoomPasteHandlerNode, on window: HandlerWindow?) {
        guard let window, top.object(forKey: window) === node else { return }
        var cursor: LoomPasteHandlerNode? = node
        while let current = cursor, !current.isActive {
            window.pastehandler = current.previous
            cursor = current.previousNode
        }
        if let active = cursor { top.setObject(active, forKey: window) } else { top.removeObject(forKey: window) }
    }
}
private struct LoomMenuAnchor {
    weak var view: PlatformHost?
    let event: PlatformInputEvent
    var glassID: String?
}
private var loomMenuAnchor: LoomMenuAnchor?
extension LoomPageView {
    public func performHeaderAction(_ side: String, navigation: Bool = false, _ action: () -> Void) {
        let id = (navigation ? "navigation.action." : "modal.") + side
        guard let frame = pageRect(id: id, skipHidden: true) else { return action() }
        let previous = loomMenuAnchor
        defer { loomMenuAnchor = previous }
        if let event = ((self as? LoomView)?.activationEvent as LoomInputEvent?)?.platformEvent ?? Platform.current.input.currentEvent,
           event.hostWindow === window, event.kind == .mouseDown || event.kind == .mouseUp, frame.contains(convert(event.locationInWindow, from: nil)) {
            loomMenuAnchor = LoomMenuAnchor(view: self, event: event)
        } else if let center = centeredMenuEvent(in: frame) {
            loomMenuAnchor = LoomMenuAnchor(view: self, event: center)
        }
        if navigation { loomMenuAnchor?.glassID = id }
        action()
    }
    var menuAnchor: (view: PlatformHost, event: PlatformInputEvent, glassID: String?)? {
        guard let anchor = loomMenuAnchor, let window else { return nil }
        if let view = anchor.view, view.hostWindow === window { return (view, anchor.event, anchor.glassID) }
        return anchor.event.hostWindow === window ? (self, anchor.event, nil) : nil
    }
}
extension LoomScreenController {
    private var searchSlot: String? { meta["search"]?.asString }
    private var takesKeys: Bool { document.handlers.contains { $0.name == "key" || $0.name == "fieldKey" } }
    private var takesPaste: Bool { document.handlers.contains { $0.name == "paste" } }
    private var takesSwipes: Bool { document.handlers.contains { $0.name == "swipe" } }
    func syncChrome(animated: Bool) {
        syncSearch(animated: animated)
        syncBarButtons()
        syncSections()
    }
    func updateChromeTheme() {
        refreshSearchBandStyle()
        syncBarButtons(force: true)
        syncSectionsBar()
        sections?.pager.view.update(context: environment.context)
    }
    private func syncSearch(animated: Bool) {
        guard let slot = searchSlot else { return }
        let shown = slotValue(slot)?.isTruthy ?? false
        guard shown != searchShown, let search = searchBand ?? makeSearchBand() else { return }
        searchShown = shown
        insetSectionsForSearch(shown, animated: animated)
        if shown { search.view.isHidden = false }
        layoutSearchBand()
        search.screen.handle("present", [.bool(shown), .bool(contentSectionsBar != nil), .bool(animated)])
        if shown {
            search.focus()
        } else {
            if let window, window.focusTarget === search.input { window.makeFirstResponder(nil) }
            reportQuery("")
        }
    }
    private func makeSearchBand() -> LoomSearchBand? {
        guard let band = LoomSearchBand(environment: environment) else { return nil }
        searchBand = band
        layoutSearchBand()
        band.applyTheme(contentSectionsBar?.searchBandStyle)
        band.screen.set("loading", .bool(searchIsLoading))
        band.view.isHidden = true
        band.onQuery = { [weak self] query in if self?.searchShown == true { self?.reportQuery(query) } }
        band.onCancel = { [weak self] in
            guard let self, let slot = self.searchSlot else { return }
            self.set(slot, .bool(false))
            self.reportQuery("", force: true)
        }
        band.onHidden = { [weak self, weak band] in if self?.searchShown == false { band?.view.isHidden = true } }
        view.addSubview(band.view, positioned: .above, relativeTo: contentSectionsBar?.view ?? sections?.pager.view ?? platformView)
        return band
    }
    func layoutSearchBand() {
        searchBand?.view.frame = sectionsSearchBandFrame(view.bounds.size) ?? NSRect(x: 0, y: contentTopInset, width: view.bounds.width, height: searchBand?.height ?? 0)
    }
    public func refreshSearchBandStyle() { searchBand?.applyTheme(contentSectionsBar?.searchBandStyle) }
    private func reportQuery(_ query: String, force: Bool = false) {
        guard force || query != reportedQuery else { return }
        reportedQuery = query
        handle("search", [.string(query)])
    }
    func handleAnchoredAtClickedPoint(_ name: String, _ arguments: [Value]) {
        guard loomMenuAnchor == nil, let event = Platform.current.input.currentEvent, let view = event.hostWindow?.host(at: event.locationInWindow) else { handle(name, arguments); return }
        loomMenuAnchor = LoomMenuAnchor(view: view, event: event)
        handle(name, arguments)
        loomMenuAnchor = nil
    }
    public func passKey() { platformView?.passEvent() }
    func runKey(_ name: String, send: Bool = false) -> Bool {
        guard takesKeys, let view = platformView else { return false }
        if view.fieldKey(name, send: send) { return true }
        let event = Platform.current.input.currentEvent
        return view.handleTaking("key", [.string(name), LoomPlatformView.keyModifiers(event?.modifiers ?? []), .bool(event?.isARepeat ?? false)])
    }
    func installSwipeHandler() {
        guard takesSwipes, let window else { return }
        if let previous = swipeHandlerWindow, previous !== window { previous.remove(.swipe, of: self) }
        swipeHandlerWindow = window
        window.set(.swipe, with: self, priority: .modal) { [weak self] event in
            guard let self, let direction = Self.swipeDirection(deltaX: event.deltaX), let view = self.platformView else { return .rejected }
            return view.handleTaking("swipe", [.int(direction)]) ? .invoked : .rejected
        }
    }
    static func swipeDirection(deltaX: CGFloat) -> Int? { deltaX > 0 ? -1 : deltaX < 0 ? 1 : nil }
    func removeSwipeHandler() {
        guard takesSwipes, let window = swipeHandlerWindow ?? window else { return }
        swipeHandlerWindow = nil
        window.remove(.swipe, of: self)
    }
    func installPasteHandler() {
        guard takesPaste, pasteWindow == nil, let window else { return }
        let previous = window.pastehandler
        let node = LoomPasteHandlerNode(controller: self, previous: previous, previousNode: LoomPasteHandlerNode.top.object(forKey: window))
        (pasteWindow, pasteNode) = (window, node)
        LoomPasteHandlerNode.top.setObject(node, forKey: window)
        window.pastehandler = { [weak node] in
            if let node, node.isActive, let view = node.controller?.platformView, let text = Platform.current.pasteboard.string(forType: .string), view.paste(text) { return true }
            return previous?() ?? false
        }
    }
    func removePasteHandler() {
        guard let window = pasteWindow, let node = pasteNode else { return }
        node.isActive = false
        (pasteWindow, pasteNode) = (nil, nil)
        LoomPasteHandlerNode.unwindIfTop(node, on: window)
    }
    func installKeyHandlers() {
        guard let window else { return }
        if keyHandlerWindow !== window { removeKeyHandlers() }
        keyHandlerWindow = window
        for (key, name) in installedNavigationKeys {
            window.set(key, nil, with: self, priority: .modal, LoomModals.pageKey(in: window, of: self) { [weak self] _ in
                guard let self, let view = self.platformView else { return .rejected }
                if view.reservesNavigationKey(name) { return .invokeNext }
                if self.runKey(name) { return .invoked }
                return view.keyFieldTakes(key.rawValue) ? .invokeNext : .rejected
            })
        }
        guard takesKeys else { return }
        window.set(.Delete, nil, with: self, priority: .medium, LoomModals.pageKey(in: window, of: self) { [weak self] _ in self?.runKey("delete") == true ? .invoked : .rejected })
        window.set(shortcut: "search_in_chat", with: self, priority: .medium, handler: LoomModals.pageKey(in: window, of: self) { [weak self] _ in self?.runKey("search") == true ? .invoked : .rejected })
        for (key, name) in Self.commandKeys {
            window.set(key, [.command], with: self, priority: .modal, LoomModals.pageKey(in: window, of: self) { [weak self] _ in self?.runKey(name) == true ? .invoked : .rejected })
        }
    }
    func removeKeyHandlers() {
        guard let window = keyHandlerWindow ?? window else { return }
        keyHandlerWindow = nil
        for (key, _) in installedNavigationKeys { window.remove(key, nil, of: self) }
        guard takesKeys else { return }
        window.remove(.Delete, nil, of: self)
        window.remove(shortcut: "search_in_chat", object: self)
        for (key, _) in Self.commandKeys { window.remove(key, [.command], of: self) }
    }
    private var installedNavigationKeys: [(KeyboardKey, String)] { takesKeys ? Self.navigationKeys : Self.focusKeys }
    private static let focusKeys = navigationKeys.filter { [.Tab, .UpArrow, .DownArrow, .LeftArrow, .RightArrow].contains($0.0) }
    private static let navigationKeys: [(KeyboardKey, String)] = [(.UpArrow, "up"), (.DownArrow, "down"), (.LeftArrow, "left"), (.RightArrow, "right"), (.Tab, "tab"), (.PageUp, "pageUp"), (.PageDown, "pageDown"), (.Home, "home"), (.End, "end")]
    private static let commandKeys: [(KeyboardKey, String)] = [KeyboardKey.Zero, .One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine].enumerated().map { ($1, "cmd\($0)") } + [(.R, "cmdR"), (.T, "cmdT")]
}
