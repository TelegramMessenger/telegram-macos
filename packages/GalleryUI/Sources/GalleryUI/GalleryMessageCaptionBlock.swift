import AppKit
import InlineStickerLayer
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import TelegramContext
import InlineStickers
import TelegramTheme
import TGUIKit

private final class GalleryCaptionMarkerContainer: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class GalleryMessageCaptionBlock: NSView {
    private static let fallbackDocument = Document(
        state: [StateSlot(name: "content", initial: .list([]))],
        exprs: [Expr(code: [.slot(0)])],
        actions: [Action(ops: [])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)),
            Prop(.paddingH, .constant(.int(2))),
            Prop(.paddingV, .constant(.int(3))),
            Prop(.accessibilityRole, .constant(.string("none"))),
            Prop(.onLink, .action(0))
        ])],
        meta: LoomRecord(["background": .string("clear"), "acceptsFocus": .bool(false)])
    )

    static func captionDocument() -> Document {
        (try? LoomScreenSource.bundled(id: "gallery.photo-caption", bundle: .module).bundledDocument()) ?? fallbackDocument
    }

    private(set) var section: GalleryMessageCaption.Section
    let wrapsQuote: Bool
    private let context: any AccountContextProtocol
    private let loom: LoomView
    private let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let markerContainer = GalleryCaptionMarkerContainer()
    private let disclosureBounds = SimpleShapeLayer()
    private var foldedChrome: FoldingTextQuoteLayer?
    private var disclosureArrow: SimpleLayer?
    private var arrowPointsDown: Bool?
    private var disclosureMask: CGImage?
    private var markerLayers: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]
    private var observer: AnimatableContentObserver?
    private var isLite = false
    private var surface: LoomCaptionSurface
    private var dustViews: [InvisibleInkDustView] = []
    private var forwardingMenu = false
    private var tracking: NSTrackingArea?
    private var revealOverlay: LoomView?
    private var linkElements: [GalleryCaptionAccessibilityLink]?
    var activate: (() -> Void)?
    var panelName = ""

    init(_ section: GalleryMessageCaption.Section, context: any AccountContextProtocol) {
        self.section = section
        self.wrapsQuote = !section.shape.blocks.isEmpty
        self.context = context
        self.surface = LoomCaptionSurface(content: section.content, shape: section.shape, presentation: section.presentation)
        let libraries = LoomLibraries([])
        var loomContext = LoomUIContext(theme: .light, localize: { localizedString($0) })
        loomContext.libraries = libraries
        self.loom = LoomView(document: Self.captionDocument(), context: loomContext, frame: .zero, trust: .app,
                             rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: CGRect(origin: .zero, size: section.size))
        wantsLayer = true
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.nativeParagraphAttributedText = section.content.original
        loom.textMenu = { [weak self] _, menu in self?.showMenu(menu) }
        libraries.linkValue = { [weak self] target in self?.link(target)?.value }
        markerContainer.setAccessibilityElement(false)
        markerContainer.layer?.masksToBounds = false
        layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            markerContainer.clipsToBounds = false
            clipsToBounds = false
        }
        addSubview(loom)
        addSubview(markerContainer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var contentFilter: LoomHostTextContentFilter? {
        let filter = presentation.contentFilter
        return filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA)
    }

    func rebind(to section: GalleryMessageCaption.Section) {
        guard self.section !== section else { return }
        section.inheritMenuSelection(from: self.section)
        if let revealOverlay {
            self.revealOverlay = nil
            revealOverlay.removeFromSuperview()
            self.section.presentation.isRevealingSpoilers = false
        }
        self.section = section
        linkElements = nil
        arrowPointsDown = nil
        loom.nativeParagraphAttributedText = section.content.original
    }

    func update(transition: ContainedViewLayoutTransition) {
        isLite = context.isLite(.emoji)
        surface = LoomCaptionSurface(content: section.content, shape: section.shape, presentation: section.presentation, drawsBlockChrome: !section.canDisclose)
        publish()
        updateDisclosureChrome(transition: transition)
        updateMarkers()
        updateDust(animated: false)
        updateObservation()
    }

    private func publish() {
        var theme = loom.theme
        let filter = contentFilter
        let changesFilter = theme.hostTextContentFilter?.id != filter?.id
        if changesFilter { theme.hostTextContentFilter = filter }
        let spans: [Value]
        if let hosted = surface.hosted, section.content.shaped.length > 0 {
            let generation = registry.register("caption", hosted.withPaletteIdentity(theme.identity))
            spans = [.record(["text": .string(section.content.displayed.string), "host": .string("caption"), "gen": .int(Int(generation))])]
        } else {
            registry.unregister("caption")
            spans = []
        }
        loom.performPresentationUpdate {
            if changesFilter { loom.theme = theme }
            loom.frame = CGRect(origin: .zero, size: section.shape.size).insetBy(dx: -2, dy: -3)
            markerContainer.frame = CGRect(origin: .zero, size: section.shape.size)
            loom.runtime.set("content", .list(spans))
            loom.updateNow()
        }
    }

    private func updateDisclosureChrome(transition: ContainedViewLayoutTransition) {
        let size = section.size
        let bounds = CGRect(origin: .zero, size: size)
        let hasQuotes = !section.shape.blocks.isEmpty
        let radius: CGFloat = section.canDisclose ? 4 : 0
        let path = CGPath(roundedRect: bounds, cornerWidth: min(size.width / 2, radius), cornerHeight: min(size.height / 2, radius), transform: nil)

        if transition.isAnimated {
            let animation = disclosureBounds.makeAnimation(from: disclosureBounds.path ?? CGMutablePath(), to: path, keyPath: "path",
                                                            timingFunction: transition.timingFunction, duration: transition.duration)
            disclosureBounds.add(animation, forKey: "path")
        }
        disclosureBounds.path = path
        layer?.masksToBounds = hasQuotes
        layer?.mask = hasQuotes ? disclosureBounds : nil

        if section.canDisclose, let first = section.shape.blocks.first {
            let chrome = foldedChrome ?? FoldingTextQuoteLayer(frame: bounds)
            if foldedChrome == nil {
                layer?.addSublayer(chrome)
                foldedChrome = chrome
            }
            chrome.blockQuotes = section.shape.blocks.map { block in
                section.content.blockData[block.index].projectedBlock(frame: block.frame, range: block.firstLine)
            }
            transition.updateFrame(layer: chrome, frame: CGRect(origin: .zero, size: section.shape.size))
            chrome.mask = disclosureBounds
            updateArrow(color: section.content.blockData[first.index].colors.main, transition: transition)
        } else {
            if let foldedChrome {
                performSublayerRemoval(foldedChrome, animated: transition.isAnimated)
                self.foldedChrome = nil
            }
            if let disclosureArrow {
                performSublayerRemoval(disclosureArrow, animated: transition.isAnimated)
                self.disclosureArrow = nil
                arrowPointsDown = nil
            }
        }

        if section.collapsed {
            let maskSize = CGSize(width: size.width, height: size.height - 5)
            let fadeOrigin = section.shape.lines[0].frame.maxY + 2
            disclosureMask = FoldingTextQuoteLayer.disclosureMask(size: maskSize, fadeOrigin: fadeOrigin)
        } else {
            disclosureMask = nil
        }
        if section.collapsed, transition.isAnimated {
            delay(transition.duration) { [weak self, weak section] in
                guard let self, let section, self.section === section else { return }
                self.applyDisclosureMask()
            }
        } else {
            applyDisclosureMask()
        }
    }

    private func applyDisclosureMask() {
        guard let image = disclosureMask else {
            loom.layer?.mask = nil
            markerContainer.layer?.mask = nil
            return
        }
        let mask = SimpleLayer()
        mask.frame = CGRect(origin: CGPoint(x: 2, y: 3), size: section.size)
        mask.contents = image
        mask.contentsGravity = .bottom
        loom.layer?.mask = mask

        let markers = SimpleLayer()
        markers.frame = CGRect(origin: .zero, size: section.size)
        markers.contents = image
        markers.contentsGravity = .bottom
        markerContainer.layer?.mask = markers
    }

    private func updateArrow(color: NSColor, transition: ContainedViewLayoutTransition) {
        let size = CGSize(width: 10, height: 7)
        let arrow = disclosureArrow ?? SimpleLayer(frame: CGRect(origin: .zero, size: size))
        if disclosureArrow == nil {
            layer?.addSublayer(arrow)
            disclosureArrow = arrow
        }
        let draw: (CGSize, CGContext) -> Void = { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(1.5)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: 1, y: 1))
            context.addLine(to: CGPoint(x: size.width / 2, y: size.height - 2))
            context.addLine(to: CGPoint(x: size.width - 1, y: 1))
            context.strokePath()
        }
        if arrowPointsDown != section.collapsed {
            arrow.contents = section.collapsed ? generateImage(size, rotatedContext: draw) : generateImage(size, contextGenerator: draw)
            if transition.isAnimated { arrow.animateContents() }
            arrowPointsDown = section.collapsed
        }
        arrow.anchorPoint = .zero
        let point = CGPoint(x: section.size.width - size.width - 5, y: section.size.height - size.height - 6)
        transition.updateFrame(layer: arrow, frame: CGRect(origin: point, size: size))
    }

    private func updateMarkers() {
        let attributed = section.content.original
        let color = attributed.length > 0
            ? attributed.attribute(.foregroundColor, at: attributed.length - 1, effectiveRange: nil) as? NSColor ?? theme.colors.text
            : theme.colors.text
        let attachments = LoomCaptionSurface.markerRects(content: section.content, shape: section.shape)
        var next: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]
        var index = 0
        for attachment in attachments {
            guard attachment.rect.width > 10, let item = attachment.value as? InlineStickerItem,
                  case let .attribute(emoji) = item.source else { continue }
            let key = InlineStickerItemLayer.Key(id: emoji.fileId, index: index, color: emoji.color ?? color)
            index += 1
            let rect = attachment.rect
            let existing = markerLayers.removeValue(forKey: key)
            let current: InlineStickerItemLayer
            if let existing, existing.frame.size == rect.size, existing.textColor == color, existing.color == emoji.color {
                current = existing
            } else {
                existing?.isPlayable = false
                existing?.removeFromSuperlayer()
                current = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                                 emoji: emoji, size: rect.size, playPolicy: item.playPolicy ?? .loop, textColor: color)
                current.superview = self
                markerContainer.layer?.addSublayer(current)
            }
            current.frame = rect
            next[key] = current
        }
        for layer in markerLayers.values {
            layer.isPlayable = false
            layer.removeFromSuperlayer()
        }
        markerLayers = next
    }

    private var concealedRects: [CGRect] {
        section.presentation.spoilersVisible ? [] : surface.spoilerRects
    }

    private func updateDust(animated: Bool) {
        let rects = concealedRects
        while dustViews.count > rects.count {
            performSubviewRemoval(dustViews.removeLast(), animated: animated)
        }
        while dustViews.count < rects.count {
            let dust = InvisibleInkDustView()
            dustViews.append(dust)
            addSubview(dust)
        }
        for (dust, rect) in zip(dustViews, rects) {
            dust.update(size: rect.size, color: .white, textColor: .white, rects: [rect.size.bounds], wordRects: [rect.size.bounds.insetBy(dx: 2, dy: 2)])
            dust.frame = rect
        }
        for layer in markerLayers.values {
            let center = CGRect(x: layer.frame.midX, y: layer.frame.midY, width: 1, height: 1)
            layer.opacity = rects.contains(where: { $0.intersects(center) }) ? 0 : 1
        }
    }

    private func updateObservation() {
        if window != nil, !markerLayers.isEmpty {
            let observer = observer ?? AnimatableContentObserver()
            observer.update(for: self, target: self, selector: #selector(updatePlayback), contentView: nil, documentView: superview, options: [.documentFrame, .ownFrame])
            self.observer = observer
        } else {
            observer = nil
        }
        updatePlayback()
    }

    @objc private func updatePlayback() {
        updateInlineStickerPlayback(markerLayers.values, window: window, isLite: isLite)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateObservation()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateObservation()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        markerContainer.layer?.contentsScale = backingScaleFactor
        if loom.theme.hostTextContentFilter?.id != contentFilter?.id { publish() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(convert(point, from: superview)) else { return nil }
        let hit = super.hitTest(point)
        return hit === loom ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard _mouseInside(), !forwardingMenu else {
            super.rightMouseDown(with: event)
            return
        }
        forwardingMenu = true
        defer { forwardingMenu = false }
        loom.rightMouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let window = self.window as? Window else {
            super.mouseUp(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if concealedRects.contains(where: { $0.contains(point) }) {
            revealSpoilers()
            return
        }
        if !section.canDisclose, let header = surface.codeHeaders.first(where: { $0.rect.contains(point) }) {
            section.interactions.copyToClipboard?(section.content.codeText(from: header.firstLine))
            showModalText(for: window, text: localizedString("Share.Link.Copied"))
            return
        }
        if let date = surface.formattedDate(at: point, in: section.content.displayed) {
            if event.clickCount == 1 {
                let items = date.contextMenuItems()
                if !items.isEmpty {
                    let menu = ContextMenu()
                    items.forEach { menu.addItem($0) }
                    AppMenu.show(menu: menu, event: event, for: self)
                }
            }
            return
        }
        if let hit = loom.nativeParagraphLink(at: loom.convert(point, from: self)), let link = link(hit.target) {
            if event.clickCount == 1 {
                let rect = convert(hit.frame, from: loom)
                if rect.width >= 1, rect.height >= 1, let image = ModalMorphTransition.controlImage(self, rect: rect) {
                    ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(convert(rect, to: nil)))
                }
                section.interactions.processURL(link.value)
            }
            return
        }
        if !event.modifierFlags.contains(.control), _mouseInside() {
            activate?()
        }
    }

    private func revealSpoilers() {
        section.presentation.spoilersVisible = true
        guard !dustViews.isEmpty else {
            publish()
            return
        }

        section.presentation.isRevealingSpoilers = true
        publish()
        let revealed = LoomCaptionSurface(content: section.content, shape: section.shape, presentation: section.presentation, revealOnly: true)
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        let overlay = LoomView(document: Self.captionDocument(), frame: loom.frame, trust: .app,
                               rendersInitially: false, hostTextRegistry: registry)
        overlay.theme = loom.theme
        overlay.backgroundToken = "clear"
        overlay.acceptsFocus = false
        if let layout = revealed.hosted {
            let generation = registry.register("caption", layout.withPaletteIdentity(overlay.theme.identity))
            let span = Value.record(["text": .string(section.content.displayed.string), "host": .string("caption"), "gen": .int(Int(generation))])
            overlay.runtime.set("content", .list([span]))
        }
        addSubview(overlay, positioned: .below, relativeTo: markerContainer)
        overlay.updateNow()
        revealOverlay = overlay
        updateDust(animated: true)
        overlay.layer?.animateAlpha(from: 0, to: 1, duration: 0.2, timingFunction: .easeInEaseOut, removeOnCompletion: false, completion: { [weak self, weak overlay] _ in
            guard let self, let overlay, self.revealOverlay === overlay else { return }
            overlay.removeFromSuperview()
            self.revealOverlay = nil
            self.section.presentation.isRevealingSpoilers = false
            self.publish()
        })
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point), _mouseInside() else {
            NSCursor.arrow.set()
            return
        }
        if concealedRects.contains(where: { $0.contains(point) })
            || (!section.canDisclose && surface.codeHeaders.contains(where: { $0.rect.contains(point) }))
            || surface.formattedDate(at: point, in: section.content.displayed) != nil
            || loom.nativeParagraphLink(at: loom.convert(point, from: self)) != nil {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !TGUIKitAccessibility.isVisuallyHidden(self) && accessibilityText != nil
    }

    private var accessibilityText: String? {
        let text = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(section.content.original))
        return text.isEmpty ? nil : text
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }

    override func accessibilityValue() -> Any? { accessibilityText }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else { return super.accessibilityChildren() }
        let links = linkElements ?? section.content.links.compactMap { link in
            link.title.isEmpty ? nil : GalleryCaptionAccessibilityLink(owner: self, link: link)
        }
        linkElements = links
        return (super.accessibilityChildren() ?? []) + links
    }

    fileprivate func frame(for range: NSRange) -> CGRect? {
        surface.frame(for: range)
    }

    private func link(_ target: String) -> LoomCaptionContent.Link? {
        guard let index = Int(target), section.content.links.indices.contains(index) else { return nil }
        return section.content.links[index]
    }

    private func showMenu(_ request: LoomTextMenu) {
        let selected = section.selectForMenu(request.selectionRange)
        let resolved = request.linkValue.flatMap(section.interactions.resolveLink)
        let title = request.linkValue.map { section.interactions.localizeLinkCopy(section.interactions.makeLinkType(($0, request.linkText ?? ""))) }
            ?? localizedString("Text.Copy")
        let interactions = section.interactions
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(title, handler: {
            if let resolved {
                LoomView.copyPlainText(resolved)
            } else if let selected, interactions.copy?() != true, !interactions.copyAttributedString(selected) {
                LoomView.copyPlainText(selected.string)
            }
        }, itemImage: TextView.context_copy_animation))
        AppMenu.show(menu: menu, event: request.event, for: self)
    }
}

private final class GalleryCaptionAccessibilityLink: NSAccessibilityElement {
    private weak var owner: GalleryMessageCaptionBlock?
    private weak var section: GalleryMessageCaption.Section?
    private let link: LoomCaptionContent.Link

    init(owner: GalleryMessageCaptionBlock, link: LoomCaptionContent.Link) {
        self.owner = owner
        self.section = owner.section
        self.link = link
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { link.title }
    override func accessibilityParent() -> Any? { owner }
    override func isAccessibilityEnabled() -> Bool { owner != nil }

    override func accessibilityFrame() -> CGRect {
        guard let owner, let section, owner.section === section, let rect = owner.frame(for: link.range) else { return .zero }
        return NSAccessibility.screenRect(fromView: owner, rect: rect)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let owner, let section, owner.section === section else { return false }
        section.interactions.processURL(link.value)
        return true
    }
}
