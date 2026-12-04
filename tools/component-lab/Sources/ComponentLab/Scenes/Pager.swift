import AppKit
import LoomCore
import LoomUI

enum PagerScene: LabScene {
    static let name = "pager"
    static let summary = "TGUIKit SectionViewController page switching (select and trackpad paging) vs the in-document Loom Pager (E-168)"

    static let size = SectionsScene.size

    static let loomSource: String = {
        let pages = (0..<3).map { SectionsScene.pageSource($0) }.joined(separator: "\n")
        return "Pager(selection: $page) {\n\(pages)\n}.frame(width: \(Int(size.width)), height: \(Int(size.height)))"
    }()

    static let point = NSPoint(x: 200, y: 120)

    static func setup(selected: Int) -> LabInput {
        .act(legacy: { root in
            (root.window as? LabTGWindow)?.pointer = root.convert(point, to: nil)
            SectionsScene.section(root)?.viewWillAppear(false)
            SectionsScene.section(root)?.viewDidAppear(false)
            if selected != 0 { SectionsScene.section(root)?.select(selected, false) }
        }, loom: { view in
            (view.window as? LabWindow)?.pointer = view.convert(point, to: nil)
        })
    }

    static func select(_ index: Int) -> LabInput {
        .act(legacy: { root in SectionsScene.section(root)?.select(index, true) }, loom: { view in
            guard let view = view as? LoomView else { return }
            view.runtime.set("page", .int(index))
            view.updateNow()
        })
    }

    static func drag(_ steps: [(CGFloat, Int64, UInt64)]) -> LabInput {
        func events() -> [NSEvent] {
            steps.compactMap { (d, p, ms) in SectionsScene.scroll(d, phase: p, at: SectionsScene.clock + ms * 1_000_000) }
        }
        return .act(legacy: { root in
            for e in events() { root.window?.sendEvent(e) }
        }, loom: { view in
            for e in events() { (view as? LoomView)?.scrollWheel(with: e, at: point) }
        })
    }

    static func variant(_ name: String, selected: Int = 0, inputs: [LabInput], animate: LabInput?) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: SectionsScene.legacy, loom: loomSource, decls: "state page = 0")
        v.state = ["page": .int(selected)]
        v.tgWindow = true
        v.inputs = inputs
        v.animate = animate
        return v
    }

    static func variants() -> [LabVariant] {
        let began = SectionsScene.began, changed = SectionsScene.changed, ended = SectionsScene.ended
        let dragBack: [(CGFloat, Int64, UInt64)] = [(0, began, 0), (-30, changed, 16), (-30, changed, 32), (-30, changed, 48)]
        let dragFar: [(CGFloat, Int64, UInt64)] = [(0, began, 0), (-60, changed, 16), (-60, changed, 32), (-60, changed, 48)]
        return [
            variant("first", inputs: [setup(selected: 0)], animate: nil),
            variant("parked", inputs: [setup(selected: 0), drag(Array(dragBack.prefix(2)))], animate: nil),
            variant("select-next", inputs: [setup(selected: 0)], animate: select(1)),
            variant("select-previous", selected: 1, inputs: [setup(selected: 1)], animate: select(0)),
            variant("select-far", inputs: [setup(selected: 0)], animate: select(2)),
            variant("drag-settle-back", inputs: [setup(selected: 0), drag(dragBack)], animate: drag([(0, ended, 600)])),
            variant("drag-switch", inputs: [setup(selected: 0), drag(dragFar)], animate: drag([(0, ended, 600)])),
            variant("drag-fling", inputs: [setup(selected: 0), drag(dragBack)], animate: drag([(0, ended, 60)])),
        ]
    }
}
