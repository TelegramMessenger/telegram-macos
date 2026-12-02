import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import Loom2D

enum GameBench {
    static func instructions() -> UInt64 {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return r == 0 ? info.ri_instructions : 0
    }

    static func pile(_ n: Int) -> String {
        "Physics(gravity: [0, 1500]) { for i in range(\(n)) key i { Rect().frame(width: 12, height: 12).cornerRadius(3).fill(hsl(i * 7 % 360, 70, 55)).offset(x: 8 + (i % 28) * 13, y: 8 + (i / 28) * 13).body(.dynamic, shape: .rounded) } }.frame(width: 392, height: 740)"
    }

    static func letters(_ n: Int) -> String {
        let words = ["Loom", "letters", "jump", "spin", "and", "settle", "back", "into", "the", "static", "text", "kerning", "stays", "exact"]
        var text = ""
        var count = 0
        var i = 0
        while count < n {
            let w = words[i % words.count]
            let take = String(w.prefix(n - count))
            text += (text.isEmpty ? "" : " ") + take
            count += take.count
            i += 1
        }
        return "import p2d\nPhysics(gravity: [0, 1500], bounds: false) { Text(\"\(text)\").font(size: 14).padding(16).letters().id(\"msg\") }.frame(width: 392, height: 740)"
    }

    static func run() {
        Loom2D.install()
        LoomView.framesIgnoreOcclusion = true
        let size = NSSize(width: 392, height: 740)
        let scenes: [(String, () -> String?, (LoomView, LoomPhysicsPlugin, Int) -> Void)] = [
            ("crane", { file("crane") }, { v, p, f in
                if f == 0 { key(v, 124, "", down: true) }
                if f == 150 { key(v, 124, "", down: false); key(v, 123, "", down: true) }
                if f == 330 { key(v, 123, "", down: false); key(v, 49, " ", down: true) }
            }),
            ("dandelion", { file("dandelion") }, { v, p, f in
                let k = f % 150
                guard let c = p.container?.frame else { return }
                if k == 0 { _ = p.mouseDown(v, at: CGPoint(x: 70, y: c.minY + 420), event: mouse()) }
                if k > 0 && k <= 20 { _ = p.mouseDragged(v, at: CGPoint(x: 70 - CGFloat(k) * 3, y: c.minY + 420 + CGFloat(k) * (1.5 + CGFloat(f / 150) * 0.4))) }
                if k == 21 { _ = p.mouseUp(v, at: CGPoint(x: 10, y: c.minY + 420 + 21 * (1.5 + CGFloat(f / 150) * 0.4))) }
            }),
            ("wobble", { file("wobble") }, { v, p, f in
                guard let s = v.firstScroll() else { return }
                if f < 30 { v.scroll(s, by: 40) } else if f >= 200 && f < 230 { v.scroll(s, by: -40) }
            }),
            ("bumpers", { file("bumpers") }, { v, p, f in
                guard f % 60 == 0, let c = p.container?.frame else { return }
                _ = p.mouseDown(v, at: CGPoint(x: 40 + CGFloat(f / 60 * 47 % 300), y: c.minY + 40), event: mouse())
                _ = p.mouseUp(v, at: CGPoint(x: 40, y: c.minY + 40))
            }),
            ("cards", { file("cards") }, { v, p, f in
                guard let c = p.container?.frame else { return }
                if f == 300 { _ = p.mouseDown(v, at: CGPoint(x: 260, y: c.minY + 520), event: mouse()) }
                if f > 300 && f < 320 { _ = p.mouseDragged(v, at: CGPoint(x: 260 - CGFloat(f - 300) * 8, y: c.minY + 520 - CGFloat(f - 300) * 14)) }
                if f == 320 { _ = p.mouseUp(v, at: CGPoint(x: 100, y: c.minY + 240)) }
            }),
            ("bench50", { file("bench50") }, { _, _, _ in }),
            ("pile600", { pile(600) }, { _, _, _ in }),
            ("letters300", { letters(300) }, { _, p, f in
                if f % 150 == 0 && f <= 450 { p.perform("p2d.jump", [.string("msg")]) }
            }),
        ]
        let frames = 720
        print("game bench: \(frames) frames at 120 Hz per scene, app trust, \(Int(size.width))x\(Int(size.height))")
        for (name, source, script) in scenes {
            guard let text = source(), let doc = try? LoomCompiler.compile(text) else { print("game \(name) failed to compile"); continue }
            autoreleasepool {
                let view = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: .app)
                view.startSources()
                view.updateNow()
                guard let p = view.plugin(LoomPhysicsPlugin.self) else { return }
                var peakLetters = 0, letterFrames = 0, maxCpu = 0.0, maxScript = 0.0
                let i0 = instructions(), t0 = CACurrentMediaTime()
                for f in 0..<frames {
                    let s0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                    script(view, p, f)
                    let c0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                    maxScript = max(maxScript, Double(c0 - s0) / 1e6)
                    p.tick(1 / 120)
                    maxCpu = max(maxCpu, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - c0) / 1e6)
                    peakLetters = max(peakLetters, p.letterBodies)
                    if p.activeLetterSets > 0 { letterFrames += 1 }
                }
                let ms = (CACurrentMediaTime() - t0) * 1000 / Double(frames)
                let mi = Double(instructions() - i0) / 1e6 / Double(frames)
                let s = p.stats
                print(String(format: "game %@ frames %d bodies %d joints %d steps %d %.3f ms/frame %.3f M instr/frame", name, frames, s.bodies, s.joints, s.steps, ms, mi))
                if name.hasPrefix("letters") { print(String(format: "game %@ letters %d, %d of %d frames with letters out, max %.3f ms/frame wall, %.3f ms thread CPU, start %.3f ms thread CPU, idle after: %@", name, peakLetters, letterFrames, frames, s.maxFrameMs, maxCpu, maxScript, s.running ? "no" : "yes")) }
            }
        }
    }

    static func file(_ name: String) -> String? {
        try? String(contentsOf: demoDirectory().appendingPathComponent("games/\(name).loom"), encoding: .utf8)
    }

    static func mouse() -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    static func key(_ v: LoomView, _ code: UInt16, _ chars: String, down: Bool) {
        guard let e = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        down ? v.keyDown(with: e) : v.keyUp(with: e)
    }
}
