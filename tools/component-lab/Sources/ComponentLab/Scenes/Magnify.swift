import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum MagnifyScene: LabScene {
    static let name = "magnify"
    static let summary = "TGUIKit MagnifyView vs LoomMagnifyView with the same LoomView page as content (K-021)"

    static let size = NSSize(width: 240, height: 160)
    static let content = NSSize(width: 160, height: 100)

    static let page = """
    ZStack(alignment: .topLeading) {
        VStack(spacing: 0) {
            HStack(spacing: 0) { Rect().fill("#ff2d55").frame(width: 40, height: 25) Rect().fill("#ffcc00").frame(width: 40, height: 25) Rect().fill("#34c759").frame(width: 40, height: 25) Rect().fill("#007aff").frame(width: 40, height: 25) }
            HStack(spacing: 0) { Rect().fill("#5856d6").frame(width: 40, height: 25) Rect().fill("#ff9500").frame(width: 40, height: 25) Rect().fill("#30b0c7").frame(width: 40, height: 25) Rect().fill("#af52de").frame(width: 40, height: 25) }
            HStack(spacing: 0) { Rect().fill("#000000").frame(width: 40, height: 25) Rect().fill("#ffffff").frame(width: 40, height: 25) Rect().fill("#ff2d55").frame(width: 40, height: 25) Rect().fill("#34c759").frame(width: 40, height: 25) }
            HStack(spacing: 0) { Rect().fill("#ffcc00").frame(width: 40, height: 25) Rect().fill("#007aff").frame(width: 40, height: 25) Rect().fill("#000000").frame(width: 40, height: 25) Rect().fill("#ff9500").frame(width: 40, height: 25) }
        }
        Text("Zoom").font(size: 20, weight: "bold").color("#ffffff").padding(leading: 50, top: 36)
    }.frame(width: 160, height: 100)
    """

    static let picture: CGImage = {
        let w = Int(content.width * 2), h = Int(content.height * 2)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let colors = ["#ff2d55", "#ffcc00", "#34c759", "#007aff", "#5856d6", "#ff9500", "#30b0c7", "#af52de", "#000000", "#ffffff"]
        for r in 0..<10 {
            for c in 0..<16 {
                ctx.setFillColor(BackgroundsScene.color(colors[(c * 3 + r * 7) % colors.count]).cgColor)
                ctx.fill(CGRect(x: c * 20, y: r * 20, width: 20, height: 20))
            }
        }
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: CGRect(x: 60, y: 30, width: 200, height: 140))
        return ctx.makeImage()!
    }()

    static func makePage(_ env: LabEnv) -> NSView {
        let view = NSView(frame: NSRect(origin: .zero, size: content))
        view.wantsLayer = true
        view.layer?.contents = picture
        view.layer?.contentsGravity = .resize
        return view
    }

    static func legacy(_ env: LabEnv) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        let magnify = MagnifyView(makePage(env), contentSize: content)
        magnify.frame = container.bounds
        container.addSubview(magnify)
        magnify.layoutSubtreeIfNeeded()
        return container
    }

    static func wrap(_ view: LoomView, _ env: LabEnv) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        let magnify = LoomMagnifyView(makePage(env), contentSize: content)
        magnify.frame = container.bounds
        container.addSubview(magnify)
        magnify.layoutSubtreeIfNeeded()
        return container
    }

    static func tgMagnify(_ root: NSView) -> MagnifyView? { root.subviews.first as? MagnifyView ?? root.subviews.first?.subviews.first as? MagnifyView }
    static func loomMagnify(_ root: NSView) -> LoomMagnifyView? {
        var v: NSView? = root
        while let x = v { if let m = x as? LoomMagnifyView { return m }; v = x.superview }
        return root.subviews.first as? LoomMagnifyView ?? root.subviews.first?.subviews.first as? LoomMagnifyView
    }

    static func zoom(_ delta: CGFloat, _ p: NSPoint, animated: Bool = false) -> LabInput {
        .act(legacy: { tgMagnify($0)?.add(magnify: delta, for: p, animated: animated) }, loom: { loomMagnify($0)?.add(magnify: delta, for: p, animated: animated) })
    }

    static func mouse(_ type: NSEvent.EventType, _ view: NSView, _ p: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    static func dragged(_ view: NSView, from a: NSPoint, to b: NSPoint) {
        guard let down = mouse(.leftMouseDown, view, a), let drag = mouse(.leftMouseDragged, view, b), let up = mouse(.leftMouseUp, view, b) else { return }
        view.mouseDown(with: down)
        view.mouseDragged(with: drag)
        view.mouseUp(with: up)
    }

    static func scrolled(_ view: NSView, dx: Int32, dy: Int32) {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0), let e = NSEvent(cgEvent: cg) else { return }
        view.scrollWheel(with: e)
    }

    static func variant(_ name: String, _ inputs: [LabInput], animate: LabInput? = nil) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: legacy, loom: page, inputs: inputs, animate: animate)
        v.loomWrap = wrap
        return v
    }

    static func variants() -> [LabVariant] {
        let center = NSPoint(x: 120, y: 80)
        return [
            variant("rest", []),
            variant("m15-center", [zoom(0.5, center)]),
            variant("m2-point", [zoom(1, NSPoint(x: 60, y: 50))]),
            variant("m3-corner", [zoom(2, NSPoint(x: 170, y: 120))]),
            variant("m8-clamp", [zoom(9, NSPoint(x: 100, y: 60))]),
            variant("m2-out", [zoom(1, center), zoom(-0.5, NSPoint(x: 150, y: 100))]),
            variant("drag", [zoom(2, center), .act(legacy: { if let m = tgMagnify($0) { dragged(m, from: NSPoint(x: 120, y: 80), to: NSPoint(x: 157, y: 51)) } }, loom: { if let m = loomMagnify($0) { dragged(m, from: NSPoint(x: 120, y: 80), to: NSPoint(x: 157, y: 51)) } })]),
            variant("drag-edge", [zoom(1, center), .act(legacy: { if let m = tgMagnify($0) { dragged(m, from: NSPoint(x: 120, y: 80), to: NSPoint(x: 400, y: -200)) } }, loom: { if let m = loomMagnify($0) { dragged(m, from: NSPoint(x: 120, y: 80), to: NSPoint(x: 400, y: -200)) } })]),
            variant("scroll", [zoom(2, center), .act(legacy: { if let m = tgMagnify($0) { scrolled(m, dx: -23, dy: 17) } }, loom: { if let m = loomMagnify($0) { scrolled(m, dx: -23, dy: 17) } })]),
            variant("zoomin", [], animate: .act(legacy: { tgMagnify($0)?.zoomIn() }, loom: { loomMagnify($0)?.zoomIn() })),
            variant("zoomout", [zoom(1.5, NSPoint(x: 90, y: 70))], animate: .act(legacy: { tgMagnify($0)?.zoomOut() }, loom: { loomMagnify($0)?.zoomOut() })),
            variant("reset", [zoom(2, NSPoint(x: 90, y: 70)), .act(legacy: { tgMagnify($0)?.resetMagnify() }, loom: { loomMagnify($0)?.resetMagnify() })]),
        ]
    }
}

