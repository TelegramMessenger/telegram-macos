import AppKit
import LoomCompiler
import LoomCore
import LoomTools
@_spi(LoomTools) import LoomUI
import Loom2D
import Loom3D
import LoomAudio
import LoomGalleryDemos

enum Shot {
    static func capture(demo: String, out: String, dark: Bool, actions: [String]) -> Bool {
        let url = demo.contains(".") ? URL(fileURLWithPath: demo) : demoDirectory().appendingPathComponent(demo + ".loom")
        let page = demo.hasPrefix("gallery:") ? LoomGallery.page(String(demo.dropFirst(8))) : nil
        let gallery = page.map { GalleryHost.configuration($0) }
        let doc: Document
        let compileStart = CACurrentMediaTime()
        do {
            if let gallery {
                doc = try LoomCompiler.compile(gallery.source, prelude: gallery.prelude, libraries: gallery.context.libraries)
            } else if let bytes = try? Data(contentsOf: url), url.pathExtension == "loomb" {
                doc = try Document(data: bytes)
            } else if let bytes = try? Data(contentsOf: url) {
                doc = try LoomCompiler.compile(String(decoding: bytes, as: UTF8.self), resources: LoomSVG.fileResolver(base: url.deletingLastPathComponent()), warnings: { print("warning \($0)") })
            } else {
                print("no demo \(url.path)")
                return false
            }
        } catch { print("load: \(error)"); return false }
        if LoomPhysicsPlugin.applies(to: doc) {
            Loom2D.install()
            LoomView.framesIgnoreOcclusion = !actions.contains { $0.hasPrefix("steps:") }
        }
        if LoomScenePlugin.applies(to: doc) { Loom3D.install(); DemoModels.register(); LoomView.framesIgnoreOcclusion = true }
        if LoomAudioPlugin.applies(to: doc) {
            LoomAudioEngine.shared = LoomAudioEngine(offline: true)
            LoomAudio.install()
        }
        print(String(format: "compile %.2f ms, binary %d bytes", (CACurrentMediaTime() - compileStart) * 1000, doc.encoded().count))
        func option(_ name: String) -> Double? {
            guard let i = CommandLine.arguments.firstIndex(of: name), i + 1 < CommandLine.arguments.count else { return nil }
            return Double(CommandLine.arguments[i + 1])
        }
        var size = NSSize(width: option("--width") ?? 440, height: option("--height") ?? 760)
        let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let start = CACurrentMediaTime()
        let frame = NSRect(origin: .zero, size: size)
        let view: LoomView
        if let gallery {
            var context = gallery.context
            if dark, let theme = gallery.themes.dropFirst().first?.theme { context.theme = theme }
            view = LoomView(document: doc, context: context, initialState: gallery.initialState, frame: frame,
                            images: gallery.images, media: gallery.media, trust: gallery.trust)
        } else {
            view = LoomView(document: doc, theme: dark ? .dark : .light, frame: frame, trust: CommandLine.arguments.contains("--app") ? .app : .untrusted)
        }
        let firstFrame = (CACurrentMediaTime() - start) * 1000
        let first = view.metrics
        window.contentView = view
        window.orderFrontRegardless()
        view.updateNow()
        pump(0.1)
        if CommandLine.arguments.contains("--fit") {
            size.height = max(1, ceil(view.layoutEngine.size(view.runtime.root, CGSize(width: size.width, height: .infinity)).height))
            window.setContentSize(size)
            view.frame = NSRect(origin: .zero, size: size)
            view.updateNow()
            pump(0.1)
        }
        let quick = CommandLine.arguments.contains("--quick")
        for a in actions {
            let parts = a.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "wait":
                pump(Double(parts[1]) ?? 0)
                continue
            case "steps":
                guard let count = Int(parts[1]), (0...3600).contains(count) else { return false }
                if let physics = view.plugin(LoomPhysicsPlugin.self) {
                    for _ in 0..<count { physics.tick(1.0 / 120) }
                } else if let scene = view.plugin(LoomScenePlugin.self) {
                    for _ in 0..<count { scene.tick(1.0 / 120) }
                    scene.waitForGPU()
                } else {
                    return false
                }
            case "scroll":
                if let s = view.firstScroll() { view.scroll(s, by: CGFloat(Double(parts[1]) ?? 0)) }
            case "p2d":
                let call = parts[1].split(separator: ",").map(String.init)
                if let name = call.first, let p = view.plugin(LoomPhysicsPlugin.self) {
                    p.perform("p2d." + name, call.dropFirst().map { Double($0).map(Value.double) ?? .string($0) })
                }
            case "set":
                let kv = parts[1].split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 {
                    let v: Value = Int(kv[1]).map { .int($0) } ?? (kv[1] == "true" ? .bool(true) : (kv[1] == "false" ? .bool(false) : .string(kv[1])))
                    view.runtime.set(kv[0], v)
                }
            case "input":
                let kv = parts[1].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard kv.count == 2, let field = view.element(id: String(kv[0])) else {
                    print("cannot type into \(parts[1])")
                    return false
                }
                _ = view.focusField(id: String(kv[0]))
                guard view.automationType(String(kv[1]), into: field) else { return false }
            case "key", "keyup":
                let codes: [String: UInt16] = ["left": 123, "right": 124, "down": 125, "up": 126, "space": 49, "return": 36, "escape": 53]
                let name = parts[1]
                let chars = codes[name] == nil ? name : (name == "space" ? " " : "")
                if let e = NSEvent.keyEvent(with: parts[0] == "key" ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: codes[name] ?? 0) {
                    parts[0] == "key" ? view.keyDown(with: e) : view.keyUp(with: e)
                }
            case "drag":
                let xy = parts[1].split(separator: ",").compactMap { Double($0) }
                if xy.count == 4 {
                    func event(_ type: NSEvent.EventType, _ x: Double, _ y: Double) -> NSEvent? {
                        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                    }
                    if let e = event(.leftMouseDown, xy[0], xy[1]) { view.mouseDown(with: e) }
                    for i in 1...12 {
                        let t = Double(i) / 12
                        if let e = event(.leftMouseDragged, xy[0] + (xy[2] - xy[0]) * t, xy[1] + (xy[3] - xy[1]) * t) { view.mouseDragged(with: e) }
                        pump(0.016)
                    }
                    if let e = event(.leftMouseUp, xy[2], xy[3]) { view.mouseUp(with: e) }
                }
            case "click":
                let xy = parts[1].split(separator: ",").compactMap { Double($0) }
                if xy.count == 2 {
                    let p = NSPoint(x: xy[0], y: size.height - xy[1])
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                            type == .leftMouseDown ? view.mouseDown(with: e) : view.mouseUp(with: e)
                        }
                    }
                }
            default: break
            }
            let actionStart = CACurrentMediaTime()
            view.updateNow()
            let am = view.metrics
            print(String(format: "action %@: %.2f ms (flush %.2f layout %.2f render %.2f), elements %d, layers %d", a, (CACurrentMediaTime() - actionStart) * 1000, am.lastFlush, am.lastLayout, am.lastRender, am.elements, am.liveLayers))
            pump(quick ? 0 : 0.4)
        }
        pump(quick ? 0 : 0.5)
        if CommandLine.arguments.contains("--dump") {
            func dump(_ e: Element, _ d: Int) {
                guard d < 9 else { return }
                print(String(repeating: "  ", count: d) + "\(e.kind) \(e.frame.integral) \(e.style.text.prefix(24)) layer=\(e.renderObject != nil) contents=\((e.renderObject as? CALayer)?.contents != nil) super=\((e.renderObject as? CALayer)?.superlayer != nil) hidden=\((e.renderObject as? CALayer)?.isHidden ?? false) t=\(e.touched) d=\(e.dirty.rawValue)")
                e.children.forEach { dump($0, d + 1) }
            }
            dump(view.runtime.root, 0)
        }
        if let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]),
           let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            do { try png.write(to: URL(fileURLWithPath: out)) } catch { print(error); return false }
        } else if !EditorShot.captureWindow(window, out: out) {
            return false
        }
        if let seconds = option("--cpu") {
            var updates = 0
            view.onUpdate = { _ in updates += 1 }
            print("frame clock running: \(view.frameClockRunning), window visible: \(window.occlusionState.contains(.visible))")
            CpuProbe.report(seconds: seconds) { let u = updates; updates = 0; return u }
            view.onUpdate = nil
        }
        if let physics = view.plugin(LoomPhysicsPlugin.self) {
            let st = physics.stats
            print(String(format: "physics: bodies %d, awake %d, frames %d, steps %d, frame avg %.3f ms, max %.3f ms, running %@", st.bodies, st.awake, st.frames, st.steps, st.frames > 0 ? st.totalFrameMs / Double(st.frames) : 0, st.maxFrameMs, st.running ? "yes" : "no"))
        }
        let m = view.metrics
        print(String(format: "first frame (view init) %.2f ms (flush %.2f layout %.2f render %.2f), elements %d, layers %d", firstFrame, first.lastFlush, first.lastLayout, first.lastRender, first.elements, first.liveLayers))
        print(String(format: "flush %.2f layout %.2f render %.2f ms, elements %d, layers %d, size %.0fx%.0f", m.lastFlush, m.lastLayout, m.lastRender, m.elements, m.liveLayers, size.width, size.height))
        return true
    }
}

enum CpuProbe {
    static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    static func wakeups() -> UInt64 {
        var info = task_power_info()
        var count = mach_msg_type_number_t(MemoryLayout<task_power_info>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &count) } }
        return r == KERN_SUCCESS ? info.task_interrupt_wakeups + info.task_platform_idle_wakeups : 0
    }

    static func report(seconds: Double, updates: () -> Int) {
        var total = 0.0
        for i in 0..<Int(seconds.rounded(.up)) {
            let c0 = cpuSeconds(), w0 = wakeups()
            let end = Date().addingTimeInterval(1)
            while Date() < end { _ = RunLoop.current.run(mode: .default, before: end) }
            let ms = (cpuSeconds() - c0) * 1000
            total += ms
            print(String(format: "cpu second %d: %.1f ms (%.2f%%), wakeups %llu, view updates %d", i + 1, ms, ms / 10, wakeups() - w0, updates()))
        }
        print(String(format: "cpu total %.1f ms over %.0f s", total, seconds.rounded(.up)))
    }
}
