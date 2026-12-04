import AppKit
import LoomUI
import TGUIKit

enum MainSplitLab {
    private static let contentDocument = try! LabLoom.compile("""
    VStack(spacing: 14) {
        for i in range(16) {
            Text("Conversation preview in the native navigation stack").lineLimit(1).fillWidth()
        }
    }.padding(16).fillWidth().fillHeight().background(.card)
    """)

    private final class FocusableView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private final class Pane: LoomSplitPane {
        let controller: ViewController

        init(_ controller: ViewController) { self.controller = controller }

        var splitPaneView: NSView { controller.view }
        var splitPaneInsets: NSEdgeInsets { controller.insets }
        func splitPanePrepare(frame: NSRect) { controller._frameRect = frame }
        func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool) {
            controller.setSlotInsets(leading: leading, trailing: trailing, relayout: relayout)
        }
        func splitPaneWillAppear(_ animated: Bool) { controller.viewWillAppear(animated) }
        func splitPaneDidAppear(_ animated: Bool) { controller.viewDidAppear(animated) }
        func splitPaneWillDisappear(_ animated: Bool) { controller.viewWillDisappear(animated) }
        func splitPaneDidDisappear(_ animated: Bool) { controller.viewDidDisappear(animated) }
    }

    private final class Shell: LoomSplitViewDelegate {
        let view: NSView
        let sidebar: ViewController
        let empty: ViewController
        let navigation: MajorNavigationController
        let content: LoomView
        private let sidebarPane: Pane
        private let navigationPane: Pane

        init(host: LabSide, env: LabEnv, useLoom: Bool, compact: Bool = false) {
            let frame = host.canvas.bounds
            sidebar = SplitLabController(role: .left, palette: env.palette, width: 300, height: frame.height)
            let body = LabLoom.make(MainSplitLab.contentDocument, env: env, size: NSSize(width: 380, height: frame.height), state: [:])
            content = body
            empty = NavigationScene.LabPage(body)
            let window = host.window as! Window
            navigation = MajorNavigationController(SplitLabController.self, empty, window)
            navigation.alwaysAnimate = true
            sidebarPane = Pane(sidebar)
            navigationPane = Pane(navigation)
            window.rootViewController = navigation
            let split = LoomSplitView(frame: frame)
            view = split
            split.collapseToSingle = true
            split.mustMinimisize = compact
            split.setProportion(.init(min: 650, max: 1250), state: .dual)
            split.delegate = self
            host.install(view)
            view.layoutSubtreeIfNeeded()
        }

        private func setSidebarInsets(single: Bool) {
            sidebar.insets = single ? NSEdgeInsets() : NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 0)
        }

        func splitViewDidNeedSwapToLayout(state: LoomSplitState) {
            guard let split = view as? LoomSplitView else { return }
            let single = state == .single
            if single && split.contains(pane: sidebarPane) { split.remove(pane: sidebarPane) }
            setSidebarInsets(single: single)
            if !single {
                if navigation.empty !== empty { navigation.empty = empty }
                let width: CGFloat = state == .minimisize ? 90 : 300
                if split.contains(pane: sidebarPane) {
                    split.updateStartSize(size: NSSize(width: width, height: width), pane: sidebarPane)
                } else {
                    split.insert(pane: sidebarPane, proportion: .init(min: width, max: width), at: 0)
                }
            }
            if !split.contains(pane: navigationPane) {
                split.insert(pane: navigationPane, proportion: .init(min: 380, max: .greatestFiniteMagnitude), at: single ? 0 : 1)
            }
            if single, navigation.empty !== sidebar { navigation.empty = sidebar }
        }

        func splitViewIsCanMinimisize() -> Bool { true }
        func splitViewShouldResize(at point: NSPoint) {}
        func splitResizeCursor(at point: NSPoint) -> NSCursor? { nil }

        func refreshTrailingPane() {
            (view as? LoomSplitView)?.setTrailing(pane: nil, width: 0, minimumLeadingWidth: 0)
        }
    }

    private static func render(_ view: NSView) -> CGImage? {
        let size = view.bounds.size
        let scale = view.window?.backingScaleFactor ?? 1
        guard let layer = view.layer,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        CATransaction.flush()
        layer.render(in: context)
        return context.makeImage()
    }

    static func shots(out: URL) throws {
        for dark in [false, true] {
            let env = Runner.env(dark: dark)
            NavigationScene.labTheme(env)
            for (mode, width) in [("dual", 900.0), ("compact", 900.0), ("single", 600.0)] {
                let directory = out.appendingPathComponent("\(mode)-\(dark ? "night" : "day")")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                func capture(useLoom: Bool) throws -> CGImage {
                    let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: width, height: 550), env: env, tgWindow: true)
                    defer { host.close() }
                    let shell = Shell(host: host, env: env, useLoom: useLoom, compact: mode == "compact")
                    let page = SplitLabController(role: .middle, palette: env.palette, width: 380, height: 550)
                    page.readyOnce()
                    shell.navigation.push(page, true)
                    pump(0.6)
                    precondition(shell.navigation.controller === page && page.view.window === host.window)
                    host.window.displayIfNeeded()
                    guard let image = render(host.canvas) else { throw CocoaError(.fileReadUnknown) }
                    LabImage.write(image, directory.appendingPathComponent(useLoom ? "loom.png" : "legacy.png"))
                    if useLoom, mode == "dual" {
                        let sidebarFocus = FocusableView(frame: NSRect(x: 16, y: 16, width: 40, height: 20))
                        let chatFocus = FocusableView(frame: sidebarFocus.frame)
                        shell.sidebar.view.addSubview(sidebarFocus)
                        page.view.addSubview(chatFocus)
                        precondition(host.window.makeFirstResponder(sidebarFocus))
                        precondition(host.window.firstResponder === sidebarFocus)
                        precondition(host.window.makeFirstResponder(chatFocus))
                        for width in [649, 900] {
                            host.window.setContentSize(NSSize(width: CGFloat(width), height: 550))
                            shell.view.layoutSubtreeIfNeeded()
                            precondition(shell.navigation.controller === page && shell.navigation.stackCount == 2)
                            precondition(host.window.firstResponder === chatFocus)
                        }
                    }
                    shell.navigation.back()
                    pump(0.6)
                    precondition(shell.navigation.controller === (mode == "single" ? shell.sidebar : shell.empty))
                    return image
                }
                let legacy = try capture(useLoom: false)
                let loom = try capture(useLoom: true)
                print("\(directory.lastPathComponent): \(LabImage.diff(legacy, loom, out: directory.appendingPathComponent("diff.png")).line)")
            }
        }
    }

    static func bench() {
        let env = Runner.env(dark: false)
        NavigationScene.labTheme(env)
        var opens: [[Double]] = [[], []]
        var openInstructions: [[Double]] = [[], []]
        var resizes: [[Double]] = [[], []]
        var resizeCPU: [[Double]] = [[], []]
        var resizeInstructions: [[Double]] = [[], []]
        for trial in 0..<12 {
            for side in (trial.isMultiple(of: 2) ? [0, 1] : [1, 0]) {
                autoreleasepool {
                    let instructions = PerfSide.counts().0
                    let start = CACurrentMediaTime()
                    let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: 900, height: 550), env: env, tgWindow: true)
                    defer { host.close() }
                    let shell = Shell(host: host, env: env, useLoom: side == 1)
                    host.window.displayIfNeeded()
                    CATransaction.flush()
                    let open = (CACurrentMediaTime() - start) * 1000
                    let openInstr = PerfSide.counts().0 - instructions
                    precondition(shell.navigation.controller.view.window === host.window)
                    let widths = Array(880..<940) + Array((880..<940).reversed())
                    ResizeBench.notifyLiveStart(shell.view)
                    let resizeInstr = PerfSide.counts().0
                    let cpuStart = PerfSide.mainCPUMS()
                    let resizeStart = CACurrentMediaTime()
                    for width in widths {
                        host.window.setContentSize(NSSize(width: CGFloat(width), height: 550))
                        shell.view.layoutSubtreeIfNeeded()
                        shell.refreshTrailingPane()
                        shell.view.layoutSubtreeIfNeeded()
                        host.window.displayIfNeeded()
                        CATransaction.flush()
                    }
                    ResizeBench.notifyLiveEnd(shell.view)
                    precondition(shell.navigation.view.frame.width == CGFloat(widths.last!))
                    precondition(shell.content.frame.width == CGFloat(widths.last! - 300))
                    if trial > 0 {
                        opens[side].append(open)
                        openInstructions[side].append(openInstr)
                        resizes[side].append((CACurrentMediaTime() - resizeStart) * 1000 / Double(widths.count))
                        resizeCPU[side].append((PerfSide.mainCPUMS() - cpuStart) / Double(widths.count))
                        resizeInstructions[side].append((PerfSide.counts().0 - resizeInstr) * 1000 / Double(widths.count))
                    }
                }
            }
        }
        func report(_ name: String, values: [[Double]]) {
            let medians = values.map { $0.sorted()[$0.count / 2] }
            print(String(format: "%@: %.3f vs %.3f (%.2fx)", name, medians[0], medians[1], medians[1] / medians[0]))
        }
        print("main split: legacy vs Loom, 11 warm opens and 120 resize steps per trial")
        report("open ms", values: opens)
        report("open main M instructions", values: openInstructions)
        report("resize wall ms/step", values: resizes)
        report("resize main CPU ms/step", values: resizeCPU)
        report("resize main K instructions/step", values: resizeInstructions)
    }
}
