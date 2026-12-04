import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum SectionsScene: LabScene {
    static let name = "sections"
    static let summary = "TGUIKit SectionViewController page switching (select and trackpad paging) vs LoomSectionView (K-009)"

    static let size = NSSize(width: 400, height: 240)

    static func pageSource(_ i: Int) -> String {
        let fills = [".accent", ".red", ".green"]
        return """
        VStack(spacing: 10) {
            Text("Section \(i + 1)").font(.title).foreground(.text)
            Rect().fill(\(fills[i % 3])).frame(width: \(80 + i * 40), height: 40).cornerRadius(8)
        }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
        """
    }

    static func page(_ i: Int, _ env: LabEnv) -> LoomView {
        let view = LabLoom.make(try! LabLoom.compile(pageSource(i)), env: env, size: size, state: [:])
        view.updateNow()
        return view
    }

    final class LegacyHost: NSView {
        override var isFlipped: Bool { true }
        var section: SectionViewController?
    }

    static func legacy(_ env: LabEnv) -> NSView {
        NavigationScene.labTheme(env)
        let host = LegacyHost(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        let items = (0..<3).map { i in SectionControllerItem(title: { "" }, controller: NavigationScene.LabPage(page(i, env))) }
        let section = SectionViewController(sections: items, selected: 0, hasBar: false)
        section._frameRect = host.bounds
        section.loadViewIfNeeded(host.bounds)
        section.view.frame = host.bounds
        host.addSubview(section.view)
        host.section = section
        return host
    }

    static func loomWrap(_ first: LoomView, _ env: LabEnv) -> NSView {
        let view = LoomSectionView(frame: NSRect(origin: .zero, size: size), pages: [first, page(1, env), page(2, env)])
        view.layer?.backgroundColor = env.palette.background.cgColor
        return view
    }

    static func section(_ root: NSView) -> SectionViewController? { (root as? LegacyHost)?.section }

    static func setup(selected: Int) -> LabInput {
        .act(legacy: { root in
            (root.window as? LabTGWindow)?.pointer = root.convert(NSPoint(x: 200, y: 120), to: nil)
            section(root)?.viewWillAppear(false)
            section(root)?.viewDidAppear(false)
            if selected != 0 { section(root)?.select(selected, false) }
        }, loom: { wrap in
            (wrap.window as? LabWindow)?.pointer = wrap.convert(NSPoint(x: 200, y: 120), to: nil)
            if selected != 0 { (wrap as? LoomSectionView)?.select(selected, animated: false) }
        })
    }

    static func select(_ index: Int) -> LabInput {
        .act(legacy: { root in section(root)?.select(index, true) }, loom: { wrap in (wrap as? LoomSectionView)?.select(index, animated: true) })
    }

    static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4

    static func scroll(_ finger: CGFloat, phase: Int64, at time: UInt64) -> NSEvent? {
        let dx = Int32(LoomNavigationView.isScrollInverted ? finger : -finger)
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0) else { return nil }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        e.timestamp = time
        return NSEvent(cgEvent: e)
    }

    static var clock: UInt64 = 1_000_000_000_000

    static func drag(_ steps: [(CGFloat, Int64, UInt64)]) -> LabInput {
        func events() -> [NSEvent] {
            steps.compactMap { (d, p, ms) in scroll(d, phase: p, at: clock + ms * 1_000_000) }
        }
        return .act(legacy: { root in
            for e in events() { root.window?.sendEvent(e) }
        }, loom: { wrap in
            for e in events() { (wrap as? LoomSectionView)?.handleScrollEvent(e) }
        })
    }

    static func variant(_ name: String, inputs: [LabInput], animate: LabInput?) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: legacy, loom: pageSource(0))
        v.tgWindow = true
        v.loomWrap = loomWrap
        v.inputs = inputs
        v.animate = animate
        return v
    }

    static func variants() -> [LabVariant] {
        let dragBack: [(CGFloat, Int64, UInt64)] = [(0, began, 0), (-30, changed, 16), (-30, changed, 32), (-30, changed, 48)]
        let dragFar: [(CGFloat, Int64, UInt64)] = [(0, began, 0), (-60, changed, 16), (-60, changed, 32), (-60, changed, 48)]
        return [
            variant("first", inputs: [setup(selected: 0)], animate: nil),
            variant("select-next", inputs: [setup(selected: 0)], animate: select(1)),
            variant("select-previous", inputs: [setup(selected: 1)], animate: select(0)),
            variant("select-far", inputs: [setup(selected: 0)], animate: select(2)),
            variant("drag-settle-back", inputs: [setup(selected: 0), drag(dragBack)], animate: drag([(0, ended, 600)])),
            variant("drag-switch", inputs: [setup(selected: 0), drag(dragFar)], animate: drag([(0, ended, 600)])),
            variant("drag-fling", inputs: [setup(selected: 0), drag(dragBack)], animate: drag([(0, ended, 60)])),
        ]
    }
}
