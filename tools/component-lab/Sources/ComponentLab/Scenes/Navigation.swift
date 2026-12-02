import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum NavigationScene: LabScene {
    static let name = "navigation"
    static let summary = "TGUIKit NavigationViewController push, pop and swipe back vs LoomNavigationView (K-009)"

    static let size = NSSize(width: 400, height: 300)
    static let pointer = NSPoint(x: 200, y: 150)

    static let rootPage = """
    VStack(spacing: 12) {
        Text("Root screen").font(.title).foreground(.text)
        HStack(spacing: 8) { Rect().fill(.accent).frame(width: 60, height: 40).cornerRadius(8) Rect().fill(.red).frame(width: 60, height: 40).cornerRadius(8) }
        Text("Settings, chats and folders").foreground(.secondary)
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.background)
    """

    static let pushedPage = """
    VStack(spacing: 10) {
        Text("Pushed screen").font(.title).foreground(.text)
        Rect().fill(.green).frame(width: 140, height: 50).cornerRadius(10)
        Text("Back with a two-finger swipe").foreground(.accent)
    }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)
    """

    final class LabPage: ViewController {
        let content: NSView
        init(_ content: NSView) {
            self.content = content
            super.init()
            bar = .init(height: 0)
        }
        override func loadView() {
            super.loadView()
            content.frame = view.bounds
            content.autoresizingMask = [.width, .height]
            view.addSubview(content)
            readyOnce()
        }
        override func viewDidResized(_ size: NSSize) {
            super.viewDidResized(size)
            content.frame = NSRect(origin: .zero, size: size)
        }
    }

    final class LegacyHost: NSView {
        override var isFlipped: Bool { true }
        var navigation: NavigationViewController?
    }

    static func labTheme(_ env: LabEnv) {
        updateTheme(PresentationTheme(colors: env.palette, search: presentation.search, inputTheme: presentation.inputTheme))
    }

    static func page(_ source: String, _ env: LabEnv) -> LoomView {
        let doc = try! LabLoom.compile(source)
        let view = LabLoom.make(doc, env: env, size: size, state: [:])
        view.updateNow()
        return view
    }

    static func legacy(_ env: LabEnv) -> NSView {
        labTheme(env)
        let host = LegacyHost(frame: NSRect(origin: .zero, size: size))
        host.wantsLayer = true
        let nav = NavigationViewController(LabPage(page(rootPage, env)), nil)
        nav._frameRect = host.bounds
        nav.loadViewIfNeeded(host.bounds)
        nav.view.frame = host.bounds
        host.addSubview(nav.view)
        host.navigation = nav
        return host
    }

    static func loomWrap(_ root: LoomView, _ env: LabEnv) -> NSView {
        LoomNavigationView(frame: NSRect(origin: .zero, size: size), root: root, style: .init(backdrop: env.palette.listBackground.cgColor))
    }

    static func nav(_ root: NSView) -> NavigationViewController? { (root as? LegacyHost)?.navigation }

    static func setup(push: Bool) -> LabInput {
        .act(legacy: { root in
            guard let nav = nav(root) else { return }
            (root.window as? LabTGWindow)?.pointer = root.convert(pointer, to: nil)
            nav.viewWillAppear(false)
            nav.viewDidAppear(false)
            if push {
                let env = Runner.env(dark: presentation.colors.isDark)
                nav.push(LabPage(page(pushedPage, env)), false)
            }
        }, loom: { wrap in
            (wrap.window as? LabWindow)?.pointer = wrap.convert(pointer, to: nil)
            guard push, let nav = wrap as? LoomNavigationView else { return }
            nav.push(page(pushedPage, Runner.env(dark: presentation.colors.isDark)), animated: false)
        })
    }

    static func pushInput() -> LabInput {
        .act(legacy: { root in
            nav(root)?.push(LabPage(page(pushedPage, Runner.env(dark: presentation.colors.isDark))), true)
        }, loom: { wrap in
            (wrap as? LoomNavigationView)?.push(page(pushedPage, Runner.env(dark: presentation.colors.isDark)))
        })
    }

    static func popInput() -> LabInput {
        .act(legacy: { root in nav(root)?.back() }, loom: { wrap in (wrap as? LoomNavigationView)?.pop() })
    }

    static func scroll(_ finger: CGFloat, phase: Int64) -> NSEvent? {
        let dx = Int32(LoomNavigationView.isScrollInverted ? finger : -finger)
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0) else { return nil }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        return NSEvent(cgEvent: e)
    }

    static func swipe(_ steps: [(CGFloat, Int64)]) -> LabInput {
        .act(legacy: { root in
            for (d, p) in steps { if let e = scroll(d, phase: p) { root.window?.sendEvent(e) } }
        }, loom: { wrap in
            for (d, p) in steps { if let e = scroll(d, phase: p) { (wrap as? LoomNavigationView)?.handleSwipeEvent(e) } }
        })
    }

    static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4

    static func variant(_ name: String, inputs: [LabInput], animate: LabInput?) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: legacy, loom: rootPage)
        v.tgWindow = true
        v.loomWrap = loomWrap
        v.inputs = inputs
        v.animate = animate
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("root", inputs: [setup(push: false)], animate: nil),
            variant("pushed", inputs: [setup(push: true)], animate: nil),
            variant("push", inputs: [setup(push: false)], animate: pushInput()),
            variant("pop", inputs: [setup(push: true)], animate: popInput()),
            variant("swipe-fail", inputs: [setup(push: true), swipe([(4, began), (4, changed), (40, changed), (40, changed)])], animate: swipe([(0, ended)])),
            variant("swipe-back", inputs: [setup(push: true), swipe([(4, began), (4, changed), (70, changed), (70, changed)])], animate: swipe([(0, ended)])),
        ]
    }
}

