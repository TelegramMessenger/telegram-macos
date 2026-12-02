import Cocoa
import TGUIKit
import InputTextView
import SwiftSignalKit

private final class ChatLayerTextMenuState: Disposable {
    private(set) var version: UInt64 = 0
    private(set) var text: NSAttributedString?
    private weak var layout: TextViewLayout?
    private var windowId: ObjectIdentifier?
    weak var presentedMenu: ContextMenu?
    private var disposable: Disposable?
    private var active = false
    private var disposed = false

    func isCurrent(_ version: UInt64) -> Bool {
        return !disposed && self.version == version
    }

    func matches(_ layout: TextViewLayout?) -> Bool {
        guard active, let layout = layout, self.layout === layout, let text = text else { return false }
        return text === layout.attributedString || text.isEqual(to: layout.attributedString)
    }

    func matchesWindow(_ window: NSWindow?) -> Bool {
        return windowId == window.map(ObjectIdentifier.init)
    }

    func cancelIfWindowChanged(_ window: NSWindow?) {
        if active && !matchesWindow(window) { cancel() }
    }

    func begin(_ layout: TextViewLayout, window: NSWindow?) -> UInt64 {
        let version = cancel()
        guard isCurrent(version) else { return version }
        self.layout = layout
        windowId = window.map(ObjectIdentifier.init)
        text = layout.attributedString.copy() as? NSAttributedString
        active = true
        return version
    }

    @discardableResult func cancel() -> UInt64 {
        version &+= 1
        let version = version
        presentedMenu = nil
        clearPending()
        return version
    }

    func cancelIfInvalid(_ layout: TextViewLayout?) {
        if active && !matches(layout) {
            cancel()
        }
    }

    func install(_ disposable: Disposable, version: UInt64) {
        guard isCurrent(version), active else {
            disposable.dispose()
            return
        }
        let previous = self.disposable
        self.disposable = disposable
        previous?.dispose()
    }

    func finish(_ version: UInt64) {
        if isCurrent(version) { clearPending() }
    }

    private func clearPending() {
        let previous = disposable
        let previousText = text
        disposable = nil
        text = nil
        layout = nil
        windowId = nil
        active = false
        previous?.dispose()
        withExtendedLifetime(previousText) {}
    }

    func dispose() {
        disposed = true
        cancel()
    }
}

final class ChatLayerTextNode: ChatLayerNode {
    let drawingLayer = TextViewLayer()
    private var bindingVersion: UInt64 = 0
    private var selectionStart: NSPoint?
    private var pressedLinkRange: NSRange?
    private var pressedFormattedDate: TextViewFormattedDateData?
    private var hoveredLinkRange: NSRange?
    private var menuState: ChatLayerTextMenuState?
    private var linkState: ChatLayerTextLinkState?
    private var hasLinks = false
    private var hasFormattedDates = false
    private var didDrag = false

    private var allowsUnselectedMenu: Bool { textLayout?.mayItems == true && textLayout?.alwaysStaticItems == false && textLayout?.interactions.menuItems != nil }

    var toolTip: String? {
        get { linkState?.toolTip }
        set {
            guard linkState?.toolTip != newValue else { return }
            if linkState == nil { linkState = ChatLayerTextLinkState(node: self) }
            linkState?.toolTip = newValue
            linkState?.synchronizeToolTips(force: true)
        }
    }

    var textLayout: TextViewLayout? { drawingLayer.textLayout }

    override var frame: NSRect {
        get { super.frame }
        set {
            let oldSize = super.frame.size
            super.frame = newValue
            if super.frame.size != oldSize { updateDrawingGeometry() }
        }
    }

