import AppKit
import LoomCore
import LoomUI

@available(macOS 12, *)
final class DocumentCaretPresentation {
    private static let document: Document? = {
        let bundle = Bundle.module
        let name = "rich.editor.caret"
        let candidate = bundle.resourceURL?.appendingPathComponent("Loom/\(name).loomb")
        let data = candidate.flatMap { try? Data(contentsOf: $0) }
            ?? bundle.url(forResource: name, withExtension: "loomb", subdirectory: "Loom").flatMap { try? Data(contentsOf: $0) }
        return data.flatMap { try? Document(data: $0, limits: .bundled) }
    }()

    private let view: LoomView
    private let projection = CALayer()
    private var published = Value.null

    init?(window: NSWindow?) {
        guard let document = Self.document else { return nil }
        view = LoomView(document: document, trust: .app, startsSources: false, rendersInitially: false)
        view.backgroundToken = "clear"
        view.adoptBacking(of: window)
        projection.name = "RichTextEditor.caret"
        projection.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]
        view.mountRenderedLayers(in: projection)
    }

    func update(in host: CALayer, bounds: CGRect, rect: CGRect, color: CGColor,
                focused: Bool, collapsed: Bool, tableSelected: Bool, blink: String?) {
        let facts = Value.record([
            "x": .double(rect.minX - bounds.minX), "y": .double(rect.minY - bounds.minY),
            "width": .double(rect.width), "height": .double(rect.height),
            "focused": .bool(focused), "collapsed": .bool(collapsed), "tableSelected": .bool(tableSelected),
        ])
        if host.sublayers?.first !== projection { host.insertSublayer(projection, at: 0) }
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
