import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import TGUIKit

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

func pump(_ seconds: Double = 0.02) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
}

func countLayers(_ l: CALayer) -> Int { 1 + (l.sublayers ?? []).reduce(0) { $0 + countLayers($1) } }

struct BenchResult {
    var name: String
    var build: Double = 0
    var firstFrame: Double = 0
    var update: Double = 0
    var scroll: Double = 0
    var scrollMax: Double = 0
    var idle: Double = 0
    var memory: Double = 0
    var layers = 0
    var views = 0
}

enum Bench {
    static let size = NSSize(width: 420, height: 720)

    static func instructions() -> Double {
        guard let read = selfCounts else { return 0 }
        var counts: (UInt64, UInt64) = (0, 0)
        let r = withUnsafeMutableBytes(of: &counts) { read(1, $0.baseAddress!, 16) }
        return r == 0 ? Double(counts.0) / 1000 : 0
    }

    private static let selfCounts: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32)? = dlsym(dlopen(nil, RTLD_NOW), "thread_selfcounts").map { unsafeBitCast($0, to: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32).self) }

    static func reportInstructions(_ name: String, step: [Double], total: Double, events: Int) {
        print(String(format: "%@ scroll main-thread instructions: step median %.0f K, step + idle %.0f K per event", name, median(step), total / Double(events)))
    }

    static func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: [.titled], backing: .buffered, defer: false)
        w.colorSpace = .sRGB
        w.isReleasedWhenClosed = false
        w.orderFrontRegardless()
        return w
    }

    static func loomSource(_ rows: Int) -> String {
        let records = CommandLine.arguments.contains("--records")
        let url = demoDirectory().appendingPathComponent(records ? "contacts-records.loom" : "contacts.loom")
        var s = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        s = s.replacingOccurrences(of: "state count = 10000", with: "state count = \(rows)")
        s = s.replacingOccurrences(of: "range(10000)", with: "range(\(rows))")
        return s
    }

    static func hostRecords(_ rows: Int) -> [Value] {
        if CommandLine.arguments.contains("--builder") {
            let contact = LoomShape.builder(["id", "name", "online", "letter", "tint", "status"])
            return (0..<rows).map { i in
                contact.make(.int(i), .string("Contact number \(i)"), .bool(i % 2 == 0), .string(i % 26 == 0 ? "A" : "U"), .int(i % 3), .string(i % 2 == 0 ? "online" : "last seen recently"))
            }
        }
        return (0..<rows).map { i in
            .record(["id": .int(i), "name": .string("Contact number \(i)"), "online": .bool(i % 2 == 0), "letter": .string(i % 26 == 0 ? "A" : "U"), "tint": .int(i % 3), "status": .string(i % 2 == 0 ? "online" : "last seen recently")])
        }
    }

    static func measureLoom(_ rows: Int) -> BenchResult {
        var r = BenchResult(name: "Loom")
        let window = makeWindow()
        pump(0.1)
        let m0 = footprintMB()
        let compiled = try! LoomCompiler.compile(loomSource(rows)).encoded()
        let d0 = CACurrentMediaTime()
        let doc = try! Document(data: compiled)
        print(String(format: "binary %d bytes, decode %.2f ms", compiled.count, (CACurrentMediaTime() - d0) * 1000))
        var initial: [String: Value] = [:]
        if CommandLine.arguments.contains("--records") {
            let h0 = CACurrentMediaTime()
            initial["items"] = .list(hostRecords(rows))
            print(String(format: "host records %.2f ms", (CACurrentMediaTime() - h0) * 1000))
        }
        let t0 = CACurrentMediaTime()
        let view = LoomView(document: doc, initialState: initial, frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        view.updateNow()
        let t1 = CACurrentMediaTime()
        CATransaction.flush()
        let t2 = CACurrentMediaTime()
        r.build = (t1 - t0) * 1000
        r.firstFrame = (t2 - t0) * 1000
        pump(0.2)
        r.memory = footprintMB() - m0
        var updates: [Double] = []
        for k in 0..<20 {
            let u0 = CACurrentMediaTime()
            view.runtime.set("selected", .int(k * 3 + 1))
            view.updateNow()
            CATransaction.flush()
            updates.append((CACurrentMediaTime() - u0) * 1000)
        }
        r.update = median(updates)
        var scrolls: [Double] = []
        let scroller = view.firstScroll()!
        pump(0.3)
        let idle0 = view.metrics.idleWork
        var phases = [Double](repeating: 0, count: 3)
        let loops = Int(ProcessInfo.processInfo.environment["LOOM_SCROLL_LOOPS"] ?? "") ?? 300
        var stepInstr: [Double] = []
        let instr0 = instructions()
        for k in 0..<loops {
            if k % 400 == 399 { view.scroll(scroller, by: -37 * 399) }
            let i0 = instructions()
            let s0 = CACurrentMediaTime()
            view.scroll(scroller, by: 37)
            let s1 = CACurrentMediaTime()
            CATransaction.flush()
            let s2 = CACurrentMediaTime()
            stepInstr.append(instructions() - i0)
            scrolls.append((s2 - s0) * 1000)
            phases[0] += view.metrics.lastLayout
            phases[1] += view.metrics.lastRender
            phases[2] += (s2 - s1) * 1000
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.004))
        }
        reportInstructions("Loom", step: stepInstr, total: instructions() - instr0, events: loops)
        print(String(format: "loom scroll avg: settle %.3f render %.3f commit %.3f ms", phases[0] / Double(loops), phases[1] / Double(loops), phases[2] / Double(loops)))
        r.idle = (view.metrics.idleWork - idle0) / 300
        print(String(format: "idle totals: realize %.1f layout %.1f render %.1f ms, live rows %d, text layouts %d, layers created %d", view.metrics.idleRealize, view.metrics.idleLayout, view.metrics.idleRender, view.runtime.liveElements / 10, view.textSystem.layouts, view.metrics.createdLayers))
        r.scroll = median(scrolls)
        r.scrollMax = scrolls.max() ?? 0
        r.layers = countLayers(view.layer!)
        r.views = 1
        window.orderOut(nil)
        return r
    }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        return s.isEmpty ? 0 : s[s.count / 2]
    }

    static func run(rows: Int) {
        _ = NSApplication.shared
        pump(0.2)
        let results = [measureLoom(rows)]
        print("rows: \(rows)")
        print("engine              build ms  first frame ms  select ms  scroll median/max ms  idle/event ms  memory MB  layers  views")
        for r in results {
            print(String(format: "%-18@ %9.2f %15.2f %10.3f %13.3f/%-7.3f %13.3f %10.1f %7d %6d", r.name as NSString, r.build, r.firstFrame, r.update, r.scroll, r.scrollMax, r.idle, r.memory, r.layers, r.views))
        }
    }
}
