import AppKit
import CoreText
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

final class StoryUnsupportedMessageView: Control {
    private struct Link {
        let range: NSRange
        let value: Any
        let title: String
    }

    private let registry: LoomHostText
    private let message: LoomView?
    private var text = NSAttributedString(string: "")
    private var spokenText = ""
    private var links: [Link] = []
    private var interactions = TextViewInteractions()
    private var prepared: LoomHostTextLayout?
    private var contentRevision = 0
    private var accessibilityLinks: [StoryUnsupportedLinkAccessibilityElement] = []
    private var measuredWidth: CGFloat?
    private var tracking: NSTrackingArea?
    private var hoveredLink: Int?
    private var hoverTimer: SwiftSignalKit.Timer?
    private let hoverRequest = MetaDisposable()

    required init(frame frameRect: NSRect) {
        let registry = LoomHostText(limit: 1)
        self.registry = registry
        let libraries = LoomLibraries([])
        if let document = try? LoomScreenSource.bundled(id: "stories.viewer.unsupported-message", bundle: .module).bundledDocument() {
            var theme = LoomTheme.light
            theme.colors["selection"] = presentation.colors.selectText.cgColor
            var context = LoomUIContext(theme: theme, localize: { localizedString($0) })
            context.libraries = libraries
            let view = LoomView(document: document, context: context, frame: .zero, trust: .app, hostTextRegistry: registry)
            view.backgroundToken = "clear"
            message = view
        } else {
            message = nil
        }
        super.init(frame: frameRect)
        if #available(macOS 14.0, *) {
            clipsToBounds = false
            message?.clipsToBounds = false
        }
        if let message {
            addSubview(message)
            message.onEmit = { [weak self] name, arguments in
                guard name == "link", let value = arguments.first?.asString, let id = Int(value) else { return }
                self?.activate(id)
            }
            message.pointerCursor = { [weak self] point in self?.pointerCursor(at: point) }
            message.textMenu = { [weak self] _, request in self?.showMenu(request) }
            message.copyAttributedText = { [weak self] text in self?.interactions.copyAttributedString(text) ?? false }
            libraries.linkValue = { [weak self] value in
                guard let self, let index = Int(value), links.indices.contains(index) else { return nil }
                return links[index].value
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        hoverTimer?.invalidate()
        hoverRequest.dispose()
    }

    func update(_ attributed: NSAttributedString, interactions: TextViewInteractions, width: CGFloat) {
        changeHover(to: nil)
        if text.string != attributed.string {
            message?.clearTextSelection()
        }
        self.interactions = interactions
        message?.nativeParagraphAttributedText = NSAttributedString(attributedString: attributed)
        spokenText = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(attributed))
        var links: [Link] = []
        let shapedText = NSMutableAttributedString(attributedString: attributed)
        let whole = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttribute(.link, in: whole, options: []) { value, range, _ in
            guard let value else { return }
            let title = TGUIKitAccessibility.trimmingTrailingChevron(attributed.attributedSubstring(from: range).string)
            shapedText.addAttribute(.link, value: String(links.count), range: range)
            links.append(Link(range: range, value: value, title: title))
        }
        shapedText.removeAttribute(.cursor, range: whole)
        self.links = links
        contentRevision += 1
        accessibilityLinks = links.enumerated().compactMap { index, link in
            guard !link.title.isEmpty else { return nil }
            return StoryUnsupportedLinkAccessibilityElement(view: self, index: index, title: link.title, revision: contentRevision)
        }
        text = shapedText
        measuredWidth = nil
        resize(to: width)
    }

