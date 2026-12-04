import AppKit
import CoreText
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

extension LoomPlainTooltip {
    public static func makeDefaultBody(_ previous: NSView?, _ text: NSAttributedString, _ width: CGFloat, _ alignment: NSTextAlignment, _ interactions: TextViewInteractions) -> NSView? {
        let body = previous as? TooltipTextBody ?? TooltipTextBody(frame: .zero)
        return body.update(text, width: width, alignment: alignment, interactions: interactions) ? body : nil
    }
}

private final class TooltipTextBody: Control {
    private static let inkInset = CGSize(width: 2, height: 3)
    private static let document = Document(
        state: [StateSlot(name: "caption", initial: .list([]))],
        exprs: [Expr(code: [.slot(0)])],
        nodes: [LoomCore.Node(kind: .text, props: [
            Prop(.spans, .expr(0)),
            Prop(.paddingH, .constant(.double(Double(inkInset.width)))),
            Prop(.paddingV, .constant(.double(Double(inkInset.height)))),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])]
    )

    private let registry: LoomHostText
    private let caption: LoomView
    private var shaped: LoomHostTextLayout?
    private var text = NSAttributedString()
    private var spokenText: String?
    private var interactions = TextViewInteractions()
    private var links: [TooltipTextLink] = []
    private var hoveredLinkRange: NSRange?
    private var hoverTimer: SwiftSignalKit.Timer?
    private var hoverDisposable: Disposable?

    required init(frame frameRect: NSRect) {
        let registry = LoomHostText(limit: 1)
        self.registry = registry
        caption = LoomView(document: Self.document, trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: frameRect)
        caption.backgroundToken = "clear"
        caption.acceptsFocus = false
        addSubview(caption)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ text: NSAttributedString, width: CGFloat, alignment: NSTextAlignment, interactions: TextViewInteractions) -> Bool {
        guard let shaped = Self.shape(text, width: width, alignment: alignment) else { return false }
        self.shaped = shaped
        cancelLinkHover()
        self.text = NSAttributedString(attributedString: text)
        self.interactions = interactions
        let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        spokenText = spoken.isEmpty ? nil : spoken
        links.removeAll(keepingCapacity: true)
        let range = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.link, in: range) { target, range, _ in
            guard let target else { return }
            let label = TGUIKitAccessibility.trimmingTrailingChevron(text.attributedSubstring(from: range).string)
            if !label.isEmpty {
                links.append(TooltipTextLink(body: self, target: target, label: label, range: range))
            }
        }

