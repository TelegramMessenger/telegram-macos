import Foundation; import PlatformServices
import ColorPalette
import LoomAppKit; import FoundationUtils; import Colors
import Strings
import TelegramTheme
import LoomCore
import LoomTelegram
import LoomUI
public extension LoomSearchField.Style {
    init(_ theme: SearchTheme<CGImage>) {
        self.init(background: theme.backgroundColor.cgColor, searchImage: theme.searchImage, clearImage: theme.clearImage,
                  placeholder: theme.placeholder(), textColor: theme.textColor.cgColor, placeholderColor: theme.placeholderColor.cgColor,
                  font: .normal(.text), cornerRadius: 15, imageScale: System.backingScale)
    }
}
public struct LoomSearchBandStyle {
    let background: PlatformColor?, search: SearchTheme<CGImage>?, ink: PlatformColor?
    public init(background: PlatformColor?, search: SearchTheme<CGImage>?, ink: PlatformColor?) { (self.background, self.search, self.ink) = (background, search, ink) }
}
final class LoomSearchBand {
    private let screen: LoomEmbeddedScreen
    private let environment: LoomUIEnvironment
    private let editor: LoomView
    private let editorDocument: Document
    private var resolved: Document?
    private static let editorID = "ui.search-editor"
    let field: LoomSearchField
    var view: LoomView { screen.view }
    var height: CGFloat { screen.document.meta["height"]?.asDouble ?? 0 }
    var onCancel: (() -> Void)?
    var onQuery: ((String) -> Void)?
    init?(environment: LoomUIEnvironment) {
        guard let screen = LoomEmbeddedScreen(.bundled(id: "ui.search-band", bundle: .module), environment: environment, account: nil, frame: .zero),
              let document = try? LoomScreenSource.bundled(id: Self.editorID, bundle: .module).bundledDocument() else { return nil }
        (self.screen, self.environment, editorDocument) = (screen, environment, document)
        field = LoomSearchField(frame: .zero, style: .init(presentation.search), editorOnly: true)
        field.clearAccessibilityLabel = localizedString("VoiceOver.Search.Clear")
        editor = field.makeLoomPresentation(document: document)
        screen.view.addSubview(editor)
        screen.view.onHostLayout = { [weak self] in self?.layoutEditor() }
        screen.view.onFrameSizeChange = { [weak self] _, _ in self?.view.needsLayout = true }
        screen.onEvent = { [weak self] event, _ in if event == "cancel" { self?.onCancel?() } }
        field.onState = { [weak self] _, request, _ in self?.onQuery?(request ?? "") }
        field.onText = { [weak self] text in
            guard let self else { return }
            self.onQuery?(text)
            if self.field.state == .focus, self.field.query.isEmpty, let window = self.field.window, window.firstResponder !== self.field.textInput {
                window.makeFirstResponder(self.field.textInput)
            }
        }
        field.onEditCommand = { [weak self] in
            guard $0 == .cancel else { return false }
            self?.onCancel?()
            return true
        }
        field.onCancel = { [weak self] in self?.field.cancelSearch() }
    }
    func applyTheme(_ style: LoomSearchBandStyle? = nil) {
        let (document, origin) = environment.resolver.resolve(id: Self.editorID, bundled: editorDocument)
        editor.update(context: LoomSkinHost.style?(Self.editorID, environment.context, origin) ?? environment.context, document: resolved == document ? nil : document)
        resolved = document
        field.style = .init(style?.search ?? presentation.search)
        field.clearAccessibilityLabel = localizedString("VoiceOver.Search.Clear")
        view.runtime.set("embedded", .bool(style != nil))
        view.runtime.set("fill", .string(style?.background.flatMap { LoomColorHex.clampedSRGB($0.cgColor) } ?? ""))
        view.runtime.set("ink", .string(style?.ink.flatMap { LoomColorHex.clampedSRGB($0.cgColor) } ?? ""))
        view.updateNow()
        layoutEditor()
    }
    func focus() {
        layoutEditor()
        field.change(state: .focus, animated: false)
        _ = view.window?.makeFirstResponder(field.textInput)
    }
    private func layoutEditor() { editor.frame = view.element(id: "field").map { view.rect(of: $0) } ?? .zero }
}
final class LoomPasteHandlerNode {
    static let top = NSMapTable<Window, LoomPasteHandlerNode>.weakToWeakObjects()
    weak var controller: LoomScreenController?
    var isActive = true
    let previous: (() -> Bool)?
    var previousNode: LoomPasteHandlerNode?
    init(controller: LoomScreenController, previous: (() -> Bool)?, previousNode: LoomPasteHandlerNode?) {
        (self.controller, self.previous, self.previousNode) = (controller, previous, previousNode)
    }
    static func unwindIfTop(_ node: LoomPasteHandlerNode, on window: Window?) {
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
}
private var loomMenuAnchor: LoomMenuAnchor?
extension LoomView {
    var menuAnchor: (view: PlatformHost, event: PlatformInputEvent)? {
        guard let anchor = loomMenuAnchor, let window else { return nil }
        if let view = anchor.view, view.hostWindow === window { return (view, anchor.event) }
        return anchor.event.hostWindow === window ? (self, anchor.event) : nil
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
        guard let slot = searchSlot, let view = loomView else { return }
        let shown = view.runtime.value(of: slot)?.isTruthy ?? false
        guard shown != searchShown, let search = searchBand ?? makeSearchBand() else { return }
        searchShown = shown
        searchAnimationGeneration += 1
        let generation = searchAnimationGeneration, band = search.view, target = searchBandFrame(shown: shown), inContent = contentSectionsBar?.contentHeight != nil
        insetSectionsForSearch(shown, animated: animated)
        band.layer?.removeAnimation(forKey: "opacity")
        band.layer?.removeAnimation(forKey: "position")
        band.layer?.stopLoomMotion()
        if shown {
            if inContent { band.frame = target }
            band.isHidden = false
            if inContent {
                band.layer?.opacity = 1
                if animated { LoomHostMotion.host.play("searchShow", [], [.play("search.band", on: band.layer, flippedParent: band.superview?.isFlipped ?? true)]) }
            } else {
                band._change(pos: target.origin, animated: animated)
            }
            search.focus()
        } else {
            let finish = { [weak self, weak band] (_: Bool) in
                guard self?.searchAnimationGeneration == generation, self?.searchShown == false else { return }
                band?.isHidden = true
                if inContent { band?.layer?.opacity = 1 }
            }
            if inContent { band._change(opacity: 0, animated: animated, completion: finish) }
            else { band._change(pos: target.origin, animated: animated, completion: finish) }
            search.field.change(state: .none, animated: animated)
            reportQuery("")
        }
    }
    private func makeSearchBand() -> LoomSearchBand? {
        guard let band = LoomSearchBand(environment: environment) else { return nil }
        searchBand = band
        band.view.frame = searchBandFrame(shown: false)
        band.applyTheme(contentSectionsBar?.searchBandStyle)
        band.field.isLoading = searchIsLoading
        band.view.isHidden = true
        band.onQuery = { [weak self] query in if self?.searchShown == true { self?.reportQuery(query) } }
        band.onCancel = { [weak self] in
            guard let self, let slot = self.searchSlot else { return }
            self.set(slot, .bool(false))
            self.reportQuery("", force: true)
        }
        view.addSubview(band.view, positioned: .above, relativeTo: contentSectionsBar?.view ?? sections?.pager.view ?? loomView)
        return band
    }
    func layoutSearchBand() { searchBand?.view.frame = searchBandFrame(shown: searchShown) }
    private func searchBandFrame(shown: Bool) -> NSRect {
        let frame = sectionsSearchBandFrame(view.bounds.size) ?? NSRect(x: 0, y: contentTopInset, width: view.bounds.width, height: searchBand?.height ?? 0)
        return shown ? frame : frame.offsetBy(dx: 0, dy: -frame.height)
    }
    public func refreshSearchBandStyle() { searchBand?.applyTheme(contentSectionsBar?.searchBandStyle) }
    private func reportQuery(_ query: String, force: Bool = false) {
        guard force || query != reportedQuery else { return }
        reportedQuery = query
        handle("search", [.string(query)])
    }
    func handleAnchoredAtClickedControl(_ name: String) {
        guard let event = Platform.current.input.currentEvent, let window = loomView?.window, event.hostWindow === window, let content = window.contentView else { handleAnchored(name, to: nil); return }
        var anchor = content.hitTest(content.convert(event.locationInWindow, from: nil))
        while let view = anchor, !(view is LoomAttributedText) { anchor = view.superview }
        handleAnchored(name, to: anchor)
    }
    func handleAnchored(_ name: String, _ arguments: [Value] = [], to view: PlatformHost?) {
        guard let view, let event = Platform.current.input.currentEvent else { handle(name, arguments); return }
        loomMenuAnchor = LoomMenuAnchor(view: view, event: event)
        handle(name, arguments)
        loomMenuAnchor = nil
    }
    public func passKey() { loomView?.passEvent() }
    func runKey(_ name: String, send: Bool = false) -> Bool {
        guard takesKeys, let view = loomView else { return false }
        if view.fieldKey(name, send: send) { return true }
        let event = Platform.current.input.currentEvent
        return view.handleTaking("key", [.string(name), LoomView.keyModifiers(event?.modifiers ?? []), .bool(event?.isARepeat ?? false)])
    }
    func installSwipeHandler() {
        guard takesSwipes, let window else { return }
        if let previous = swipeHandlerWindow, previous !== window { previous.remove(object: self, for: .swipe) }
        swipeHandlerWindow = window
        window.set(mouseHandler: { [weak self] event in
            guard let self, let direction = Self.swipeDirection(deltaX: event.deltaX), let view = self.loomView else { return .rejected }
            return view.handleTaking("swipe", [.int(direction)]) ? .invoked : .rejected
        }, with: self, for: .swipe, priority: .modal)
    }
    static func swipeDirection(deltaX: CGFloat) -> Int? { deltaX > 0 ? -1 : deltaX < 0 ? 1 : nil }
    func removeSwipeHandler() {
        guard takesSwipes, let window = swipeHandlerWindow ?? window else { return }
        swipeHandlerWindow = nil
        window.remove(object: self, for: .swipe)
    }
    func installPasteHandler() {
        guard takesPaste, pasteWindow == nil, let window else { return }
        let previous = window.pastehandler
        let node = LoomPasteHandlerNode(controller: self, previous: previous, previousNode: LoomPasteHandlerNode.top.object(forKey: window))
        (pasteWindow, pasteNode) = (window, node)
        LoomPasteHandlerNode.top.setObject(node, forKey: window)
        window.pastehandler = { [weak node] in
            if let node, node.isActive, let view = node.controller?.loomView, let text = Platform.current.pasteboard.string(forType: .string), view.paste(text) { return true }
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
        if let previous = keyHandlerWindow, previous !== window { removeKeyHandlers(from: previous) }
        keyHandlerWindow = window
        if !takesKeys, document.hasKeyFields {
            for key in Self.keyFieldKeys {
                window.set(handler: { [weak self] _ in self?.passToKeyField(key) ?? .rejected }, with: self, for: key, priority: .modal, modifierFlags: nil)
            }
        }
        guard takesKeys else { return }
        window.set(handler: { [weak self] _ in self?.runKey("delete") == true ? .invoked : .rejected }, with: self, for: .Delete, priority: .medium, modifierFlags: nil)
        window.set(shortcut: "search_in_chat", with: self, priority: .medium) { [weak self] _ in self?.runKey("search") == true ? .invoked : .rejected }
        for (key, name) in Self.navigationKeys {
            window.set(handler: { [weak self] _ in guard let self else { return .rejected }; return self.runKey(name) ? .invoked : self.passToKeyField(key) }, with: self, for: key, priority: .modal, modifierFlags: nil)
        }
        for (key, name) in Self.commandKeys {
            window.set(handler: { [weak self] _ in self?.runKey(name) == true ? .invoked : .rejected }, with: self, for: key, priority: .modal, modifierFlags: [.command])
        }
    }
    func removeKeyHandlers() {
        guard let window = keyHandlerWindow ?? window else { return }
        keyHandlerWindow = nil
        removeKeyHandlers(from: window)
    }
    private func removeKeyHandlers(from window: Window) {
        if !takesKeys, document.hasKeyFields {
            for key in Self.keyFieldKeys { window.remove(object: self, for: key) }
        }
        guard takesKeys else { return }
        window.remove(object: self, for: .Delete)
        window.remove(shortcut: "search_in_chat", object: self)
        for (key, _) in Self.navigationKeys { window.remove(object: self, for: key) }
        for (key, _) in Self.commandKeys { window.remove(object: self, for: key, modifierFlags: [.command], forceCheckFlags: true) }
    }
    private func passToKeyField(_ key: KeyboardKey) -> KeyHandlerResult { loomView?.keyFieldTakes(key.rawValue) == true ? .invokeNext : .rejected }
    private static let keyFieldKeys: [KeyboardKey] = LoomView.keyFieldKeyCodes.compactMap(KeyboardKey.init(rawValue:))
    private static let navigationKeys: [(KeyboardKey, String)] = [(.UpArrow, "up"), (.DownArrow, "down"), (.LeftArrow, "left"), (.RightArrow, "right"), (.Tab, "tab"), (.PageUp, "pageUp"), (.PageDown, "pageDown"), (.Home, "home"), (.End, "end")]
    private static let commandKeys: [(KeyboardKey, String)] = [KeyboardKey.Zero, .One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine].enumerated().map { ($1, "cmd\($0)") } + [(.R, "cmdR"), (.T, "cmdT")]
}