    override func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        let previousSize = self.frame.size
        super.updateFrame(frame, transition: transition)
        if self.frame.size != previousSize { updateDrawingGeometry() }
    }

    init(id: AnyHashable) {
        super.init(id: id)
        layer.masksToBounds = false
        layer.addSublayer(drawingLayer)
        drawingLayer.isTextSelectable = false
        accessibilityRole = .staticText
        onPointer = { [weak self] event in self?.handle(event) ?? false }
        onWindowKeyChanged = { [weak self] isKey in
            guard let self else { return }
            self.drawingLayer.isKeyWindow = isKey
            self.menuState?.cancelIfWindowChanged(self.scene?.window)
            self.linkState?.cancelIfWindowChanged()
        }
    }

    func update(_ layout: TextViewLayout?, size: NSSize? = nil, knownHasLinks: Bool? = nil, knownHasFormattedDates: Bool? = nil, frame: NSRect? = nil, transition: ContainedViewLayoutTransition = .immediate) {
        bindingVersion &+= 1
        let version = bindingVersion
        linkState?.cancelIfInvalid(layout)
        guard bindingVersion == version else { return }
        menuState?.cancelIfInvalid(layout)
        guard bindingVersion == version else { return }
        if layout !== textLayout {
            selectionStart = nil
            pressedLinkRange = nil
            pressedFormattedDate = nil
            linkState?.clearPress()
            cursor = .arrow
            leaveLink()
            guard bindingVersion == version else { return }
        }
        hasLinks = knownHasLinks ?? false
        hasFormattedDates = knownHasFormattedDates ?? false
        if (knownHasLinks == nil || knownHasFormattedDates == nil), let text = layout?.attributedString {
            let range = NSRange(location: 0, length: text.length)
            if knownHasFormattedDates != nil {
                text.enumerateAttribute(.link, in: range) { value, _, stop in
                    if value != nil { hasLinks = true; stop.pointee = true }
                }
            } else if knownHasLinks != nil {
                text.enumerateAttribute(TextInputAttributes.formattedDate, in: range) { value, _, stop in
                    if value is TextViewFormattedDateData { hasFormattedDates = true; stop.pointee = true }
                }
            } else {
                text.enumerateAttributes(in: range, options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
                    if attributes[.link] != nil { hasLinks = true }
                    if attributes[TextInputAttributes.formattedDate] is TextViewFormattedDateData { hasFormattedDates = true }
                    if hasLinks && hasFormattedDates { stop.pointee = true }
                }
            }
        }
        drawingLayer.update(layout, size: frame?.size ?? size)
        accessibilityValue = layout.map(\.attributedString).map(TGUIKitAccessibility.spokenText)
        accessibilityRole = accessibilityValue?.isEmpty == false ? .staticText : nil
        let nextFrame = frame ?? NSRect(origin: self.frame.origin, size: drawingLayer.textSize)
        updateFrame(nextFrame, transition: transition)
        acceptsPointerEvents = hasLinks || hasFormattedDates || allowsUnselectedMenu
        if linkState?.toolTip != nil || (hasLinks && (layout?.toolTipRects.isEmpty == false || (linkState != nil && (layout?.interactions.longHoverOnLink != nil || pressedLinkRange != nil)))) {
            if linkState == nil { linkState = ChatLayerTextLinkState(node: self) }
            linkState?.synchronizeToolTips(force: true)
        } else if let state = linkState {
            state.detach()
            guard bindingVersion == version else { return }
            linkState = nil
        }
    }

    private var accessibilityLinkCache: (layout: TextViewLayout, elements: [ChatLayerTextLinkAccessibilityElement])?

    override func accessibilityLinkChildren() -> [Any] {
        guard hasLinks, let layout = textLayout else { return [] }
        if let cache = accessibilityLinkCache, cache.layout === layout { return cache.elements }
        let elements = layout.accessibilityLinks.map { ChatLayerTextLinkAccessibilityElement(node: self, layout: layout, link: $0.link, range: $0.range, text: $0.text) }
        accessibilityLinkCache = (layout, elements)
        return elements
    }

    fileprivate func accessibilityScreenFrame(_ rect: NSRect) -> NSRect {
        guard let scene, let window = scene.window else { return .zero }
        let local = layer.convert(rect, to: scene.root.layer)
        return window.convertToScreen(scene.convert(local, to: nil))
    }

    func synchronizeLinkToolTips(force: Bool) { linkState?.synchronizeToolTips(force: force) }
    func didRemoveLinkToolTips() { linkState?.didRemoveToolTips() }
    func refreshLinkHover(at point: NSPoint) {
        if hasLinks || hasFormattedDates { updateCursor(at: point) }
    }

    func resetInteraction() {
        bindingVersion &+= 1
        let version = bindingVersion
        linkState?.clearPress()
        linkState?.cancel()
        guard bindingVersion == version else { return }
        menuState?.cancel()
        guard bindingVersion == version else { return }
        selectionStart = nil
        pressedLinkRange = nil
        pressedFormattedDate = nil
        didDrag = false
        leaveLink()
        guard bindingVersion == version, hoveredLinkRange == nil else { return }
        cursor = .arrow
    }

    override func updateOwnScale(_ scale: CGFloat) {
        super.updateOwnScale(scale)
        if drawingLayer.contentsScale != scale {
            drawingLayer.contentsScale = scale
            drawingLayer.setNeedsDisplay()
        }
    }

    override func attach(to scene: ChatLayerSceneView?) {
        super.attach(to: scene)
        if scene == nil {
            let version = bindingVersion
            linkState?.detach()
            guard self.scene == nil, bindingVersion == version else { return }
            menuState?.cancel()
        } else if self.scene === scene {
            linkState?.synchronizeToolTips(force: true)
        }
    }

    private func updateDrawingGeometry() {
        let bounds = NSRect(origin: .zero, size: layer.bounds.size)
        drawingLayer.textSize = bounds.size
        drawingLayer.bounds = bounds.insetBy(dx: -2, dy: -3)
        drawingLayer.position = NSPoint(x: bounds.midX, y: bounds.midY)
    }

    private func leaveLink(cancelPreview: Bool = true) {
        let version = bindingVersion
        if cancelPreview { linkState?.cancel() }
        guard bindingVersion == version, hoveredLinkRange != nil else { return }
        hoveredLinkRange = nil
        cursor = .arrow
        textLayout?.interactions.hoverOnLink(.exited)
    }

    private func updateCursor(at point: NSPoint) {
        let version = bindingVersion
        let layout = textLayout
        let date = hasFormattedDates ? layout?.formattedDate(at: point) : nil
        let link = date == nil ? layout?.link(at: point) : nil
        guard bindingVersion == version else { return }
        if hoveredLinkRange != link?.2 {
            leaveLink(cancelPreview: link == nil)
            guard bindingVersion == version, hoveredLinkRange == nil else { return }
            hoveredLinkRange = link?.2
            if let link { layout?.interactions.hoverOnLink(.entered(link.0)) }
            guard bindingVersion == version, hoveredLinkRange == link?.2 else { return }
        }
        if let link, let layout, layout.interactions.longHoverOnLink != nil {
            if linkState == nil { linkState = ChatLayerTextLinkState(node: self) }
            linkState?.synchronizeToolTips(force: false)
            linkState?.hover(link: link.0, range: link.2, layout: layout)
        } else {
            linkState?.cancel()
        }
        guard bindingVersion == version else { return }
        cursor = link == nil && date == nil ? .arrow : .pointingHand
        cursor?.set()
    }

    private func handle(_ event: ChatLayerPointerEvent) -> Bool {
        guard let layout = textLayout else { return false }
        switch event.kind {
        case .entered, .moved:
            updateCursor(at: event.location)
            return false
        case .exited:
            let version = bindingVersion
            leaveLink()
            if bindingVersion == version { cursor = .arrow }
            return false
        case .cancelled:
            selectionStart = nil
            pressedLinkRange = nil
            pressedFormattedDate = nil
            linkState?.clearPress()
            return true
        case .down:
            if event.button == 1 || (event.button == 0 && event.modifiers.contains(.control)) {
                guard let native = event.nativeEvent else { return false }
                return requestMenu(at: event.location, event: native)
            }
            guard event.button == 0 else { return false }
            let index = layout.findIndex(location: event.location)
            guard index >= 0 else { return false }
            let formattedDate = hasFormattedDates ? layout.formattedDate(at: event.location)?.0 : nil
            guard formattedDate != nil || layout.link(at: event.location) != nil else { return false }
            selectionStart = event.location
            didDrag = false
            pressedFormattedDate = formattedDate
            pressedLinkRange = pressedFormattedDate == nil ? layout.link(at: event.location)?.2 : nil
            if pressedLinkRange != nil {
                if linkState == nil { linkState = ChatLayerTextLinkState(node: self) }
                linkState?.beginPress(layout)
            } else {
                linkState?.clearPress()
            }
            return true
        case .dragged:
            guard let start = selectionStart else { return false }
            guard abs(ceil(start.x) - ceil(event.location.x)) > 1 || abs(ceil(start.y) - round(event.location.y)) > 1 else { return true }
            didDrag = true
            return true
        case .up:
            guard selectionStart != nil, event.button == 0 else { return false }
            let matchesPressedLink = linkState?.matchesPress(layout) == true
            linkState?.clearPress()
            let version = bindingVersion
            var clearedPress = false
            defer {
                if !clearedPress, bindingVersion == version {
                    selectionStart = nil
                    pressedLinkRange = nil
                    pressedFormattedDate = nil
                }
            }
            if !didDrag, event.clickCount == 1, let pressedFormattedDate {
                selectionStart = nil
                pressedLinkRange = nil
                self.pressedFormattedDate = nil
                clearedPress = true
                if let date = layout.formattedDate(at: event.location)?.0, date === pressedFormattedDate, let native = event.nativeEvent {
                    presentFormattedDateMenu(date, at: event.location, event: native)
                }
            } else if !didDrag, matchesPressedLink, let link = layout.link(at: event.location), link.2 == pressedLinkRange {
                if let scene, let window = scene.window {
                    let rect = layer.convert(link.3, to: scene.root.layer)
                    if rect.width >= 1, rect.height >= 1, let image = ModalMorphTransition.controlImage(scene, rect: rect) {
                        ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(scene.convert(rect, to: nil)))
                    }
                }
                layout.interactions.processURL(link.0)
            }
            return true
        }
    }

    private func presentFormattedDateMenu(_ date: TextViewFormattedDateData, at point: NSPoint, event: NSEvent) {
        guard let layout = textLayout, let scene, let window = scene.window, !scene.isHiddenOrHasHiddenAncestor, isVisible, isEffectivelyEnabled else { return }
        let version = bindingVersion
        let state: ChatLayerTextMenuState
        if let current = menuState {
            state = current
        } else {
            state = ChatLayerTextMenuState()
            menuState = state
        }
        let menuVersion = state.begin(layout, window: window)
        guard bindingVersion == version, self.scene === scene,
              menuState === state, state.isCurrent(menuVersion) else { return }
        let items = date.contextMenuItems()
        guard bindingVersion == version, self.scene === scene, scene.window === window,
              menuState === state, state.isCurrent(menuVersion),
              !scene.isHiddenOrHasHiddenAncestor, isVisible, isEffectivelyEnabled,
              textLayout?.formattedDate(at: point)?.0 === date else { return }
        guard !items.isEmpty else { state.finish(menuVersion); return }
        let menu = ContextMenu()
        for item in items { menu.addItem(item) }
        state.presentedMenu = menu
        menu.onClose = { [weak state, weak menu] in
            guard let state, let menu, state.isCurrent(menuVersion), state.presentedMenu === menu else { return }
            state.cancel()
        }
        AppMenu.show(menu: menu, event: event, for: scene)
    }

    private func acceptsMenuRequest(_ state: ChatLayerTextMenuState, version: UInt64) -> Bool {
        guard menuState === state, state.isCurrent(version) else { return false }
        guard let scene, !scene.isHiddenOrHasHiddenAncestor, isVisible, isEffectivelyEnabled, textLayout?.mayItems == true, state.matchesWindow(scene.window), state.matches(textLayout) else {
            state.cancel()
            return false
        }
        return true
    }

    private func presentTextMenu(_ menu: ContextMenu, event: NSEvent, state: ChatLayerTextMenuState, version: UInt64) {
        guard acceptsMenuRequest(state, version: version) else { return }
        state.presentedMenu = menu
        menu.onClose = { [weak state, weak menu] in
            guard let state = state, let menu = menu, state.isCurrent(version), state.presentedMenu === menu else { return }
            state.cancel()
        }
        guard let scene else { return }
        AppMenu.show(menu: menu, event: event, for: scene)
    }

    @discardableResult func requestMenu(at location: NSPoint, event: NSEvent) -> Bool {
        let previousState = menuState
        let cancelledVersion = previousState?.cancel()
        guard menuState === previousState, previousState?.version == cancelledVersion else { return true }
        if let layout = textLayout, let scene, !scene.isHiddenOrHasHiddenAncestor, isVisible, isEffectivelyEnabled, layout.mayItems, layer.bounds.contains(location) {
            if (!layout.selectedRange.hasSelectText || layout.selectedRange.range.length == 0) && (!layout.alwaysStaticItems || layout.link(at: location) != nil) {
                layout.selectWord(at: location)
            }
            drawingLayer.setNeedsDisplay()
            if !layout.alwaysStaticItems {
                guard textLayout === layout, menuState === previousState, previousState?.version == cancelledVersion else { return true }
                let state: ChatLayerTextMenuState
                if let current = menuState {
                    state = current
                } else {
                    state = ChatLayerTextMenuState()
                    menuState = state
                }
                let version = state.begin(layout, window: scene.window)
                guard acceptsMenuRequest(state, version: version) else { return true }
                let link = layout.link(at: location)
                guard acceptsMenuRequest(state, version: version) else { return true }
                let items = layout.interactions.menuItems?(link?.1)
                guard acceptsMenuRequest(state, version: version) else { return true }
                let window = layout.interactions.topWindow?() ?? .single(nil)
                guard acceptsMenuRequest(state, version: version) else { return true }
                let disposable: Disposable
                if let items = items {
                    disposable = combineLatest(queue: .mainQueue(), items, window).start(next: { [weak self, weak state] items, topWindow in
                        guard let self = self, let state = state, self.acceptsMenuRequest(state, version: version) else { return }
                        let menu = ContextMenu()
                        for item in items { menu.addItem(item) }
                        menu.topWindow = topWindow
                        self.presentTextMenu(menu, event: event, state: state, version: version)
                    }, completed: { [weak state] in state?.finish(version) })
                } else {
                    disposable = (window |> deliverOnMainQueue).start(next: { [weak self, weak state, weak layout] topWindow in
                        guard let self = self, let state = state, let layout = layout, self.acceptsMenuRequest(state, version: version), let text = state.text else { return }
                        let link = layout.link(at: location)
                        let resolved = link.flatMap { layout.interactions.resolveLink($0.0) }
                        guard self.acceptsMenuRequest(state, version: version) else { return }
                        let title = link.map { layout.interactions.localizeLinkCopy($0.1) } ?? localizedString("Text.Copy")
                        guard self.acceptsMenuRequest(state, version: version) else { return }
                        let copyAction: () -> Void
                        if let resolved = resolved {
                            copyAction = { [weak self] in
                                guard let self = self else { return }
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.declareTypes([.string], owner: self)
                                pb.setString(resolved, forType: .string)
                            }
                        } else {
                            let selection = layout.selectedRange.range
                            let selectedText: NSAttributedString?
                            if selection.location != NSNotFound, selection.location >= 0, selection.length >= 0,
                               selection.location <= text.length, selection.length <= text.length - selection.location {
                                selectedText = text.attributedSubstring(from: selection)
                            } else {
                                selectedText = nil
                            }
                            let copySelection = layout.interactions.copy
                            let copyAttributedString = layout.interactions.copyAttributedString
                            let copyToClipboard = layout.interactions.copyToClipboard
                            copyAction = { [weak self] in
                                guard let self = self else { return }
                                if copySelection?() != true, let selectedText = selectedText {
                                    if copyAttributedString(selectedText) { return }
                                    if let copyToClipboard { copyToClipboard(selectedText.string); return }
                                    let pb = NSPasteboard.general
                                    pb.clearContents()
                                    pb.declareTypes([.string], owner: self)
                                    pb.setString(selectedText.string, forType: .string)
                                }
                            }
                        }
                        let menu = ContextMenu()
                        let copy = ContextMenuItem(title, handler: copyAction, itemImage: TextView.context_copy_animation)
                        menu.addItem(copy)
                        if resolved == nil, let window = self.scene?.window as? Window {
                            if let translate = layout.interactions.translate?(self.effectiveMenuText(layout, snapshot: text), window) {
                                menu.addItem(translate)
                            }
                        }
                        menu.topWindow = topWindow
                        self.presentTextMenu(menu, event: event, state: state, version: version)
                    }, completed: { [weak state] in state?.finish(version) })
                }
                state.install(disposable, version: version)
                return true
            } else {
                layout.selectedRange.range = NSMakeRange(NSNotFound, 0)
                drawingLayer.setNeedsDisplay()
                return false
            }
        } else {
            return false
        }
    }

    private func effectiveMenuText(_ layout: TextViewLayout, snapshot: NSAttributedString) -> String {
        let range = layout.selectedRange.range
        if range.location != NSNotFound, range.location >= 0, range.length >= 0, range.location <= snapshot.length, range.length <= snapshot.length - range.location {
            return snapshot.attributedSubstring(from: range).string
        }
        return snapshot.string
    }

    deinit { menuState?.dispose() }
}

private final class ChatLayerTextLinkAccessibilityElement: NSAccessibilityElement {
    private weak var node: ChatLayerTextNode?
    private weak var layout: TextViewLayout?
    private let link: Any
    private let range: NSRange
    private let text: String

    init(node: ChatLayerTextNode, layout: TextViewLayout, link: Any, range: NSRange, text: String) {
        self.node = node
        self.layout = layout
        self.link = link
        self.range = range
        self.text = text
        super.init()
    }

    override func isAccessibilityElement() -> Bool { return true }
    override func accessibilityRole() -> NSAccessibility.Role? { return .link }
    override func accessibilityLabel() -> String? { return text }
    override func accessibilityParent() -> Any? { return node?.accessibilityContainer() }
    override func isAccessibilityEnabled() -> Bool { return node?.isEffectivelyEnabled ?? false }

    override func accessibilityFrame() -> NSRect {
        guard let node, let layout, node.textLayout === layout, let frame = layout.linkFrame(range) else { return .zero }
        return node.accessibilityScreenFrame(frame)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let node, let layout, node.textLayout === layout else { return false }
        layout.interactions.processURL(link)
        return true
    }
}
