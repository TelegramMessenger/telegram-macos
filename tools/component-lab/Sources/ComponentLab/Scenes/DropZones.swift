import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

final class LabDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var draggingLocation: NSPoint
    weak var window: NSWindow?

    init(files: [String], location: NSPoint, window: NSWindow?) {
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("loom.lab.drop.\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(files.map { URL(fileURLWithPath: $0) as NSURL })
        draggingLocation = location
        self.window = window
    }

    deinit { draggingPasteboard.releaseGlobally() }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

final class LabDropController: ViewController {
    var items: [DragItem] = []
    override func draggingItems(for pasteboard: NSPasteboard) -> [DragItem] { items }
}

enum DropZonesScene: LabScene {
    static let name = "dropzones"
    static let summary = "TGUIKit DraggingView drop cards (chat and preview sender) vs Loom dropKinds/onDropHover/onDrop with the prelude DropZones and DropCard (E-162.1)"

    static let size = NSSize(width: 420, height: 301)

    struct Card {
        var title: String
        var desc: String
    }

    static let files = Card(title: "Drop files here", desc: "to send them without compression")
    static let quick = Card(title: "Drop files here", desc: "to send them in a quick way")
    static let edit = Card(title: "Drop file here", desc: "to replace the media")
    static let add = Card(title: "Add 3 Items", desc: "")
    static let long = Card(title: "Drop a very long title that wraps over more than one line of the card and is cut in the middle", desc: "with a description")

    final class Root: NSView {
        override var isFlipped: Bool { true }
        let dragging: DraggingView
        let controller: LabDropController
        init(cards: [Card], size: NSSize) {
            dragging = DraggingView(frame: NSRect(origin: .zero, size: size))
            controller = LabDropController(frame: NSRect(origin: .zero, size: size))
            super.init(frame: NSRect(origin: .zero, size: size))
            controller.items = cards.map { DragItem(title: $0.title, desc: $0.desc, handler: {}) }
            dragging.controller = controller
            addSubview(dragging)
        }
        required init?(coder: NSCoder) { fatalError() }
    }

    static func legacy(_ env: LabEnv, _ cards: [Card], _ size: NSSize) -> NSView {
        updateTheme(PresentationTheme(colors: env.palette, search: presentation.search, inputTheme: presentation.inputTheme))
        return Root(cards: cards, size: size)
    }

    static func loom(_ cards: [Card], _ size: NSSize) -> String {
        var body = ""
        for (i, c) in cards.enumerated() {
            body += "DropCard(title: \"\(c.title)\", desc: \"\(c.desc)\", targeted: over == \(i)).onDropHover { if hovering { over = \(i) } else { if over == \(i) { over = -1 } } }.onDrop { dropped = \(i) } "
        }
        return "ZStack(alignment: .topLeading) { if dragging { DropZones { \(body)} } }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card).dropKinds(\"files,image\").onDropHover { dragging = hovering }"
    }

    static let decls = "state dragging = false\nstate over = -1\nstate dropped = -1"

    static func point(_ root: NSView, _ p: CGPoint) -> NSPoint { root.convert(p, to: nil) }

    static func legacyDrag(_ p: CGPoint, enter: Bool) -> (NSView) -> Void {
        { root in
            guard let root = root as? Root, let window = root.window else { return }
            let location = point(root, p)
            (window as? LabWindow)?.pointer = location
            let info = LabDraggingInfo(files: ["/tmp/a.jpg"], location: location, window: window)
            if enter { _ = root.dragging.draggingEntered(info) } else { _ = root.dragging.draggingUpdated(info) }
        }
    }

    static func loomDrag(_ p: CGPoint, enter: Bool) -> (NSView) -> Void {
        { v in
            guard let v = v as? LoomView, let window = v.window else { return }
            let info = LabDraggingInfo(files: ["/tmp/a.jpg"], location: v.convert(p, to: nil), window: window)
            if enter { _ = v.draggingEntered(info) } else { _ = v.draggingUpdated(info) }
        }
    }

    static func enter(_ p: CGPoint) -> LabInput { .act(legacy: legacyDrag(p, enter: true), loom: loomDrag(p, enter: true)) }
    static func move(_ p: CGPoint) -> LabInput { .act(legacy: legacyDrag(p, enter: false), loom: loomDrag(p, enter: false)) }
    static let exit: LabInput = .act(legacy: { root in (root as? Root)?.dragging.draggingExited(nil) }, loom: { v in (v as? LoomView)?.draggingExited(nil) })

    static func variant(_ name: String, _ cards: [Card], _ inputs: [LabInput], animate: LabInput? = nil, size: NSSize = size) -> LabVariant {
        LabVariant(name: name, size: size, legacy: { legacy($0, cards, size) }, loom: loom(cards, size), decls: decls, inputs: inputs, animate: animate)
    }

    static func variants() -> [LabVariant] {
        let top = CGPoint(x: 210, y: 40)
        let middle = CGPoint(x: 210, y: 150)
        let bottom = CGPoint(x: 210, y: 260)
        let margin = CGPoint(x: 4, y: 150)
        return [
            variant("idle", [files, quick], []),
            variant("one", [add], [enter(middle)]),
            variant("one-margin", [add], [enter(margin)]),
            variant("edit", [edit], [enter(middle)]),
            variant("two-first", [files, quick], [enter(top)]),
            variant("two-second", [files, quick], [enter(bottom)]),
            variant("two-move", [files, quick], [enter(top), move(bottom)]),
            variant("three-last", [files, quick, edit], [enter(bottom)]),
            variant("three-middle", [files, quick, edit], [enter(middle)]),
            variant("long", [long], [enter(margin)]),
            variant("three-even-height", [files, quick, edit], [enter(bottom)], size: NSSize(width: 420, height: 302)),
            variant("two-even-height", [files, quick], [enter(bottom)], size: NSSize(width: 420, height: 302)),
            variant("exit", [files, quick], [enter(top), exit]),
            variant("fade-in", [files, quick], [], animate: enter(top)),
            variant("fade-out", [files, quick], [enter(top)], animate: exit),
            variant("anim-move", [files, quick], [enter(top)], animate: move(bottom)),
        ]
    }
}
