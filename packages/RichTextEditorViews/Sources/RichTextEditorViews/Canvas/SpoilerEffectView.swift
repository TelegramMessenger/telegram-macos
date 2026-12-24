import Foundation; import LoomCore; import LoomUI

@available(macOS 12, *)
public protocol SpoilerEffect: AnyObject {
    var surface: LoomView { get }
    func update(size: CGSize, color: LoomColor, lineRects: [CGRect], wordRects: [CGRect])
    func dissolve()
}

@available(macOS 12, *)
final class DefaultSpoilerEffect: SpoilerEffect {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.spoiler-cover")

    let surface: LoomView

    init(frame: CGRect) {
        surface = LoomView(document: Self.document, frame: frame, trust: .app, startsSources: false, rendersInitially: false, usesContextInk: true)
        surface.backgroundToken = "clear"
        surface.acceptsFocus = false
        surface.hostHitTest = { _, _ in nil }
        surface.hostAccessibilityHitTest = { _, _ in nil }
        surface.onEmit = { [weak surface] _, _ in surface?.removeFromSuperview() }
    }

    func update(size: CGSize, color: LoomColor, lineRects: [CGRect], wordRects: [CGRect]) {
        surface.performPresentationUpdate {
            if surface.frame.size != size { surface.setFrameSize(size) }
            if surface.theme.colors["editorSpoiler"] != color { surface.theme.colors["editorSpoiler"] = color }
            surface.runtime.handle("updateCover", [lineRects.map(DocumentFrame.init).loomValue, wordRects.map(DocumentFrame.init).loomValue])
            surface.updateNow()
        }
    }

    func dissolve() { surface.handle("dissolve") }
}
