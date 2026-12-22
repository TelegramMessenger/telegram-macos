import AppKit
import LoomTelegram
import LoomUI

@available(macOS 12, *)
public protocol SpoilerEffect: AnyObject {
    var surface: LoomView { get }
    func update(size: CGSize, color: CGColor, lineRects: [CGRect], wordRects: [CGRect])
    func dissolve(explodingAt _: CGPoint?, completion: @escaping () -> Void)
}

@available(macOS 12, *)
final class DefaultSpoilerEffect: SpoilerEffect {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.spoiler-cover")

    let surface: LoomView

    init(frame: NSRect) {
        surface = LoomView(document: Self.document, frame: frame, trust: .app, startsSources: false, rendersInitially: false, usesContextInk: true)
        surface.backgroundToken = "clear"
        surface.acceptsFocus = false
        surface.hostHitTest = { _, _ in nil }
        surface.hostAccessibilityHitTest = { _, _ in nil }
    }

    func update(size: CGSize, color: CGColor, lineRects: [CGRect], wordRects: [CGRect]) {
        let fillColor = color.copy(alpha: 1) ?? color
        surface.performPresentationUpdate {
            if surface.frame.size != size { surface.setFrameSize(size) }
            if surface.theme.colors["editorSpoiler"] != fillColor { surface.theme.colors["editorSpoiler"] = fillColor }
            surface.runtime.handle("updateCover", [lineRects.map(DocumentFrame.init).loomValue, wordRects.map(DocumentFrame.init).loomValue])
            surface.updateNow()
        }
    }

    func dissolve(explodingAt _: CGPoint?, completion: @escaping () -> Void) {
        surface.runtime.handle("dissolve")
        guard let duration = surface.runtime.value(of: "duration")?.asDouble, duration > 0 else {
            completion()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            surface.animator().alphaValue = 0
        }, completionHandler: { [weak surface] in
            surface?.removeFromSuperview()
            completion()
        })
    }
}
