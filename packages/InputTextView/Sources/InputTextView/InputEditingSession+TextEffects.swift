import Cocoa

public struct EditorLineTextRect: Equatable {
    public let characterRange: NSRange
    public let rect: NSRect
}

public final class EditorHiddenCaretIndicators {
    fileprivate var restorers: [ObjectIdentifier: () -> Void] = [:]

    public init() {}

    public func restore() {
        restorers.values.forEach { $0() }
        restorers.removeAll()
    }
}

extension InputEditingSession {
    public var effectHostLayer: CALayer? { view.editorMount.view.layer }

    public var isEditorFlipped: Bool { inputView.isFlipped }

    public var editorEffectiveAppearance: NSAppearance { inputView.effectiveAppearance }

    public var editorTextColor: NSColor? { inputView.textColor }

    public var editorFont: NSFont? { inputView.font }

    public var caretColor: NSColor {
        get { inputView.caretColor }
        set { inputView.caretColor = newValue }
    }

    public func hideCaretIndicators(into hidden: EditorHiddenCaretIndicators) {
        hidden.restorers.merge(inputView.hideInsertionIndicators()) { current, _ in current }
    }

    public func ensureTextLayout() {
        guard let layout = inputView.layoutManager, let container = inputView.textContainer else { return }
        layout.ensureLayout(for: container)
    }

    public func characterRange(intersecting rect: NSRect) -> NSRange? {
        guard let layout = inputView.layoutManager, let container = inputView.textContainer else { return nil }
        let origin = inputView.textContainerOrigin
        let glyphs = layout.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        return layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }

    public func textRect(forCharacterRange range: NSRange) -> NSRect? {
        guard let layout = inputView.layoutManager, let container = inputView.textContainer else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = inputView.textContainerOrigin
        return layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
    }

    public func hasGlyphs(forCharacterRange range: NSRange) -> Bool {
        guard let layout = inputView.layoutManager else { return false }
        return layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil).length > 0
    }

    public func lineTextRects(forCharacterRange range: NSRange) -> [EditorLineTextRect] {
        guard let layout = inputView.layoutManager, let container = inputView.textContainer else { return [] }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = inputView.textContainerOrigin
        var lines: [EditorLineTextRect] = []
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, lineRange, _ in
            let part = NSIntersectionRange(glyphs, lineRange)
            guard part.length > 0 else { return }
            let rect = layout.boundingRect(forGlyphRange: part, in: container).offsetBy(dx: origin.x, dy: origin.y)
            lines.append(EditorLineTextRect(characterRange: layout.characterRange(forGlyphRange: part, actualGlyphRange: nil), rect: rect))
        }
        return lines
    }

    public func characterIndex(at point: NSPoint) -> Int? {
        guard let layout = inputView.layoutManager, let container = inputView.textContainer else { return nil }
        let origin = inputView.textContainerOrigin
        var fraction: CGFloat = 0
        return layout.characterIndex(for: NSMakePoint(point.x - origin.x, point.y - origin.y), in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
    }

    public func drawText(characterRange range: NSRange, relativeTo rect: NSRect) {
        guard let layout = inputView.layoutManager else { return }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        drawGlyphs(glyphs, layout: layout, relativeTo: rect)
    }

    public func drawText(visibleIn rect: NSRect) {
        guard let layout = inputView.layoutManager, let container = inputView.textContainer else { return }
        let origin = inputView.textContainerOrigin
        let glyphs = layout.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        drawGlyphs(glyphs, layout: layout, relativeTo: rect)
    }

    private func drawGlyphs(_ glyphs: NSRange, layout: NSLayoutManager, relativeTo rect: NSRect) {
        let origin = inputView.textContainerOrigin
        layout.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: origin.x - rect.minX, y: origin.y - rect.minY))
    }

    public func setEffectColor(_ color: NSColor, forCharacterRange range: NSRange) {
        inputView.layoutManager?.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
    }

    public func clearEffectColor(forCharacterRange range: NSRange) {
        inputView.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
    }

    public func editorPoint(fromWindow point: NSPoint) -> NSPoint {
        view.editorMount.view.convert(point, from: nil)
    }

    public func observeTextChanges(_ block: @escaping () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: inputView, queue: .main) { _ in block() }
    }
}
