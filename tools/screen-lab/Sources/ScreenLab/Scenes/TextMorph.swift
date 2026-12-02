import AppKit
import LoomCore
import LoomCompiler
import LoomUI

enum TextMorphScene {
    struct Case {
        let name: String
        let from: String
        let to: String
        let width: Int
    }

    static let cases = [
        Case(name: "edit", from: "Hello wrold, see you at the cafe at five", to: "Hello world, see you at the corner cafe at six", width: 260),
        Case(name: "reflow", from: "Telegram is a cloud-based mobile and desktop messaging app with a focus on security and speed.", to: "Telegram is a fast, cloud-based mobile and desktop messaging app with a strong focus on security and speed.", width: 230),
        Case(name: "translate", from: "Привет! Как дела? Увидимся завтра в кафе на углу, в шесть.", to: "Hi! How are you? See you tomorrow at the cafe on the corner, at six.", width: 240),
        Case(name: "status", from: "last seen 5 minutes ago", to: "online", width: 200),
        Case(name: "long", from: String(repeating: "Длинное сообщение на русском языке, которое переводится целиком и занимает много строк. ", count: 9),
             to: String(repeating: "A long message in Russian that is translated as a whole and takes many lines. ", count: 9), width: 280),
    ]

    static let fractions: [Double] = [0, 0.25, 0.5, 0.75, 1]
    static let size = NSSize(width: 300, height: 420)

    static func source(_ width: Int, transition: String) -> String {
        """
        state t = ""
        ZStack(alignment: .topLeading) {
            Text(t).font(size: 14).frame(width: \(width)).offset(x: 16, y: 16).contentTransition("\(transition)").id("t")
        }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background("#ffffff")
        """
    }

    static func make(_ c: Case, text: String, transition: String = "textMorph") -> (NSWindow, LoomView)? {
        guard let doc = try? LoomCompiler.compile(source(c.width, transition: transition)) else { return nil }
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, initialState: ["t": .string(text)], frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        window.orderFrontRegardless()
        view.updateNow()
        CATransaction.flush()
        Measure.pump(0.05)
        return (window, view)
    }

    static func render(_ layer: CALayer, scale: CGFloat) -> CGImage? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    static func diff(_ a: CGImage?, _ b: CGImage?) -> (pixels: Int, max: Int) {
        guard let a, let b, a.width == b.width, a.height == b.height,
              let da = a.dataProvider?.data as Data?, let db = b.dataProvider?.data as Data? else { return (-1, -1) }
        var count = 0, top = 0
        var i = 0
        while i + 3 < da.count, i + 3 < db.count {
            var worst = 0
            for k in 0..<3 { worst = max(worst, abs(Int(da[i + k]) - Int(db[i + k]))) }
            if worst > 2 { count += 1 }
            top = max(top, worst)
            i += 4
        }
        return (count, top)
    }

