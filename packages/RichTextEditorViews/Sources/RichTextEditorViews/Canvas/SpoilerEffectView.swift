import Foundation; import LoomCore; import LoomUI

@available(macOS 12, *)
public protocol SpoilerEffect: AnyObject {
    var surface: any LoomPageView { get }
    func update(size: CGSize, color: LoomColor, lineRects: [CGRect], wordRects: [CGRect])
    func dissolve()
}

@available(macOS 12, *)
final class DefaultSpoilerEffect: SpoilerEffect {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.spoiler-cover")
    private let page: LoomApplicationPage
    var surface: any LoomPageView { page.platformView }

    init(frame: CGRect) {
        page = LoomApplicationPage(id: "rich.editor.spoiler-cover", document: Self.document, context: .init(theme: .light, localize: { $0 }), initialState: [:], frame: frame, trust: .app)
        (surface.backgroundToken, surface.acceptsFocus, surface.hostHitTest) = ("clear", false, { _, _ in nil })
        (surface as? LoomView)?.hostAccessibilityHitTest = { _, _ in nil }
    }

    func update(size: CGSize, color: LoomColor, lineRects: [CGRect], wordRects: [CGRect]) {
        surface.performPresentationUpdate {
            if surface.frame.size != size { surface.setFrameSize(size) }
            if surface.theme.colors["editorSpoiler"] != color { var next = surface.theme; next.colors["editorSpoiler"] = color; surface.replaceTheme(next) }
            surface.dispatch("updateCover", [lineRects.map(DocumentFrame.init).loomValue, wordRects.map(DocumentFrame.init).loomValue])
            surface.updateNow()
        }
    }

    func dissolve() {
        var kept: LoomApplicationPage? = page
        page.onEvent = { [weak surface] _, _ in surface?.removeFromSuperview(); kept?.onEvent = nil; kept = nil }
        page.handle("dissolve")
    }
}
