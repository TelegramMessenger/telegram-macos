import AppKit
import CoreText
import LoomCore
import LoomUI
import TGUIKit

public enum LoomPlainTooltip {
    public static func present(for view: NSView, text: String, rect: NSRect? = nil, absorbsUnhandledClicks: Bool = false) {
        tooltip(for: view, text: text, rect: rect, absorbsUnhandledClicks: absorbsUnhandledClicks, makePlainText: {
            make(text: $0, maxWidth: $1, filtersColorGlyphs: true)
        })
    }

    public static func make(text: NSAttributedString, maxWidth: CGFloat, filtersColorGlyphs: Bool = false) -> NSView? {
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: maxWidth, alignment: .center) else { return nil }
        return PlainTooltipTextView(text: text, layout: layout, filtersColorGlyphs: filtersColorGlyphs)
    }

    public static func updateBody(_ previous: NSView?, text: NSAttributedString, maxWidth: CGFloat, filtersColorGlyphs: Bool = false) -> NSView? {
        if let body = previous as? PlainTooltipTextView,
           body.updatePlainText(text, maxWidth: maxWidth, filtersColorGlyphs: filtersColorGlyphs) {
            return body
        }
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: maxWidth, alignment: .center) else { return nil }
        return PlainTooltipTextView(text: text, layout: layout, filtersColorGlyphs: filtersColorGlyphs, measuredWidth: maxWidth)
    }

    public static func makeLinked(text: NSAttributedString, maxWidth: CGFloat, copiesWords: Bool = false, processLink: @escaping (String) -> Void) -> NSView? {
        guard let shape = TextSystem.shapeAttributedText(text, maxWidth: maxWidth, alignment: .center) else { return nil }
        var links: [(range: NSRange, target: String)] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let target = value as? String {
                links.append((range, target))
            }
        }
        guard let layout = LoomHostTextLayout(lines: shape.lines, origins: shape.origins, size: shape.size,
                                              lineHeight: shape.lineHeight, string: text, paletteIdentity: 0,
                                              supported: true, links: links) else { return nil }
        return PlainTooltipTextView(text: text, layout: layout, filtersColorGlyphs: true, copiesWords: copiesWords, processLink: processLink)
    }
}