extension NavigationScene {
    static func perfReport(count: Int) {
        var results: [String: [String: Double]] = [:]
        for side in ["legacy", "loom"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            p.arguments = ["--nav-perf-side", side, String(count)]
            let pipe = Pipe()
            p.standardOutput = pipe
            try? p.run()
            p.waitUntilExit()
            var r: [String: Double] = [:]
            for line in String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n") where line.hasPrefix("perf ") {
                let kv = line.dropFirst(5).split(separator: "=")
                if kv.count == 2, let d = Double(kv[1]) { r[String(kv[0])] = d }
            }
            results[side] = r
        }
        let l = results["legacy"] ?? [:], m = results["loom"] ?? [:]
        print("navigation perf x\(count) pushes and pops: legacy vs loom")
        for (key, unit) in [("push", "ms per push"), ("pop", "ms per pop"), ("pushAnimCPU", "ms CPU per 0.4 s push animation over an idle run loop"), ("popAnimCPU", "ms CPU per 0.4 s pop animation over an idle run loop"), ("baselineCPU", "ms CPU of the idle run loop per 0.42 s"), ("swipeEvent", "ms per swipe event"), ("memory", "KB for the stack"), ("idleCPU", "ms/2s"), ("layers", "layers at depth"), ("views", "views at depth"), ("released", "popped pages freed"), ("sectionCreate", "ms to create sections with 3 pages"), ("select", "ms per animated section switch")] {
            let a = l[key] ?? -1, b = m[key] ?? -1
            let ratio = a > 0 ? String(format: " (%.2fx)", b / a) : ""
            print(String(format: "  %@: %.3f vs %.3f %@%@", key, a, b, unit, ratio))
        }
    }

    static func perfSide(_ side: String, count: Int) {
        let env = Runner.env(dark: false)
        labTheme(env)
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env, tgWindow: true)
        (host.window as? LabTGWindow)?.pointer = NSPoint(x: 200, y: 150)
        var weakPages: [() -> Bool] = []
        let contents = (0...count).map { i in page(i == 0 ? rootPage : pushedPage, env) }
        pump(0.3)
        let mem0 = PerfSide.footprintKB()
        var pushMS = 0.0, popMS = 0.0, pushCPU = 0.0, popCPU = 0.0, swipeMS = 0.0
        let legacy = side == "legacy"
        var nav: NavigationViewController?
        var loomNav: LoomNavigationView?
        autoreleasepool {
            if legacy {
                let n = NavigationViewController(LabPage(contents[0]), nil)
                n._frameRect = host.canvas.bounds
                n.loadViewIfNeeded(host.canvas.bounds)
                n.view.frame = host.canvas.bounds
                host.install(n.view)
                n.viewWillAppear(false)
                n.viewDidAppear(false)
                nav = n
            } else {
                let n = LoomNavigationView(frame: host.canvas.bounds, root: contents[0], style: .init(backdrop: env.palette.listBackground.cgColor))
                host.install(n)
                loomNav = n
            }
        }
        CATransaction.flush()
        pump(0.3)
        var baseline = 0.0
        for _ in 0..<5 {
            let c0 = PerfSide.cpuMS()
            pump(0.42)
            baseline += (PerfSide.cpuMS() - c0) / 5
            pump(0.05)
        }
        for i in 1...count {
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy {
                    let c = LabPage(contents[i])
                    weakPages.append { [weak c] in c == nil }
                    nav?.push(c, true)
                } else {
                    nav = nil
                    loomNav?.push(contents[i])
                }
                CATransaction.flush()
                pushMS += (CACurrentMediaTime() - t) * 1000
            }
            let c0 = PerfSide.cpuMS()
            pump(0.42)
            pushCPU += PerfSide.cpuMS() - c0
            pump(0.05)
        }
        let memory = PerfSide.footprintKB() - mem0
        let layers = Double(host.canvas.layer.map(PerfSide.countLayers) ?? 0)
        let views = Double(PerfSide.countViews(host.canvas))
        let c1 = PerfSide.cpuMS()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let idle = PerfSide.cpuMS() - c1
        let steps = 40
        if let window = host.window as? LabTGWindow {
            let t = CACurrentMediaTime()
            for s in 0..<steps {
                let phase: Int64 = s == 0 ? began : changed
                guard let e = scroll(s == 0 ? 4 : 2, phase: phase) else { continue }
                if legacy { window.sendEvent(e) } else { loomNav?.handleSwipeEvent(e) }
                CATransaction.flush()
            }
            swipeMS = (CACurrentMediaTime() - t) * 1000 / Double(steps)
            if let e = scroll(0, phase: ended) { if legacy { window.sendEvent(e) } else { loomNav?.handleSwipeEvent(e) } }
            pump(0.5)
        }
        for _ in 1...count {
            let before = legacy ? (nav?.stackCount ?? 0) : (loomNav?.pages.count ?? 0)
            guard before > 1 else { break }
            autoreleasepool {
                let t = CACurrentMediaTime()
                if legacy { nav?.back() } else { loomNav?.pop() }
                CATransaction.flush()
                popMS += (CACurrentMediaTime() - t) * 1000
            }
            let c0 = PerfSide.cpuMS()
            pump(0.42)
            popCPU += PerfSide.cpuMS() - c0
            pump(0.05)
        }
        pump(0.3)
        var freed = 0.0
        if legacy {
            freed = Double(weakPages.filter { $0() }.count) / Double(max(1, weakPages.count))
        } else {
            let alive = (loomNav?.subviews.count ?? 0)
            freed = alive == 1 ? 1 : 0
        }
        host.install(NSView())
        pump(0.2)
        var selectMS = 0.0
        let sectionPages = (0..<3).map { SectionsScene.page($0, env) }
        var legacySection: SectionViewController?
        var loomSection: LoomSectionView?
        let s0 = CACurrentMediaTime()
        if legacy {
            let items = sectionPages.map { SectionControllerItem(title: { "" }, controller: LabPage($0)) }
            let sc = SectionViewController(sections: items, selected: 0, hasBar: false)
            sc._frameRect = host.canvas.bounds
            sc.loadViewIfNeeded(host.canvas.bounds)
            sc.view.frame = host.canvas.bounds
            host.install(sc.view)
            sc.viewWillAppear(false)
            sc.viewDidAppear(false)
            legacySection = sc
        } else {
            let sv = LoomSectionView(frame: host.canvas.bounds, pages: sectionPages)
            host.install(sv)
            loomSection = sv
        }
        CATransaction.flush()
        let sectionCreate = (CACurrentMediaTime() - s0) * 1000
        pump(0.3)
        for i in 0..<count {
            let t = CACurrentMediaTime()
            if legacy { legacySection?.select((i + 1) % 2, true) } else { loomSection?.select((i + 1) % 2, animated: true) }
            CATransaction.flush()
            selectMS += (CACurrentMediaTime() - t) * 1000
            pump(0.47)
        }
        print("perf sectionCreate=\(sectionCreate)")
        print("perf select=\(selectMS / Double(count))")
        let n = Double(count)
        print("perf push=\(pushMS / n)")
        print("perf pop=\(popMS / n)")
        print("perf pushAnimCPU=\(max(0, pushCPU / n - baseline))")
        print("perf popAnimCPU=\(max(0, popCPU / n - baseline))")
        print("perf baselineCPU=\(baseline)")
        print("perf swipeEvent=\(swipeMS)")
        print("perf memory=\(memory)")
        print("perf idleCPU=\(idle)")
        print("perf layers=\(layers)")
        print("perf views=\(views)")
        print("perf released=\(freed)")
    }
}
