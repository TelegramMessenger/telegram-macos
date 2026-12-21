import CoreGraphics
import Foundation
import LoomUI

@available(macOS 12, *)
final class DocumentMarkedTextPresentation {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.marked-text")

    private let ink = LoomContextInk(document: document)

    func paint(size: CGSize, segments: [CGRect], viewport: CGRect, color: CGColor) -> LoomContextPaint? {
        guard !segments.isEmpty else { return nil }
        ink.prepare(state: [
            "dirty": .record([
                "left": .double(viewport.minX), "top": .double(viewport.minY),
                "right": .double(viewport.maxX), "bottom": .double(viewport.maxY)
            ]),
            "segments": .list(segments.enumerated().map { index, rect in .record([
                "key": .int(index), "x": .double(rect.minX), "top": .double(rect.minY),
                "bottom": .double(rect.maxY), "width": .double(rect.width)
            ]) })
        ], size: size, theme: LoomTheme(colors: ["editorMarkedText": color], isDark: false))
        return .prepared(ink)
    }
}
