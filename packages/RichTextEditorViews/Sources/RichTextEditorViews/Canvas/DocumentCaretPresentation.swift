import Foundation
import LoomCore
import LoomUI

@available(macOS 12, *)
final class DocumentCaretPresentation {
    private static let document = RichEditorLoom.document("rich.editor.caret")

    private let view: LoomView
    private let projection = SimpleLayer()
    private var published = Value.null

    init?(canvas: LoomView) {
        guard let document = Self.document else { return nil }
        view = LoomView(document: document, trust: .app, startsSources: false, rendersInitially: false)
        view.backgroundToken = "clear"
        view.adoptBacking(of: canvas.window)
        projection.name = "RichTextEditor.caret"
        view.mountRenderedLayers(in: projection)
    }

    func update(in canvas: LoomView, bounds: CGRect, rect: CGRect, color: LoomColor,
                focused: Bool, collapsed: Bool, tableSelected: Bool, blink: String?) {
        let facts = Value.record([
            "x": .double(rect.minX - bounds.minX), "y": .double(rect.minY - bounds.minY),
            "width": .double(rect.width), "height": .double(rect.height),
            "focused": .bool(focused), "collapsed": .bool(collapsed), "tableSelected": .bool(tableSelected),
        ])
        if canvas.layer?.sublayers?.first !== projection { canvas.layer?.insertSublayer(projection, at: 0) }
        if projection.frame != bounds { projection.frame = bounds }
        let colorChanged = view.theme.colors["editorCaret"] != color
        guard published != facts || colorChanged || blink != nil || view.frame.size != bounds.size else { return }
        view.performPresentationUpdate {
            if colorChanged { view.theme.colors["editorCaret"] = color }
            if view.frame.size != bounds.size { view.setFrameSize(bounds.size) }
            if published != facts {
                published = facts
                view.publish("caret", facts)
            }
            if let blink { view.runtime.handle(blink) }
            view.updateNow()
        }
    }
}