private final class PlainTooltipTextView: Control {
    private static let horizontalInkInset = 2
    private static let verticalInkInset = 3
    private static let document = Document(
        state: [StateSlot(name: "spans", initial: .list([]))],
        exprs: [Expr(code: [.slot(0)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)),
            Prop(.paddingH, .constant(.int(horizontalInkInset))),
            Prop(.paddingV, .constant(.int(verticalInkInset))),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])],
        meta: LoomRecord(["background": .string("clear"), "acceptsFocus": .bool(false), "structuralAnimation": .int(0)])
    )

    private let registry: LoomHostText
    private let caption: LoomView
    private var spokenText = ""
    private let filtersColorGlyphs: Bool
    private let copiesWords: Bool
    private let linkedLayout: LoomHostTextLayout?
    private var plainSource: (text: NSAttributedString, width: CGFloat)?
    private var processLink: ((String) -> Void)?
    private var links: [TooltipLink] = []
    private var selectedMenuText: String?

    fileprivate init(text: NSAttributedString, layout: LoomHostTextLayout, filtersColorGlyphs: Bool, copiesWords: Bool = false, processLink: ((String) -> Void)? = nil, measuredWidth: CGFloat? = nil) {
        self.filtersColorGlyphs = filtersColorGlyphs
        self.copiesWords = copiesWords
        self.linkedLayout = processLink == nil ? nil : layout
        self.plainSource = measuredWidth.map { (text, $0) }
        self.processLink = processLink
        let registry = LoomHostText(limit: 1)
        self.registry = registry
        let bounds = CGRect(origin: .zero, size: layout.size)
        let inkBounds = bounds.insetBy(dx: -CGFloat(Self.horizontalInkInset), dy: -CGFloat(Self.verticalInkInset))
        var theme = LoomTheme.light
        if filtersColorGlyphs {
            theme.hostTextContentFilter = Self.contentFilter
        }
        caption = LoomView(document: Self.document, theme: theme, frame: inkBounds, trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: bounds)
        clipsToBounds = false
        addSubview(caption)
        caption.backgroundToken = "clear"
        caption.acceptsFocus = false
        if processLink != nil {
            caption.nativeParagraphAttributedText = text
            links = layout.links.compactMap { link in
                let label = TGUIKitAccessibility.trimmingTrailingChevron(text.attributedSubstring(from: link.range).string)
                return label.isEmpty ? nil : TooltipLink(body: self, label: label, range: link.range, target: link.target)
            }
        }
        updateText(text, layout: layout)
    }

    fileprivate func updatePlainText(_ text: NSAttributedString, maxWidth: CGFloat, filtersColorGlyphs: Bool) -> Bool {
        guard linkedLayout == nil, self.filtersColorGlyphs == filtersColorGlyphs else { return false }
        updateContentFilter()
        if let plainSource, plainSource.width == maxWidth, plainSource.text.isEqual(to: text) { return true }
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: maxWidth, alignment: .center) else { return false }
        plainSource = (text, maxWidth)
        updateText(text, layout: layout)
        return true
    }

    private func updateText(_ text: NSAttributedString, layout: LoomHostTextLayout) {
        spokenText = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        let generation = registry.register("caption", layout.withFixedColors())
        caption.performPresentationUpdate {
            setFrameSize(layout.size)
            caption.frame = bounds.insetBy(dx: -CGFloat(Self.horizontalInkInset), dy: -CGFloat(Self.verticalInkInset))
            caption.runtime.set("spans", .list([.record(["text": .string(text.string), "host": "caption", "gen": .int(Int(generation))])]))
            caption.updateNow()
        }
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static var contentFilter: LoomHostTextContentFilter? {
        let filter = presentation.contentFilter
        return filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA)
    }

    private func updateContentFilter() {
        guard filtersColorGlyphs else { return }
        let filter = Self.contentFilter
        if caption.theme.hostTextContentFilter?.id != filter?.id {
            caption.theme.hostTextContentFilter = filter
            caption.updateNow()
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil {
            processLink = nil
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateContentFilter()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateContentFilter()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point), let hit = super.hitTest(point) else { return nil }
        return hit === caption || hit.isDescendant(of: caption) ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let inside = userInteractionEnabled && mouseInside()
        defer {
            if filtersColorGlyphs && inside { updateContentFilter() }
        }
        if copiesWords, inside, let text = caption.nativeParagraphAttributedText {
            let point = caption.convert(event.locationInWindow, from: nil)
            if selectedMenuText == nil, let range = caption.nativeParagraphWordRange(at: point), range.length > 0 {
                selectedMenuText = text.attributedSubstring(from: range).string
            }
            let selection = selectedMenuText
            let menu = ContextMenu()
            menu.addItem(ContextMenuItem(localizedString("Text.Copy"), handler: { [weak self] in
                guard self != nil, let selection else { return }
                LoomView.copyPlainText(selection)
            }, itemImage: TextView.context_copy_animation))
            AppMenu.show(menu: menu, event: event, for: self)
            return
        }
        super.rightMouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let redraw = filtersColorGlyphs && userInteractionEnabled && window != nil
        defer { if redraw { updateContentFilter() } }
        if let processLink, userInteractionEnabled, let window = window as? Window, let link = link(at: event) {
            if event.clickCount == 1 {
                let frame = convert(link.frame, from: caption)
                if frame.width >= 1, frame.height >= 1,
                   let image = ModalMorphTransition.controlImage(self, rect: frame) {
                    ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(convert(frame, to: nil)))
                }
                processLink(link.target)
            }
            return
        }
        super.mouseUp(with: event)
    }

    private func link(at event: NSEvent) -> (target: String, frame: CGRect)? {
        caption.nativeParagraphLink(at: caption.convert(event.locationInWindow, from: nil))
    }

    private func updateLinkCursor(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let overLink = userInteractionEnabled && isMousePoint(point, in: visibleRect) && mouseInside() && link(at: event) != nil
        (overLink ? NSCursor.pointingHand : .arrow).set()
    }

    override func mouseEntered(with event: NSEvent) {
        if processLink != nil && userInteractionEnabled { updateLinkCursor(event) } else { super.mouseEntered(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if processLink != nil && userInteractionEnabled { updateLinkCursor(event) } else { super.mouseMoved(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if processLink != nil && userInteractionEnabled { updateLinkCursor(event) } else { super.mouseExited(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        if processLink != nil { updateLinkCursor(event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if processLink != nil && userInteractionEnabled { updateLinkCursor(event) } else { super.cursorUpdate(with: event) }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && !spokenText.isEmpty
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityChildren() -> [Any]? {
        let children = super.accessibilityChildren()
        guard TGUIKitAccessibility.isEnabled, userInteractionEnabled, processLink != nil, !links.isEmpty else { return children }
        return (children ?? []) + links
    }

    fileprivate func accessibilityOpen(_ target: String) -> Bool {
        guard let processLink else { return false }
        processLink(target)
        return true
    }

    fileprivate func accessibilityLinkFrame(_ link: NSRange) -> CGRect? {
        guard let layout = linkedLayout else { return nil }
        var frame: CGRect?
        for (line, origin) in zip(layout.lines, layout.origins) {
            let range = CTLineGetStringRange(line)
            guard let overlap = link.intersection(NSRange(location: range.location, length: range.length)),
                  overlap.length > 0 else { continue }
            let start = CTLineGetOffsetForStringIndex(line, overlap.location, nil)
            let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(overlap), nil)
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, nil, &descent, &leading)
            let rect = CGRect(x: origin.x + min(start, end), y: origin.y - layout.lineHeight + 2,
                              width: abs(end - start), height: layout.lineHeight + ceil(descent - leading))
            frame = frame.map { $0.union(rect) } ?? rect
        }
        return frame
    }

    override func accessibilityLabel() -> String? { nil }

    override func accessibilityValue() -> Any? { spokenText.isEmpty ? nil : spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}

private final class TooltipLink: NSAccessibilityElement {
    private weak var body: PlainTooltipTextView?
    private let label: String
    private let range: NSRange
    private let target: String

    init(body: PlainTooltipTextView, label: String, range: NSRange, target: String) {
        self.body = body
        self.label = label
        self.range = range
        self.target = target
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityParent() -> Any? { body }
    override func isAccessibilityEnabled() -> Bool { body?.isEnabled ?? false }
    override func accessibilityPerformPress() -> Bool { body?.accessibilityOpen(target) ?? false }

    override func accessibilityFrame() -> CGRect {
        guard let body, let frame = body.accessibilityLinkFrame(range) else { return .zero }
        return NSAccessibility.screenRect(fromView: body, rect: frame)
    }
}
