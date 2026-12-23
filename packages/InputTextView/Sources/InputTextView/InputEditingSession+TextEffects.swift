import Colors; import LoomAppKit; import LoomUI; import TelegramTheme
import Foundation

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
    public func attach(_ ghost: LoomTextGhost, below other: LoomTextGhost? = nil) { ghost.attach(to: view.editorMount.view, below: other) }

    public func motion(_ carrier: String, of ghost: LoomTextGhost) -> LoomKeyframePlayer.Target { ghost.motion(carrier, in: view.editorMount.view) }

    public var isEditorDark: Bool {
        PlatformTextEffects.isDark(inputView.effectiveAppearance)
    }

    public var editorTextColor: PlatformColor? { inputView.textColor.map { PlatformColor($0) } }

    public var caretColor: PlatformColor {
        get { PlatformColor(inputView.caretColor) }
        set { inputView.caretColor = newValue.nsColor }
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

    public func characterIndex(at point: CGPoint) -> Int? {
        guard let layout = inputView.layoutManager, let container = inputView.textContainer else { return nil }
        let origin = inputView.textContainerOrigin
        var fraction: CGFloat = 0
        return layout.characterIndex(for: CGPoint(x: point.x - origin.x, y: point.y - origin.y), in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
    }

    public func ghost(of range: NSRange? = nil, in rect: NSRect, tint: PlatformColor? = nil, blurs: Bool = false, name: String? = nil) -> LoomTextGhost? {
        guard let layout = inputView.layoutManager, let container = inputView.textContainer else { return nil }
        let origin = inputView.textContainerOrigin, scale = editorWindow?.backingScaleFactor ?? 2
        let glyphs = range.map { layout.glyphRange(forCharacterRange: $0, actualCharacterRange: nil) }
            ?? layout.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        return LoomRaster.text(size: rect.size, scale: scale, space: editorWindow?.colorSpace?.cgColorSpace) {
            layout.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: origin.x - rect.minX, y: origin.y - rect.minY))
        }.map { LoomTextGhost($0, frame: rect, scale: scale, tint: tint?.cgColor, blurs: blurs, name: name) }
    }

    public func textColor(at index: Int) -> PlatformColor {
        textStorage.flatMap { PlatformTextAttributes.foreground(in: $0, at: index) } ?? editorTextColor ?? .text
    }

    public func textFont(at index: Int) -> PlatformFont {
        textStorage.flatMap { PlatformTextEffects.font(in: $0, at: index) } ?? inputView.font ?? .normal(.text)
    }

    public func setEffectColor(_ color: PlatformColor, forCharacterRange range: NSRange) {
        guard let layoutManager = inputView.layoutManager else { return }
        PlatformTextEffects.setTemporaryForegroundColor(color, on: layoutManager, for: range)
    }

    public func clearEffectColor(forCharacterRange range: NSRange) {
        guard let layoutManager = inputView.layoutManager else { return }
        PlatformTextEffects.clearTemporaryForegroundColor(on: layoutManager, for: range)
    }

    public func editorPoint(fromWindow point: CGPoint) -> CGPoint {
        view.editorMount.view.convert(point, from: nil)
    }

    public func observeTextChanges(_ block: @escaping () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: PlatformTextEffects.textDidChangeNotification, object: inputView, queue: .main) { _ in block() }
    }
}