    func resize(to width: CGFloat) {
        guard measuredWidth != width, let message else { return }
        measuredWidth = width
        var theme = message.theme
        let selectionColor = presentation.colors.selectText.cgColor
        if theme.colors["selection"] != selectionColor {
            theme.colors["selection"] = selectionColor
        }
        let ranges = links.enumerated().map { (range: $0.element.range, target: String($0.offset)) }
        prepared = TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .natural).flatMap {
            LoomHostTextLayout(lines: $0.lines, origins: $0.origins, size: $0.size, lineHeight: $0.lineHeight,
                               string: text, paletteIdentity: theme.identity, supported: true, links: ranges)
        }
        let content: Value
        if let prepared {
            let generation = registry.register("message", prepared)
            content = .list([.record(["text": .string(text.string), "host": .string("message"), "gen": .int(Int(generation))])])
        } else {
            registry.unregister("message")
            content = .list([])
        }
        message.performPresentationUpdate {
            if message.theme.identity != theme.identity {
                message.theme = theme
            }
            setFrameSize(prepared?.size ?? .zero)
            message.frame = bounds.insetBy(dx: -2, dy: -3)
            message.runtime.set("content", content)
        }
    }

    override func viewDidUpdatedInteractivity() {
        super.viewDidUpdatedInteractivity()
        message?.acceptsFocus = userInteractionEnabled
        message?.runtime.set("interactive", .bool(userInteractionEnabled))
        message?.updateNow()
        if !userInteractionEnabled {
            changeHover(to: nil)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .inVisibleRect, .mouseEnteredAndExited], owner: self, userInfo: nil)
        self.tracking = tracking
        addTrackingArea(tracking)
    }

    override func mouseEntered(with event: NSEvent) {
        if let message, let cursor = pointerCursor(at: message.convert(event.locationInWindow, from: nil)) {
            cursor.set()
        }
        super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        changeHover(to: nil)
        super.mouseExited(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { changeHover(to: nil) }
        super.viewWillMove(toWindow: newWindow)
    }

    private func pointerCursor(at point: CGPoint) -> NSCursor? {
        let location = message.map { convert(point, from: $0) } ?? point
        let link = userInteractionEnabled && bounds.contains(location) ? message?.nativeParagraphLink(at: point).flatMap { Int($0.target) } : nil
        changeHover(to: link)
        if let link { interactions.hoverOnLink(.entered(links[link].value)) }
        return link != nil ? .pointingHand : userInteractionEnabled ? .iBeam : nil
    }

    private func changeHover(to id: Int?) {
        guard id != hoveredLink else { return }
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverRequest.set(nil)
        hoveredLink = id
        guard let id, interactions.longHoverOnLink != nil else {
            if id == nil { interactions.hoverOnLink(.exited) }
            return
        }
        let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self] timer in
            guard let self, hoverTimer === timer, hoveredLink == id, links.indices.contains(id) else { return }
            hoverTimer = nil
            guard !contextMenuOnScreen() else {
                changeHover(to: nil)
                return
            }
            let request = interactions.longHoverOnLink?(links[id].value, self)
            if hoveredLink == id {
                hoverRequest.set(request)
            } else {
                request?.dispose()
            }
        }, queue: .mainQueue())
        hoverTimer = timer
        timer.start()
    }

    private func activate(_ id: Int) {
        guard userInteractionEnabled, links.indices.contains(id) else { return }
        if let window, let message,
           let hit = message.nativeParagraphLink(at: message.convert(window.mouseLocationOutsideOfEventStream, from: nil)),
           hit.target == String(id), hit.frame.width >= 1, hit.frame.height >= 1,
           let image = ModalMorphTransition.controlImage(message, rect: hit.frame) {
            ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(message.convert(hit.frame, to: nil)))
        }
        interactions.processURL(links[id].value)
    }

    private func showMenu(_ request: LoomTextMenu) {
        guard userInteractionEnabled else { return }
        let value = request.linkValue
        let resolved = value.flatMap(interactions.resolveLink)
        let title = value.map { interactions.localizeLinkCopy(interactions.makeLinkType(($0, request.linkText ?? ""))) } ?? localizedString("Text.Copy")
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(title, handler: { [weak self] in
            guard let self else { return }
            if let resolved {
                LoomView.copyPlainText(resolved)
            } else if let text = request.attributedText, !interactions.copyAttributedString(text) {
                LoomView.copyPlainText(text.string)
            }
        }, itemImage: TextView.context_copy_animation))
        if resolved == nil, let window = _window, let translate = interactions.translate?(request.text, window) {
            menu.addItem(translate)
        }
        AppMenu.show(menu: menu, event: request.event, for: self)
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && !spokenText.isEmpty
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText.isEmpty ? nil : spokenText }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, userInteractionEnabled, prepared != nil else { return super.accessibilityChildren() }
        return (super.accessibilityChildren() ?? []) + accessibilityLinks
    }

    fileprivate func isCurrent(_ revision: Int) -> Bool { contentRevision == revision }

    fileprivate func activateAccessibilityLink(_ id: Int, revision: Int) -> Bool {
        guard isCurrent(revision), links.indices.contains(id) else { return false }
        interactions.processURL(links[id].value)
        return true
    }

    fileprivate func linkFrame(_ index: Int) -> CGRect? {
        guard let layout = prepared, links.indices.contains(index) else { return nil }
        var frame: CGRect?
        let range = links[index].range
        for (line, origin) in zip(layout.lines, layout.origins) {
            let lineRange = CTLineGetStringRange(line)
            guard let intersection = range.intersection(NSRange(location: lineRange.location, length: lineRange.length)), intersection.length > 0 else { continue }
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, nil, &descent, &leading)
            let start = CTLineGetOffsetForStringIndex(line, intersection.location, nil)
            let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(intersection), nil)
            let rect = CGRect(x: min(start, end) + origin.x, y: origin.y - layout.lineHeight + 2,
                              width: abs(end - start), height: layout.lineHeight + ceil(descent - leading))
            frame = frame.map { $0.union(rect) } ?? rect
        }
        return frame
    }
}

private final class StoryUnsupportedLinkAccessibilityElement: NSAccessibilityElement {
    private weak var view: StoryUnsupportedMessageView?
    private let index: Int
    private let title: String
    private let revision: Int

    init(view: StoryUnsupportedMessageView, index: Int, title: String, revision: Int) {
        self.view = view
        self.index = index
        self.title = title
        self.revision = revision
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { title }
    override func accessibilityParent() -> Any? { view }
    override func isAccessibilityEnabled() -> Bool { view?.isEnabled ?? false }

    override func accessibilityFrame() -> NSRect {
        guard let view, view.isCurrent(revision), let frame = view.linkFrame(index) else { return .zero }
        return NSAccessibility.screenRect(fromView: view, rect: frame)
    }

    override func accessibilityPerformPress() -> Bool {
        view?.activateAccessibilityLink(index, revision: revision) ?? false
    }
}