extension MagnifyScene {
    static func perfSide(_ side: String, count: Int) {
        let env = Runner.env(dark: false)
        let columns = max(1, Int(960 / size.width))
        let rows = (count + columns - 1) / columns
        let canvas = NSSize(width: CGFloat(columns) * size.width, height: CGFloat(rows) * size.height)
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: NSSize(width: min(canvas.width, 1200), height: min(canvas.height, 900)), env: env)
        let contents = (0..<count).map { _ in makePage(env) }
        pump(0.3)
        let mem0 = PerfSide.footprintKB()
        let legacy = side == "legacy"
        var tg: [MagnifyView] = []
        var lm: [LoomMagnifyView] = []
        weak var weakFirst: LoomMagnifyView?
        let t0 = CACurrentMediaTime()
        autoreleasepool {
            let container = LabCanvas(frame: NSRect(origin: .zero, size: canvas))
            container.wantsLayer = true
            for i in 0..<count {
                let frame = NSRect(x: CGFloat(i % columns) * size.width, y: CGFloat(i / columns) * size.height, width: size.width, height: size.height)
                if legacy {
                    let m = MagnifyView(contents[i], contentSize: content)
                    m.frame = frame
                    container.addSubview(m)
                    tg.append(m)
                } else {
                    let m = LoomMagnifyView(contents[i], contentSize: content)
                    m.frame = frame
                    container.addSubview(m)
                    lm.append(m)
                }
            }
            host.install(container)
            host.window.displayIfNeeded()
            CATransaction.flush()
        }
        weakFirst = lm.first
        let create = (CACurrentMediaTime() - t0) * 1000
        pump(0.5)
        let memory = PerfSide.footprintKB() - mem0
        func step(_ delta: CGFloat) {
            let p = NSPoint(x: 150, y: 90)
            if legacy { tg.forEach { $0.add(magnify: delta, for: p) } } else { lm.forEach { $0.add(magnify: delta, for: p) } }
            host.window.displayIfNeeded()
            CATransaction.flush()
        }
        let c0 = PerfSide.counts(), u0 = CACurrentMediaTime()
        autoreleasepool { step(1) }
        let update = (CACurrentMediaTime() - u0) * 1000, c1 = PerfSide.counts()
        pump(0.3)
        var times: [Double] = []
        for i in 0..<200 {
            autoreleasepool {
                let t = CACurrentMediaTime()
                step(i % 2 == 0 ? 0.5 : -0.5)
                times.append((CACurrentMediaTime() - t) * 1000)
            }
        }
        times.sort()
        let s0 = CACurrentMediaTime(), sc0 = PerfSide.counts()
        autoreleasepool {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 9, wheel2: -7, wheel3: 0), let e = NSEvent(cgEvent: cg) else { return }
            if legacy { tg.forEach { $0.scrollWheel(with: e) } } else { lm.forEach { $0.scrollWheel(with: e) } }
            host.window.displayIfNeeded()
            CATransaction.flush()
        }
        let scroll = (CACurrentMediaTime() - s0) * 1000, sc1 = PerfSide.counts()
        let cpu0 = PerfSide.cpuMS()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let idle = PerfSide.cpuMS() - cpu0
        print("perf create=\(create)")
        print("perf update=\(update)")
        print("perf updateMInstr=\(c1.0 - c0.0)")
        print("perf loopMedian=\(times[times.count / 2])")
        print("perf scroll=\(scroll)")
        print("perf scrollMInstr=\(sc1.0 - sc0.0)")
        print("perf memory=\(memory)")
        print("perf idleCPU=\(idle)")
        print("perf layers=\(Double(host.canvas.layer.map(PerfSide.countLayers) ?? 0))")
        print("perf views=\(Double(PerfSide.countViews(host.canvas)))")
        if !legacy {
            lm.removeAll()
            autoreleasepool { host.close() }
            pump(0.3)
            print("perf released=\(weakFirst == nil ? 1 : 0)")
        }
    }

    static func perfReport(count: Int, runs: Int) {
        var results: [String: [String: [Double]]] = [:]
        for r in 0..<runs {
            for side in (r % 2 == 0 ? ["legacy", "loom"] : ["loom", "legacy"]) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                p.arguments = ["--magnify-perf-side", side, String(count)]
                let pipe = Pipe()
                p.standardOutput = pipe
                try? p.run()
                p.waitUntilExit()
                let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                for line in out.split(separator: "\n") where line.hasPrefix("perf ") {
                    let kv = line.dropFirst(5).split(separator: "=")
                    if kv.count == 2, let d = Double(kv[1]) { results[side, default: [:]][String(kv[0]), default: []].append(d) }
                }
            }
        }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? -1 : s[s.count / 2] }
        print("magnify perf x\(count), median of \(runs): legacy vs loom")
        for key in ["create", "update", "updateMInstr", "loopMedian", "scroll", "scrollMInstr", "memory", "idleCPU", "layers", "views"] {
            let a = median(results["legacy"]?[key] ?? []), b = median(results["loom"]?[key] ?? [])
            print(String(format: "  %@: %.2f vs %.2f%@", key, a, b, a > 0 ? String(format: " (%.2fx)", b / a) : ""))
        }
        if let r = results["loom"]?["released"] { print("  loom view released: \(r.allSatisfy { $0 == 1 } ? "yes" : "NO")") }
    }
}
