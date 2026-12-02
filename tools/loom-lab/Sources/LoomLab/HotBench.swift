import AppKit
import Darwin
import LoomCompiler
import LoomCore
import LoomUI

enum HotBench {
    struct Scenario {
        let name: String
        let source: String
        let frames: Int
        let scroll: Bool
        let size: NSSize
    }

    static func processInstructions() -> Double {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return r == 0 ? Double(info.ri_instructions) : 0
    }

    static func grid(_ n: Int, columns: Int, cell: String) -> String {
        """
        title "Hot"
        state t = 0
        ScrollView {
            Grid(columns: \(columns)) {
                for i in range(\(n)) {
                    \(cell)
                }
            }.padding(4)
        }.fillHeight()
        """
    }

    static let counterCell = #"Text("\(t * 7 + i)").font(size: 11)"#
    static let rollingCell = #"Text("\(t * 7 + i)").font(size: 11).counter()"#
    static let progressCell = #"Progress(((t + i) % 100) / 100).frame(width: 40, height: 4)"#
    static let dotsCell = #"HStack(spacing: 2) { Circle().frame(width: 5, height: 5).fill(.secondary).opacity((t + i) % 3 == 0 ? 1 : 0.4); Circle().frame(width: 5, height: 5).fill(.secondary).opacity((t + i) % 3 == 1 ? 1 : 0.4); Circle().frame(width: 5, height: 5).fill(.secondary).opacity((t + i) % 3 == 2 ? 1 : 0.4) }"#
    static let mixedCell = #"VStack(spacing: 2) { Text("\(t * 7 + i)").font(size: 11); Progress(((t + i) % 100) / 100).frame(width: 40, height: 4); HStack(spacing: 2) { Circle().frame(width: 5, height: 5).fill(.secondary).opacity((t + i) % 3 == 0 ? 1 : 0.4); Circle().frame(width: 5, height: 5).fill(.secondary).opacity((t + i) % 3 == 1 ? 1 : 0.4); Circle().frame(width: 5, height: 5).fill(.secondary).opacity((t + i) % 3 == 2 ? 1 : 0.4) } }"#

    static func scrollList(_ rows: Int) -> String {
        """
        title "Live list"
        state t = 0
        VStack(spacing: 0) {
            ScrollView {
                List {
                    for i in range(\(rows)) {
                        HStack(spacing: 10) {
                            Circle().frame(width: 36, height: 36).fill(i % 3 == 0 ? .accent : .orange)
                            VStack(spacing: 2, alignment: .leading) {
                                Text("Contact number \\(i)").font(.headline)
                                Text("seen \\((t + i) % 60) s ago").color(.secondary)
                            }
                            Spacer()
                            Progress(((t + i) % 100) / 100).frame(width: 40, height: 4)
                        }.padding(h: 14, v: 7)
                    }
                }
            }.fillHeight()
        }
        """
    }

    static func large(_ n: Int) -> String {
        """
        title "Large"
        state t = 0
        ScrollView {
            VStack(spacing: 0) {
                Text("\\(t)").font(size: 13)
                Grid(columns: 10) {
                    for i in range(\(n)) {
                        HStack(spacing: 4) {
                            Circle().frame(width: 8, height: 8).fill(i % 2 == 0 ? .accent : .green)
                            Text("Item \\(i)").font(size: 11)
                        }.padding(2).background(.surface).cornerRadius(4)
                    }
                }
            }.padding(4)
        }.fillHeight()
        """
    }

    static var scenarios: [Scenario] {
        let wide = NSSize(width: 1000, height: 800)
        return [
            Scenario(name: "counters-400", source: grid(400, columns: 20, cell: counterCell), frames: 120, scroll: false, size: wide),
            Scenario(name: "counters-2000", source: grid(2000, columns: 25, cell: counterCell), frames: 60, scroll: false, size: wide),
            Scenario(name: "rolling-400", source: grid(400, columns: 20, cell: rollingCell), frames: 120, scroll: false, size: wide),
            Scenario(name: "progress-400", source: grid(400, columns: 20, cell: progressCell), frames: 120, scroll: false, size: wide),
            Scenario(name: "dots-400", source: grid(400, columns: 20, cell: dotsCell), frames: 120, scroll: false, size: wide),
            Scenario(name: "mixed-400", source: grid(400, columns: 20, cell: mixedCell), frames: 120, scroll: false, size: wide),
            Scenario(name: "scroll-update-10k", source: scrollList(10000), frames: 400, scroll: true, size: Bench.size),
            Scenario(name: "large-2000", source: large(2000), frames: 120, scroll: false, size: wide),
            Scenario(name: "large-2000-scroll", source: large(2000), frames: 300, scroll: true, size: wide),
        ]
    }

    static func run(_ filter: [String]) {
        let names = filter.filter { !$0.hasPrefix("-") }
        let frames = Int(ProcessInfo.processInfo.environment["HOT_FRAMES"] ?? "")
        let list = scenarios.filter { names.isEmpty || names.contains($0.name) }.map { frames == nil ? $0 : Scenario(name: $0.name, source: $0.source, frames: frames!, scroll: $0.scroll, size: $0.size) }
        print("scenario            elements  first frame main/proc (M insns)  per frame main / proc (k insns)  footprint MB  layers")
        let repeats = Int(ProcessInfo.processInfo.environment["HOT_REPEAT"] ?? "") ?? 1
        for s in list { for _ in 0..<repeats { measure(s) } }
    }

    static func measure(_ s: Scenario) {
        guard let compiled = try? LoomCompiler.compile(s.source).encoded(), let doc = try? Document(data: compiled) else {
            print("\(s.name): compile failed")
            return
        }
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: s.size), styleMask: [.titled], backing: .buffered, defer: false)
        window.colorSpace = .sRGB
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        pump(0.1)
        let m0 = footprintMB()
        let f0 = (InsnBench.counts().0, processInstructions())
        let view = LoomView(document: doc, initialState: [:], frame: NSRect(origin: .zero, size: s.size))
        window.contentView = view
        view.updateNow()
        CATransaction.flush()
        let f1 = (InsnBench.counts().0, processInstructions())
        pump(0.3)
        let scroller = s.scroll ? view.firstScroll() : nil
        for k in 0..<10 { step(view, scroller, k) }
        pump(0.2)
        let p0 = (InsnBench.counts().0, processInstructions())
        for k in 10..<(10 + s.frames) { step(view, scroller, k) }
        let p1 = (InsnBench.counts().0, processInstructions())
        pump(0.2)
        let mem = footprintMB() - m0
        let elements = count(view.runtime.root)
        let layers = countLayers(view.layer!)
        print(String(format: "%@ %7d  %10.2f / %-10.2f  %14.1f / %-12.1f  %8.2f  %6d", s.name.padding(toLength: 20, withPad: " ", startingAt: 0) as NSString, elements, (f1.0 - f0.0) / 1e6, (f1.1 - f0.1) / 1e6, (p1.0 - p0.0) / Double(s.frames) / 1000, (p1.1 - p0.1) / Double(s.frames) / 1000, mem, layers))
        window.contentView = nil
        window.orderOut(nil)
        pump(0.1)
    }

    static func step(_ view: LoomView, _ scroller: Element?, _ k: Int) {
        autoreleasepool {
            view.runtime.set("t", .int(k))
            if let scroller {
                if k % 300 == 299 { view.scroll(scroller, by: -37 * 299) } else { view.scroll(scroller, by: 37) }
            }
            view.updateNow()
            CATransaction.flush()
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001))
        }
    }

    static func count(_ e: Element) -> Int { 1 + e.children.reduce(0) { $0 + count($1) } }
}
