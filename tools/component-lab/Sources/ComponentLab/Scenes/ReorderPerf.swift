import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum ReorderPerf {
    static let rowHeight: CGFloat = 41
    static let top: CGFloat = 20

    static var palette: ColorPalette = Runner.env(dark: false).palette

    static func loomSource(_ rows: Int) -> String {
        """
        state items = range(\(rows))
        Screen { SectionGap(); Card { for item, i in items key item { Row(id: "r\\(item)") { RowTitle(text: "Row \\(item)"); Spacer() }; if i < count(items) - 1 { RowSeparator() } }.onMove { emit("move", from, to) } } }
        """
    }

    static func run(side: String, rows: Int, cycles: Int) {
        let env = Runner.env(dark: false)
        palette = env.palette
        let size = NSSize(width: 420, height: min(720, top + CGFloat(rows) * rowHeight + 40))
        let host = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env, tgWindow: true)
        pump(0.3)
        weak var weakLoom: LoomView?
        var moves: [String] = []
        var root: NSView = host.canvas
        var rowCenter: (Int) -> CGFloat = { _ in 0 }
        guard side == "loom" else { print("reorder: the legacy side is retired"); return }
        guard let doc = try? Document(data: Data(LabLoom.compile(loomSource(rows)).encoded())) else { print("compile failed"); return }
        autoreleasepool {
            let view = LabLoom.make(doc, env: env, size: size, state: [:])
            view.onEmit = { _, args in moves.append("\(args.first?.text ?? "")>\(args.last?.text ?? "")") }
            host.loomView = view
            host.install(view)
            view.updateNow()
            weakLoom = view
            root = view
        }
        rowCenter = { i in top + CGFloat(i) * rowHeight + 20 }
        if let v = weakLoom, let e = v.element(id: "r1"), abs(v.rect(of: e).midY - rowCenter(1)) > 1 { print("info geometry differs: loom row 1 at \(v.rect(of: e).midY)") }
        CATransaction.flush()
        pump(0.5)
        let window = host.window as! LabTGWindow
        var lastCommit = 0.0
        func send(_ type: NSEvent.EventType, _ y: CGFloat) -> Double {
            let location = NSPoint(x: 200, y: size.height - y)
            window.pointer = location
            guard let e = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return 0 }
            NSApp.postEvent(e, atStart: true)
            let current = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], until: .distantPast, inMode: .default, dequeue: true) ?? e
            let t0 = CACurrentMediaTime()
            var mid = t0
            autoreleasepool {
                window.sendEvent(current)
                mid = CACurrentMediaTime()
                CATransaction.flush()
            }
            lastCommit = (CACurrentMediaTime() - mid) * 1000
            return (CACurrentMediaTime() - t0) * 1000
        }
        let mem0 = PerfSide.footprintKB()
        var follow: [Double] = [], hole: [Double] = [], down: [Double] = [], up: [Double] = []
        var landing: [Double] = []
        var memDrag = 0.0
        let cpu0 = PerfSide.mainCPUMS()
        let counts0 = PerfSide.counts()
        let span = min(rows - 2, 12)
        for _ in 0 ..< cycles {
            let start = rowCenter(1)
            down.append(send(.leftMouseDown, start))
            pump(0.02)
            _ = send(.leftMouseDragged, start + 25)
            pump(0.05)
            var y = start + 25
            var slot = 1
            while y < start + CGFloat(span) * rowHeight {
                y += 3
                let next = max(0, min(rows - 1, Int((y - top) / rowHeight)))
                let ms = send(.leftMouseDragged, y)
                if next != slot {
                    hole.append(ms); slot = next
                    if ProcessInfo.processInfo.environment["LAB_REORDER_DUMP"] != nil, hole.count <= 18 || hole.count > 110 {
                        let lay = weakLoom?.metrics.lastLayout ?? 0, ren = weakLoom?.metrics.lastRender ?? 0
 print(String(format: "dump event %.3f commit %.3f layout %.3f render %.3f", ms, lastCommit, lay, ren))
                    }
                } else { follow.append(ms) }
                let tick = CACurrentMediaTime() + 1.0 / 120
                while CACurrentMediaTime() < tick { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: max(0, tick - CACurrentMediaTime()))) }
            }
            memDrag = max(memDrag, PerfSide.footprintKB() - mem0)
            up.append(send(.leftMouseUp, y))
            let l0 = PerfSide.mainCPUMS()
            pump(0.5)
            landing.append(PerfSide.mainCPUMS() - l0)
        }
        let cpu = PerfSide.mainCPUMS() - cpu0
        let counts1 = PerfSide.counts()
        pump(0.5)
        let memAfter = PerfSide.footprintKB() - mem0
        func median(_ a: [Double]) -> Double { let s = a.sorted(); return s.isEmpty ? -1 : s[s.count / 2] }
        func p95(_ a: [Double]) -> Double { let s = a.sorted(); return s.isEmpty ? -1 : s[min(s.count - 1, Int(Double(s.count) * 0.95))] }
        if ProcessInfo.processInfo.environment["LAB_REORDER_DUMP"] != nil { print("dump hole " + hole.map { String(format: "%.3f", $0) }.joined(separator: " ")); print("dump follow-top " + follow.sorted().suffix(12).map { String(format: "%.3f", $0) }.joined(separator: " ")) }
        print("info moves " + moves.joined(separator: " "))
        print("perf followMedian=\(median(follow))")
        print("perf followP95=\(p95(follow))")
        print("perf holeMedian=\(median(hole))")
        print("perf holeP95=\(p95(hole))")
        print("perf down=\(median(down))")
        print("perf up=\(median(up))")
        print("perf landingCPU=\(median(landing))")
        print("perf gestureMainCPU=\(cpu / Double(cycles))")
        print("perf gestureMInstr=\((counts1.0 - counts0.0) / Double(cycles))")
        print("perf gestureMCycles=\((counts1.1 - counts0.1) / Double(cycles))")
        print("perf memoryDuringDrag=\(memDrag)")
        print("perf memoryAfter=\(memAfter)")
        print("perf events=\(Double(follow.count + hole.count) / Double(cycles))")
        print("perf layers=\(Double(root.layer.map(PerfSide.countLayers) ?? 0))")
        print("perf views=\(Double(PerfSide.countViews(root)))")
        root = host.canvas
        if side == "loom" {
            autoreleasepool { host.close() }
            pump(0.3)
            print("perf released=\(weakLoom == nil ? 1 : 0)")
        }
    }

    static func compare(rows: Int, cycles: Int, runs: Int) -> [String] {
        var lines = ["reorder drag: \(rows) rows of 41 pt, press row 1, lift, \(min(rows - 2, 12)) slots down at 3 pt per event (120 Hz), drop, \(cycles) gestures; Loom Card { for … .onMove }"]
        let keys: [(String, String)] = [("followMedian", "ms"), ("followP95", "ms"), ("holeMedian", "ms"), ("holeP95", "ms"), ("down", "ms"), ("up", "ms"), ("landingCPU", "ms"), ("gestureMainCPU", "ms"), ("gestureMInstr", "M"), ("gestureMCycles", "M"), ("memoryDuringDrag", "KB"), ("memoryAfter", "KB"), ("events", ""), ("layers", ""), ("views", "")]
        for run in 0 ..< runs {
            var results: [String: [String: Double]] = [:]
            for side in ["loom"] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                p.arguments = ["--reorder-side", side, String(rows), String(cycles)]
                let pipe = Pipe()
                p.standardOutput = pipe
                try? p.run()
                p.waitUntilExit()
                let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                var r: [String: Double] = [:]
                for line in out.split(separator: "\n") where line.hasPrefix("perf ") {
                    let kv = line.dropFirst(5).split(separator: "=")
                    if kv.count == 2, let d = Double(kv[1]) { r[String(kv[0])] = d }
                }
                results[side] = r
            }
            let m = results["loom"] ?? [:]
            lines.append("run \(run + 1): loom")
            for (key, unit) in keys {
                lines.append(String(format: "  %@: %.3f %@", key, m[key] ?? -1, unit))
            }
            if let released = m["released"] { lines.append("  loom view released: \(released == 1 ? "yes" : "NO")") }
        }
        return lines
    }
}
