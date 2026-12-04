import AppKit
import CoreText
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

final class StoryCaptionTextView: Control {
    private static let fallbackDocument = Document(
        state: [StateSlot(name: "content", initial: .list([])), StateSlot(name: "interactive", initial: .bool(true))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)]), Expr(code: [.slot(1), .unary(.not)]), Expr(code: [.local(0)])],
        actions: [Action(ops: [.emit(name: "link", args: [3])])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)), Prop(.paddingH, .constant(.int(2))), Prop(.paddingV, .constant(.int(3))),
            Prop(.selectable, .expr(1)), Prop(.disabled, .expr(2)), Prop(.accessibilityRole, .constant(.string("none"))),
            Prop(.onLink, .action(0)),
        ])],
        meta: LoomRecord(["background": .string("clear"), "structuralAnimation": .int(0)])
    )

    private static func captionDocument() -> Document {
        (try? LoomScreenSource.bundled(id: "stories.viewer.caption-text", bundle: .module).bundledDocument()) ?? fallbackDocument
    }

    let content: StoryCaptionContent
    private let lineLimit: Int?
    private let reserve: CGFloat
    private var measuredWidth: CGFloat
    private var surface: StoryCaptionSurface
    private let paragraphPresentation: StoryCaptionSurface.Presentation
    private let spoilerColor: NSColor
    private let selectionColor: NSColor
    private let registry = LoomHostText(limit: 1)
    private var loom: LoomView?
    private var attachmentContainer: View?
    private var dustViews: [InvisibleInkDustView] = []
    private var revealOverlay: StoryCaptionTextView?
    private var tracking: NSTrackingArea?
    private var hoveredLink: String?
    private var hoverTimer: SwiftSignalKit.Timer?
    private let hoverRequest = MetaDisposable()
    private var handledLink = false
    private var linkReleasePoint: CGPoint?

    var interactions = TextViewInteractions()
    var lineCount: Int { surface.shape.lines.count }
    private var selection: String? { loom?.selectedText }
    private var hiddenSpoilerRects: [CGRect] { paragraphPresentation.spoilersVisible ? [] : surface.spoilerRects }
    private var spoken: String? {
        let string = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(content.displayed))
        return string.isEmpty ? nil : string
    }

    init(frame: CGRect, content: StoryCaptionContent, shape: TextSystem.AttributedParagraphShape, width: CGFloat,
         lineLimit: Int?, reserve: CGFloat = 0, selectionColor: NSColor, spoilerColor: NSColor, revealOnly: Bool = false) {
        self.content = content
        self.lineLimit = lineLimit
        self.reserve = reserve
        measuredWidth = width
        self.selectionColor = selectionColor
        self.spoilerColor = spoilerColor.withAlphaComponent(1)
        let paragraphPresentation = StoryCaptionSurface.Presentation()
        self.paragraphPresentation = paragraphPresentation
        surface = StoryCaptionSurface(content: content, shape: shape, presentation: paragraphPresentation, revealOnly: revealOnly)
        super.init(frame: frame)
        if #available(macOS 14.0, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        let document = Self.captionDocument()
        let libraries = LoomLibraries([])
        var theme = LoomTheme.light
        theme.colors["selection"] = selectionColor.cgColor
        theme.hostTextContentFilter = contentFilter
        var context = LoomUIContext(theme: theme, localize: { localizedString($0) })
        context.libraries = libraries
        let loom = LoomView(document: document, context: context, frame: bounds.insetBy(dx: -2, dy: -3), trust: .app, hostTextRegistry: registry)
        self.loom = loom
        loom.backgroundToken = "clear"
        if #available(macOS 14.0, *) { loom.clipsToBounds = true }
        loom.layer?.masksToBounds = true
        loom.nativeParagraphAttributedText = content.original
        paragraphPresentation.hasSelection = { [weak loom] in loom?.selectedText != nil }
        libraries.linkValue = { [weak self] target in self?.linkValue(target) }
        loom.onEmit = { [weak self] action, args in
            guard action == "link", let target = args.first?.asString else { return }
            self?.activateLink(target)
        }
        loom.copyAttributedText = { [weak self] selected in
            guard let self else { return false }
            return interactions.copy?() == true || interactions.copyAttributedString(selected)
        }
        loom.textMenu = { [weak self] _, request in self?.openMenu(request) }
        loom.pointerCursor = { [weak self] point in
            guard let self, let loom = self.loom else { return nil }
            return cursor(at: convert(point, from: loom))
        }
        addSubview(loom)
        publish()
        if !revealOnly { updateDust() }
    }

    required init(frame: CGRect) { fatalError("Caption content is required") }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        hoverTimer?.invalidate()
        hoverRequest.dispose()
    }

    private var contentFilter: LoomHostTextContentFilter? {
        let filter = presentation.contentFilter
        return filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA)
    }

    private func publish() {
        guard let loom else { return }
        var theme = loom.theme
        let filter = contentFilter
        let refreshTheme = theme.hostTextContentFilter?.id != filter?.id
        if refreshTheme { theme.hostTextContentFilter = filter }
        let spans: Value
        if let hosted = surface.hosted, content.shaped.length > 0 {
            let generation = registry.register("caption", hosted.withPaletteIdentity(theme.identity))
            spans = .list([.record(["text": .string(content.displayed.string), "host": .string("caption"), "gen": .int(Int(generation))])])
        } else {
            registry.unregister("caption")
            spans = .list([])
        }
        loom.performPresentationUpdate {
            if refreshTheme { loom.theme = theme }
            setFrameSize(surface.shape.size)
            loom.frame = bounds.insetBy(dx: -2, dy: -3)
            loom.runtime.set("content", spans)
            loom.updateNow()
        }
    }

    func resize(_ width: CGFloat) {
        let width = width == 0 ? measuredWidth : width
        if measuredWidth != width {
            measuredWidth = width
            let shape = content.measure(width: width, lineLimit: lineLimit, reserve: reserve)
            surface = StoryCaptionSurface(content: content, shape: shape, presentation: paragraphPresentation)
            publish()
            updateDust()
        } else if loom?.theme.hostTextContentFilter?.id != contentFilter?.id {
            publish()
        }
    }

    func addEmbeddedLayer(_ mark: CALayer) {
        let container: View
        if let attachmentContainer {
            container = attachmentContainer
        } else {
            container = View(frame: bounds)
            container.isEventLess = true
            if #available(macOS 14.0, *) { container.clipsToBounds = false }
            container.layer?.masksToBounds = false
            container.layer?.contentsScale = backingScaleFactor
            addSubview(container, positioned: .above, relativeTo: loom)
            attachmentContainer = container
        }
        container.layer?.addSublayer(mark)
        updateEmbeddedVisibility()
    }

    override func layout() {
        super.layout()
        attachmentContainer?.frame = bounds
        updateDust()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        attachmentContainer?.layer?.contentsScale = backingScaleFactor
        if loom?.theme.hostTextContentFilter?.id != contentFilter?.id { publish() }
    }

    private func linkValue(_ target: String) -> Any? {
        guard let index = Int(target), content.links.indices.contains(index) else { return nil }
        return content.links[index].value
    }

    private func nativeLink(at point: CGPoint) -> (target: String, frame: CGRect)? {
        guard let loom else { return nil }
        return loom.nativeParagraphLink(at: loom.convert(point, from: self))
    }

    private func activateLink(_ target: String) {
        guard let value = linkValue(target) else { return }
        handledLink = true
        if let window, let loom, let linkReleasePoint,
           let hit = loom.nativeParagraphLink(at: loom.convert(linkReleasePoint, from: nil)), hit.target == target {
            let frame = convert(hit.frame, from: loom)
            if frame.width >= 1, frame.height >= 1, let image = ModalMorphTransition.controlImage(self, rect: frame) {
                ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(convert(frame, to: nil)))
            }
        }
        interactions.processURL(value)
    }

    private func formattedDate(at point: CGPoint) -> TextViewFormattedDateData? {
        surface.formattedDate(at: point, in: content.displayed)
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spoken != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spoken }

    private lazy var accessibilityLinks = content.links.compactMap { link in
        link.title.isEmpty ? nil : StoryCaptionLinkAccessibilityElement(owner: self, link: link)
    }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, userInteractionEnabled else { return super.accessibilityChildren() }
        return (super.accessibilityChildren() ?? []) + accessibilityLinks
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) { return !TGUIKitAccessibility.isEnabled || userInteractionEnabled }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    fileprivate func accessibilityLinkFrame(_ range: NSRange) -> CGRect? { surface.frame(for: range) }

    override func viewDidUpdatedInteractivity() {
        super.viewDidUpdatedInteractivity()
        loom?.acceptsFocus = userInteractionEnabled
        loom?.runtime.set("interactive", .bool(userInteractionEnabled))
        loom?.updateNow()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return loom != nil && hit === loom ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        if !event.modifierFlags.contains(.shift) {
            window?.makeFirstResponder(nil)
        }
        if userInteractionEnabled, let loom {
            loom.mouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if userInteractionEnabled, let loom {
            cursor(at: convert(event.locationInWindow, from: nil))?.set()
            loom.mouseDragged(with: event)
        } else {
            super.mouseDragged(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard userInteractionEnabled, let loom, let window = _window else {
            super.mouseUp(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if hiddenSpoilerRects.contains(where: { $0.contains(point) }) {
            revealSpoilers()
            return
        }
        if let code = surface.codeHeaders.first(where: { $0.rect.contains(point) }) {
            interactions.copyToClipboard?(content.codeText(from: code.firstLine))
            showModalText(for: window, text: localizedString("Share.Link.Copied"))
            return
        }
        if event.clickCount == 1, selection == nil, let date = formattedDate(at: point) {
            let items = date.contextMenuItems()
            if !items.isEmpty {
                let menu = ContextMenu()
                for item in items { menu.addItem(item) }
                AppMenu.show(menu: menu, event: event, for: self)
            }
            return
        }
        handledLink = false
        let previousReleasePoint = linkReleasePoint
        linkReleasePoint = event.locationInWindow
        defer { linkReleasePoint = previousReleasePoint }
        loom.mouseUp(with: event)
        if !handledLink, selection == nil, event.clickCount == 1 {
            super.mouseUp(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if userInteractionEnabled, let loom {
            loom.rightMouseDown(with: event)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if userInteractionEnabled, let loom {
            loom.mouseMoved(with: event)
        } else {
            super.mouseMoved(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        if userInteractionEnabled {
            cursor(at: convert(event.locationInWindow, from: nil))?.set()
        } else {
            super.mouseEntered(with: event)
        }
    }

    override func mouseExited(with event: NSEvent) {
        if userInteractionEnabled {
            cursor(at: convert(event.locationInWindow, from: nil))?.set()
        } else {
            super.mouseExited(with: event)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { changeHover(to: nil) }
        super.viewWillMove(toWindow: newWindow)
    }

    private func cursor(at point: CGPoint) -> NSCursor? {
        guard userInteractionEnabled else { return nil }
        guard visibleRect.contains(point), mouseInside() else {
            interactions.hoverOnLink(.exited)
            changeHover(to: nil)
            return .arrow
        }
        if hiddenSpoilerRects.contains(where: { $0.contains(point) }) || surface.codeHeaders.contains(where: { $0.rect.contains(point) }) || formattedDate(at: point) != nil {
            changeHover(to: nil)
            return .pointingHand
        }
        if let link = nativeLink(at: point), let value = linkValue(link.target) {
            interactions.hoverOnLink(.entered(value))
            changeHover(to: link.target)
            return .pointingHand
        }
        interactions.hoverOnLink(.exited)
        changeHover(to: nil)
        return .iBeam
    }

    private func changeHover(to target: String?) {
        guard target != hoveredLink else { return }
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverRequest.set(nil)
        hoveredLink = target
        guard let target, interactions.longHoverOnLink != nil else { return }
        let timer = SwiftSignalKit.Timer(timeout: 1, repeat: false, completion: { [weak self] timer in
            guard let self, hoverTimer === timer, hoveredLink == target, let value = linkValue(target) else { return }
            hoverTimer = nil
            guard !contextMenuOnScreen() else { changeHover(to: nil); return }
            let request = interactions.longHoverOnLink?(value, self)
            if hoveredLink == target { hoverRequest.set(request) } else { request?.dispose() }
        }, queue: .mainQueue())
        hoverTimer = timer
        timer.start()
    }

    private func updateDust() {
        let rects = hiddenSpoilerRects
        while dustViews.count > rects.count { dustViews.removeLast().removeFromSuperview() }
        while dustViews.count < rects.count {
            let dust = InvisibleInkDustView()
            dustViews.append(dust)
            addSubview(dust)
        }
        for (dust, rect) in zip(dustViews, rects) {
            dust.update(size: rect.size, color: spoilerColor, textColor: spoilerColor, rects: [rect.size.bounds], wordRects: [rect.size.bounds.insetBy(dx: 2, dy: 2)])
            dust.frame = rect
        }
        updateEmbeddedVisibility()
    }

    private func updateEmbeddedVisibility() {
        let rects = hiddenSpoilerRects
        for layer in attachmentContainer?.layer?.sublayers ?? [] {
            let center = CGRect(x: layer.frame.midX, y: layer.frame.midY, width: 1, height: 1)
            let opacity: Float = rects.contains(where: { $0.intersects(center) }) ? 0 : 1
            if layer.opacity != opacity { layer.opacity = opacity }
        }
    }

    private func revealSpoilers() {
        paragraphPresentation.spoilersVisible = true
        guard !dustViews.isEmpty else { publish(); return }
        paragraphPresentation.isRevealingSpoilers = true
        let overlay = StoryCaptionTextView(frame: bounds, content: content, shape: surface.shape, width: measuredWidth,
                                           lineLimit: lineLimit, reserve: reserve, selectionColor: selectionColor, spoilerColor: spoilerColor, revealOnly: true)
        overlay.userInteractionEnabled = false
        overlay.isAccessibilityDecorative = true
        addSubview(overlay, positioned: .below, relativeTo: dustViews.first)
        revealOverlay = overlay
        overlay.layer?.animateAlpha(from: 0, to: 1, duration: 0.2, timingFunction: .easeInEaseOut, removeOnCompletion: false, completion: { [weak self, weak overlay] _ in
            guard let self, revealOverlay === overlay else { return }
            revealOverlay = nil
            overlay?.removeFromSuperview()
            paragraphPresentation.isRevealingSpoilers = false
            publish()
        })
        dustViews.forEach { performSubviewRemoval($0, animated: true) }
        dustViews.removeAll()
        updateEmbeddedVisibility()
    }

    private func openMenu(_ request: LoomTextMenu) {
        let target = request.linkValue
        let resolved = target.flatMap(interactions.resolveLink)
        let title = target.map { interactions.localizeLinkCopy(interactions.makeLinkType(($0, request.linkText ?? ""))) } ?? localizedString("Text.Copy")
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(title, handler: { [weak self] in
            guard let self else { return }
            if let resolved {
                LoomView.copyPlainText(resolved)
            } else if let text = request.attributedText, interactions.copy?() != true, !interactions.copyAttributedString(text) {
                LoomView.copyPlainText(text.string)
            }
        }, itemImage: TextView.context_copy_animation))
        if resolved == nil, let window = _window, let extra = interactions.translate?(request.text, window) { menu.addItem(extra) }
        AppMenu.show(menu: menu, event: request.event, for: self)
    }
}

private final class StoryCaptionLinkAccessibilityElement: NSAccessibilityElement {
    private weak var owner: StoryCaptionTextView?
    private let link: StoryCaptionContent.Link

    init(owner: StoryCaptionTextView, link: StoryCaptionContent.Link) {
        self.owner = owner
        self.link = link
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { link.title }
    override func accessibilityParent() -> Any? { owner }
    override func isAccessibilityEnabled() -> Bool { owner?.isEnabled ?? false }
    override func accessibilityFrame() -> CGRect {
        guard let owner, let rect = owner.accessibilityLinkFrame(link.range) else { return .zero }
        return NSAccessibility.screenRect(fromView: owner, rect: rect)
    }
    override func accessibilityPerformPress() -> Bool {
        guard let owner else { return false }
        owner.interactions.processURL(link.value)
        return true
    }
}