    static func ink(_ image: CGImage?) -> (minX: Int, maxX: Int, minY: Int, maxY: Int, dark: Int) {
        guard let image, let d = image.dataProvider?.data as Data? else { return (0, 0, 0, 0, 0) }
        var r = (minX: Int.max, maxX: 0, minY: Int.max, maxY: 0, dark: 0)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = y * image.bytesPerRow + x * 4
                guard i + 2 < d.count, Int(d[i]) + Int(d[i + 1]) + Int(d[i + 2]) < 600 else { continue }
                r.dark += 1
                r.minX = min(r.minX, x)
                r.maxX = max(r.maxX, x)
                r.minY = min(r.minY, y)
                r.maxY = max(r.maxY, y)
            }
        }
        return r
    }

    static func write(_ image: CGImage?, _ path: String) {
        guard let image else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func run(out: String?) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        if let out { try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true) }
        var ok = true
        for c in cases {
            guard let (window, view) = make(c, text: c.from), let root = view.layer, let element = view.element(id: "t") else { return false }
            let scale = window.backingScaleFactor
            let before = render(root, scale: scale)
            let m0 = Measure.mainCPU(), i0 = Measure.counters().instructions
            view.runtime.set("t", .string(c.to))
            view.updateNow()
            let m1 = Measure.mainCPU(), i1 = Measure.counters().instructions
            CATransaction.flush()
            let begin = clock(root) ?? root.convertTime(CACurrentMediaTime(), from: nil)
            guard let morph = view.textMorph(element) else {
                print("textmorph \(c.name): no morph started")
                window.close()
                ok = false
                continue
            }
            root.speed = 0
            var frames: [CGImage?] = []
            for f in fractions {
                root.timeOffset = begin + morph.duration * f
                CATransaction.flush()
                let image = root.presentation().flatMap { render($0, scale: scale) }
                frames.append(image)
                if let out { write(image, "\(out)/\(c.name)-\(Int(f * 100)).png") }
            }
            root.speed = 1
            root.timeOffset = 0
            root.beginTime = 0
            let ended = Measure.spin(until: { view.textMorph(element) == nil }, timeout: morph.duration + 2)
            CATransaction.flush()
            let after = render(root, scale: scale)
            window.close()
            guard let (staticWindow, staticView) = make(c, text: c.to), let staticRoot = staticView.layer else { return false }
            let target = render(staticRoot, scale: scale)
            staticWindow.close()
            if let out {
                write(before, "\(out)/\(c.name)-before.png")
                write(after, "\(out)/\(c.name)-after.png")
                write(target, "\(out)/\(c.name)-static.png")
            }
            let start = diff(frames.first ?? nil, before), finish = diff(frames.last ?? nil, target), collapsed = diff(after, target)
            let inks = frames.map(ink)
            let travel = zip(inks, inks.dropFirst()).map { a, b in a.dark == 0 || b.dark == 0 ? 0 : abs((b.minX + b.maxX) - (a.minX + a.maxX)) / 2 + abs((b.minY + b.maxY) - (a.minY + a.maxY)) / 2 }
            let mid = diff(frames[2], before).pixels > 0 && diff(frames[2], target).pixels > 0
            let pass = ended && collapsed.pixels == 0 && finish.pixels == 0 && mid && start.max <= 140
            if !pass { ok = false }
            print(String(format: "textmorph %@: lines %d moved %d removed %d inserted %d, %.2f s; start main %.3f ms, %.3f M instr; frame0 vs old %d px (max %d), frame100 vs new %d px (max %d), mid differs from both %@, after collapse vs static %d px (max %d), ink travel per step %@, ended %@ -> %@",
                         c.name, morph.lines, morph.moved, morph.removed, morph.inserted, morph.duration, m1 - m0, i1 - i0, start.pixels, start.max, finish.pixels, finish.max,
                         mid ? "yes" : "no", collapsed.pixels, collapsed.max, travel.map(String.init).joined(separator: "/"), ended ? "yes" : "no", pass ? "pass" : "FAIL"))
        }
        for _ in 0..<3 { autoreleasepool { Measure.pump(0.2) } }
        if let (window, view) = make(cases[4], text: cases[4].from), let element = view.element(id: "t") {
            func cycle(_ n: Int) {
                for k in 0..<n {
                    autoreleasepool {
                        view.runtime.set("t", .string(k % 2 == 0 ? cases[4].to : cases[4].from))
                        view.updateNow()
                        CATransaction.flush()
                        _ = Measure.spin(until: { view.textMorph(element) == nil }, timeout: 2)
                    }
                }
                Measure.pump(0.2)
            }
            cycle(4)
            Measure.pump(1)
            var rounds: [Double] = [Measure.footprintKB()]
            for _ in 0..<3 {
                cycle(20)
                Measure.pump(1)
                rounds.append(Measure.footprintKB())
            }
            let grows = rounds[3] - rounds[1] > 1024
            if grows { ok = false }
            print(String(format: "textmorph memory loop (long text, 4 warm-up morphs then 3 x 20): %@ KB (%+.0f KB over the last 40 morphs) -> %@",
                         rounds.map { String(format: "%.0f", $0) }.joined(separator: " / "), rounds[3] - rounds[1], grows ? "FAIL" : "pass"))
            window.close()
        }
        if !bubbles() { ok = false }
        print(ok ? "textmorph: pass" : "textmorph: FAIL")
        return ok
    }

    static func clock(_ layer: CALayer) -> Double? {
        if let a = layer.animation(forKey: "morph.clock") { return a.beginTime }
        for l in layer.sublayers ?? [] {
            if let t = clock(l) { return t }
        }
        return nil
    }

    static func morphs(_ layer: CALayer?) -> Int {
        guard let layer else { return 0 }
        return (layer.animation(forKey: "morph.clock") != nil ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + morphs($1) }
    }

    static func bubbles() -> Bool {
        guard let scene = Scenes.named("chatbubbles") else { return false }
        scene.prepare()
        let window = PerfSide.window(scene.windowSize, index: 0)
        let side = scene.loom("edit-80-drawn")
        guard PerfSide.show(side, in: window), Measure.spin(until: side.ready) else { return false }
        Measure.pump(0.4)
        let m0 = Measure.mainCPU(), i0 = Measure.counters().instructions
        side.update()
        let m1 = Measure.mainCPU(), i1 = Measure.counters().instructions
        CATransaction.flush()
        let running = morphs(window.contentView?.layer)
        Measure.pump(1.0)
        let left = morphs(window.contentView?.layer)
        PerfSide.close(side)
        window.close()
        let pass = running > 0 && left == 0
        print(String(format: "textmorph drawn bubble edit: %d morph running after 5 edits, %d after 1 s, 5 edits %.3f ms main, %.3f M instr -> %@", running, left, m1 - m0, i1 - i0, pass ? "pass" : "FAIL"))
        return pass
    }

    static func bench(count: Int) {
        Bootstrap.install()
        _ = LabLoom.environment
        let c = cases[0]
        for transition in ["fade", "textMorph"] {
            guard let (window, view) = make(c, text: c.from, transition: transition) else { return }
            var main = 0.0, instructions = 0.0
            for k in 0..<count {
                let text = k % 2 == 0 ? c.to : c.from
                let m0 = Measure.mainCPU(), i0 = Measure.counters().instructions
                view.runtime.set("t", .string(text))
                view.updateNow()
                CATransaction.flush()
                main += Measure.mainCPU() - m0
                instructions += Measure.counters().instructions - i0
                Measure.pump(0.45)
            }
            window.close()
            print(String(format: "textmorph bench %@: %.3f ms main, %.3f M instr per change (%d changes)", transition, main / Double(count), instructions / Double(count), count))
        }
    }
}
