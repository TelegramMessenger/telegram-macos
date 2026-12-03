import AppKit
import LoomCompiler
import LoomCore
import LoomUI

enum HoverBench {
    static func run(_ paths: [String]) {
        let files = paths.isEmpty ? [demoDirectory().appendingPathComponent("contacts.loom")] : paths.map { URL(fileURLWithPath: $0) }
        print("document                       moves  mouseMoved µs/event (median of 5)  scroll-wheel µs/event")
        for url in files {
            guard let source = try? String(contentsOf: url, encoding: .utf8), let compiled = try? LoomCompiler.compile(source).encoded(), let doc = try? Document(data: compiled) else {
                print("\(url.lastPathComponent): compile failed")
                continue
            }
            let window = Bench.makeWindow()
            let view = LoomView(document: doc, initialState: [:], frame: NSRect(origin: .zero, size: Bench.size))
            window.contentView = view
            view.updateNow()
            CATransaction.flush()
            pump(0.2)
            if let s = view.firstScroll() {
                view.scroll(s, by: 2000)
                CATransaction.flush()
                pump(0.2)
            }
            let moves = 4000
            var events: [NSEvent] = []
            for k in 0..<moves {
                let p = NSPoint(x: 20 + CGFloat((k * 37) % 380), y: 20 + CGFloat((k * 53) % 680))
                if let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: k, clickCount: 0, pressure: 0) { events.append(e) }
            }
            var runs: [Double] = []
            for _ in 0..<5 {
                let t0 = CACurrentMediaTime()
                for e in events { view.mouseMoved(with: e) }
                runs.append((CACurrentMediaTime() - t0) * 1_000_000 / Double(events.count))
            }
            var wheels: [Double] = []
            if let s = view.firstScroll() {
                for _ in 0..<5 {
                    let t0 = CACurrentMediaTime()
                    for k in 0..<200 { view.scroll(s, by: k % 2 == 0 ? 1 : -1) }
                    wheels.append((CACurrentMediaTime() - t0) * 1_000_000 / 200)
                    CATransaction.flush()
                }
            }
            print(String(format: "%-30@ %6d %12.3f  [%@]  %10.3f", url.deletingPathExtension().lastPathComponent as NSString, events.count, Bench.median(runs), runs.map { String(format: "%.2f", $0) }.joined(separator: " ") as NSString, wheels.isEmpty ? 0 : Bench.median(wheels)))
            window.orderOut(nil)
        }
    }
}

enum InsnBench {
    static func counts() -> (Double, Double) {
        guard let read = selfCounts else { return (0, 0) }
        var counts: (UInt64, UInt64) = (0, 0)
        let r = withUnsafeMutableBytes(of: &counts) { read(1, $0.baseAddress!, 16) }
        return r == 0 ? (Double(counts.0), Double(counts.1)) : (0, 0)
    }

    private static let selfCounts: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32)? = dlsym(dlopen(nil, RTLD_NOW), "thread_selfcounts").map { unsafeBitCast($0, to: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32).self) }

    static func run(_ paths: [String]) {
        let rows = 10000
        let compiled = try! LoomCompiler.compile(Bench.loomSource(rows)).encoded()
        let doc = try! Document(data: compiled)
        let window = Bench.makeWindow()
        pump(0.1)
        let c0 = counts()
        let view = LoomView(document: doc, initialState: [:], frame: NSRect(origin: .zero, size: Bench.size))
        window.contentView = view
        view.updateNow()
        CATransaction.flush()
        let c1 = counts()
        pump(0.3)
        var upd = 0.0
        for k in 0..<40 {
            let u0 = counts().0
            view.runtime.set("selected", .int(k * 3 + 1))
            view.updateNow()
            CATransaction.flush()
            upd += counts().0 - u0
        }
        let scroller = view.firstScroll()!
        pump(0.3)
        var scrollInsns = 0.0, idleInsns = 0.0
        let loops = 1200
        for k in 0..<loops {
            if k % 400 == 399 { view.scroll(scroller, by: -37 * 399) }
            let s0 = counts().0
            view.scroll(scroller, by: 37)
            CATransaction.flush()
            let s1 = counts().0
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.004))
            let s2 = counts().0
            scrollInsns += s1 - s0
            idleInsns += s2 - s1
        }
        var moveInsns = 0.0
        for k in 0..<2000 {
            let p = NSPoint(x: 20 + CGFloat((k * 37) % 380), y: 20 + CGFloat((k * 53) % 680))
            guard let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: k, clickCount: 0, pressure: 0) else { continue }
            let m0 = counts().0
            view.mouseMoved(with: e)
            moveInsns += counts().0 - m0
        }
        print(String(format: "insns (k): first frame %.0f  update %.1f  scroll event %.1f  idle per event %.1f  mouseMoved %.2f", (c1.0 - c0.0) / 1000, upd / 40 / 1000, scrollInsns / Double(loops) / 1000, idleInsns / Double(loops) / 1000, moveInsns / 2000 / 1000))
        window.orderOut(nil)
    }
}
