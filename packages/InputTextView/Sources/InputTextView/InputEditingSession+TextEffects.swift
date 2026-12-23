import Colors; import LoomCore; import LoomUI; import TelegramTheme
import Foundation
import PlatformServices

public final class EditorHiddenCaretIndicators {
    fileprivate var restorers: [() -> Void] = []

    public init() {}

    public func restore() {
        restorers.forEach { $0() }
        restorers.removeAll()
    }
}

extension InputEditingSession {
    public func attach(_ ghost: LoomTextGhost, below other: LoomTextGhost? = nil) { ghost.attach(to: view.editorMount.view, below: other) }

    public func motion(_ carrier: String, of ghost: LoomTextGhost) -> LoomKeyframePlayer.Target { ghost.motion(carrier, in: view.editorMount.view) }

    public var isEditorDark: Bool { inputView.isDark }

    public var editorTextColor: PlatformColor? { inputView.textColor }

    public var caretColor: PlatformColor {
        get { inputView.caretColor }
        set { inputView.caretColor = newValue }
    }

    public func hideCaretIndicators(into hidden: EditorHiddenCaretIndicators) {
        if let restore = inputView.hideCaret() { hidden.restorers.append(restore) }
    }

    public func ensureTextLayout() { layout.complete() }

    public func characterRange(intersecting rect: NSRect) -> NSRange {
        layout.range(in: rect.offsetBy(dx: -inputView.textContainerOrigin.x, dy: -inputView.textContainerOrigin.y))
    }

    public func textRect(forCharacterRange range: NSRange) -> NSRect {
        layout.rect(of: range).offsetBy(dx: inputView.textContainerOrigin.x, dy: inputView.textContainerOrigin.y)
    }

    public func hasGlyphs(forCharacterRange range: NSRange) -> Bool { layout.covers(range) }

    public func lineTextRects(forCharacterRange range: NSRange) -> [PlatformTextFragment] {
        let origin = inputView.textContainerOrigin
        return layout.lines(in: range).map { PlatformTextFragment(range: $0.range, rect: $0.rect.offsetBy(dx: origin.x, dy: origin.y)) }
    }

    public func characterIndex(at point: NSPoint) -> Int {
        layout.index(at: NSPoint(x: point.x - inputView.textContainerOrigin.x, y: point.y - inputView.textContainerOrigin.y))
    }

    public func ghost(of range: NSRange? = nil, in rect: NSRect, tint: PlatformColor? = nil, blurs: Bool = false, name: String? = nil) -> LoomTextGhost? {
        let origin = inputView.textContainerOrigin, scale = editorWindow?.backingScaleFactor ?? 2
        let range = range ?? characterRange(intersecting: rect)
        return LoomRaster.text(size: rect.size, scale: scale, space: view.editorMount.view.window?.colorSpace?.cgColorSpace) {
            layout.draw(range, at: CGPoint(x: origin.x - rect.minX, y: origin.y - rect.minY))
        }.map { LoomTextGhost($0, frame: rect, scale: scale, tint: tint?.cgColor, blurs: blurs, name: name) }
    }

    public func textColor(at index: Int) -> PlatformColor {
        .attribute(textStorage.attribute(.foregroundColor, at: index, effectiveRange: nil)) ?? editorTextColor ?? .text
    }

    public func textFont(at index: Int) -> LoomFont {
        LoomFont.attribute(textStorage.attribute(.font, at: index, effectiveRange: nil)) ?? inputView.font ?? .normal(.text)
    }

    public func setEffectColor(_ color: PlatformColor, forCharacterRange range: NSRange) { layout.setInk(color, in: range) }

    public func clearEffectColor(forCharacterRange range: NSRange) { layout.setInk(nil, in: range) }

    public func editorPoint(fromWindow point: NSPoint) -> NSPoint {
        view.editorMount.view.convert(point, from: nil)
    }

    public func observeTextChanges(_ block: @escaping () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: Platform.textDidChange, object: inputView, queue: .main) { _ in block() }
    }
}