        let generation = registry.register("caption", shaped.withFixedColors())
        let content: Value = .list([.record(["text": .string(text.string), "host": "caption", "gen": .int(Int(generation))])])
        caption.performPresentationUpdate {
            setFrameSize(shaped.size)
            caption.frame = bounds.insetBy(dx: -Self.inkInset.width, dy: -Self.inkInset.height)
            syncContentFilter()
            caption.runtime.set("caption", content)
            caption.updateNow()
        }
        return true
    }

    private static func shape(_ text: NSAttributedString, width: CGFloat, alignment: NSTextAlignment) -> LoomHostTextLayout? {
        let range = NSRange(location: 0, length: text.length)
        guard range.length > 0 else { return nil }

        let rendered = NSMutableAttributedString(attributedString: text)
        rendered.removeAttribute(.link, range: range)
        if !(rendered.attribute(.font, at: 0, effectiveRange: nil) is NSFont) {
            rendered.addAttribute(.font, value: NSFont.normal(.text), range: NSRange(location: 0, length: 1))
        }
        let textAlignment: TextSystem.AttributedTextAlignment
        switch alignment {
        case .center: textAlignment = .center
        case .right: textAlignment = .naturalTrailing
        default: textAlignment = .natural
        }
        let width = max(1, width)
        if let layout = TextSystem.shapeAttributedText(rendered, maxWidth: width, alignment: textAlignment) {
            return layout
        }

        let fallback = NSMutableAttributedString(string: rendered.string)
        rendered.enumerateAttributes(in: range) { attributes, range, _ in
            var visible: [NSAttributedString.Key: Any] = [
                .font: attributes[.font] as? NSFont ?? .normal(.text),
                .foregroundColor: attributes[.foregroundColor] as? NSColor ?? .white
            ]
            visible[.paragraphStyle] = attributes[.paragraphStyle] as? NSParagraphStyle
            for key: NSAttributedString.Key in [.kern, .underlineStyle, .strikethroughStyle] {
                visible[key] = attributes[key] as? NSNumber
            }
            fallback.setAttributes(visible, range: range)
        }
        return TextSystem.shapeAttributedText(fallback, maxWidth: width, alignment: textAlignment)
    }

    private func syncContentFilter() {
        let filter = presentation.contentFilter
        let contentFilter: LoomHostTextContentFilter? = filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA)
        if caption.theme.hostTextContentFilter?.id != contentFilter?.id {
            caption.theme.hostTextContentFilter = contentFilter
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncContentFilter()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncContentFilter()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { cancelLinkHover() }
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        syncContentFilter()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point), let hit = super.hitTest(point) else { return nil }
        return hit === caption || hit.isDescendant(of: caption) ? self : hit
    }

    private func link(at point: CGPoint) -> (target: Any, range: NSRange, frame: CGRect)? {
        guard let shaped, !shaped.lines.isEmpty, text.length > 0 else { return nil }
        let index = point.y == 0 ? 0 : shaped.origins.indices.min(by: {
            abs(shaped.origins[$0].y - point.y - 5) < abs(shaped.origins[$1].y - point.y - 5)
        }) ?? 0
        let line = shaped.lines[index]
        let origin = shaped.origins[index]
        let x = point.x - origin.x
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        guard x >= 0, x < width else { return nil }
        let position = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: point.y))
        var range = NSRange()
        let attributes = text.attributes(at: min(max(0, position), text.length - 1), effectiveRange: &range)
        guard let target = attributes[.link] else { return nil }
        let start = CTLineGetOffsetForStringIndex(line, range.location, nil)
        let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)
        let frame = CGRect(x: origin.x + start, y: origin.y, width: end - start, height: ceil(ascent + ceil(descent) + leading))
        return (target, range, frame)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard userInteractionEnabled, let window = _window,
              let link = link(at: convert(event.locationInWindow, from: nil)) else {
            super.mouseUp(with: event)
            return
        }
        guard event.clickCount == 1 else { return }
        if let image = ModalMorphTransition.controlImage(self, rect: link.frame) {
            ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(convert(link.frame, to: nil)))
        }
        interactions.processURL(link.target)
    }

    private func updateLinkCursor(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if userInteractionEnabled, isMousePoint(point, in: visibleRect), mouseInside(), let link = link(at: point) {
            NSCursor.pointingHand.set()
            interactions.hoverOnLink(.entered(link.target))
            startLinkHover(target: link.target, range: link.range)
        } else {
            NSCursor.arrow.set()
            interactions.hoverOnLink(.exited)
            cancelLinkHover()
        }
    }

    private func startLinkHover(target: Any, range: NSRange) {
        guard hoveredLinkRange != range, let onHover = interactions.longHoverOnLink else { return }
        cancelLinkHover()
        hoveredLinkRange = range
        let timer = SwiftSignalKit.Timer(timeout: 1, repeat: false, completion: { [weak self] timer in
            guard let self, self.hoverTimer === timer else { return }
            guard !contextMenuOnScreen() else {
                self.cancelLinkHover()
                return
            }
            let disposable = onHover(target, self)
            if self.hoverTimer === timer {
                self.hoverTimer = nil
                self.hoverDisposable = disposable
            } else {
                disposable?.dispose()
            }
        }, queue: .mainQueue())
        hoverTimer = timer
        timer.start()
    }

    private func cancelLinkHover() {
        let timer = hoverTimer
        let disposable = hoverDisposable
        hoveredLinkRange = nil
        hoverTimer = nil
        hoverDisposable = nil
        timer?.invalidate()
        disposable?.dispose()
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        if userInteractionEnabled { updateLinkCursor(event) }
    }

    override func mouseEntered(with event: NSEvent) {
        if userInteractionEnabled { updateLinkCursor(event) } else { super.mouseEntered(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if userInteractionEnabled { updateLinkCursor(event) } else { super.mouseMoved(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if userInteractionEnabled { updateLinkCursor(event) } else { super.mouseExited(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if userInteractionEnabled { updateLinkCursor(event) } else { super.cursorUpdate(with: event) }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, userInteractionEnabled, !links.isEmpty else { return super.accessibilityChildren() }
        return (super.accessibilityChildren() ?? []) + links
    }

    fileprivate func activate(_ link: TooltipTextLink) -> Bool {
        guard window != nil, links.contains(where: { $0 === link }) else { return false }
        interactions.processURL(link.target)
        return true
    }

    fileprivate func accessibilityLinkFrame(_ link: TooltipTextLink) -> CGRect? {
        guard let shaped, links.contains(where: { $0 === link }) else { return nil }
        var frame: CGRect?
        for (line, origin) in zip(shaped.lines, shaped.origins) {
            let range = CTLineGetStringRange(line)
            guard let overlap = link.range.intersection(NSRange(location: range.location, length: range.length)), overlap.length > 0 else { continue }
            let start = CTLineGetOffsetForStringIndex(line, overlap.location, nil)
            let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(overlap), nil)
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, nil, &descent, &leading)
            let rect = CGRect(x: origin.x + min(start, end), y: origin.y - shaped.lineHeight + 2,
                              width: abs(end - start), height: shaped.lineHeight + ceil(descent - leading))
            frame = frame.map { $0.union(rect) } ?? rect
        }
        return frame.map { NSAccessibility.screenRect(fromView: self, rect: $0) }
    }
}

private final class TooltipTextLink: NSAccessibilityElement {
    private weak var body: TooltipTextBody?
    let target: Any
    let range: NSRange
    private let label: String

    init(body: TooltipTextBody, target: Any, label: String, range: NSRange) {
        self.body = body
        self.target = target
        self.label = label
        self.range = range
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityParent() -> Any? { body }
    override func isAccessibilityEnabled() -> Bool { body?.isEnabled ?? false }
    override func accessibilityFrame() -> CGRect { body?.accessibilityLinkFrame(self) ?? .zero }
    override func accessibilityPerformPress() -> Bool { body?.activate(self) ?? false }
}
