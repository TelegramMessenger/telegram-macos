import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
import Loom2D
import Loom3D
import LoomGalleryDemos

enum GalleryBench {
    static let keys: [String: (UInt16, String)] = ["left": (123, ""), "right": (124, ""), "down": (125, ""), "up": (126, ""), "space": (49, " "), "return": (36, "\r"), "escape": (53, "\u{1b}")]
    static let letters: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15]

    static func send(_ view: LoomView, _ name: String, down: Bool) {
        let code: UInt16
        let chars: String
        if let k = keys[name] { (code, chars) = k } else if name.count == 1, let ch = name.first, let c = letters[ch] { code = c; chars = name } else { return }
        guard let e = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        down ? view.keyDown(with: e) : view.keyUp(with: e)
    }

    static func key(_ v: LoomView, _ name: String, down: Bool) { send(v, name, down: down) }

    static func script(_ v: LoomView, _ f: Int) {
        let pattern = ["left", "right", "up", "left", "space", "right", "down", "space"]
        if f % 40 == 0 { key(v, pattern[(f / 40) % pattern.count], down: true) }
        if f % 40 == 24 { key(v, pattern[(f / 40) % pattern.count], down: false) }
        if f % 480 == 479 { key(v, "r", down: true); key(v, "r", down: false) }
    }

    static func run(ids: [String], frames: Int) {
        LoomView.framesIgnoreOcclusion = true
        Loom2D.forceLayerParticles = CommandLine.arguments.contains("--layer-particles")
        let pages = ids.isEmpty ? LoomGallery.pages.filter { $0.id.hasPrefix("game-") || $0.id.hasSuffix("-stress") } : ids.compactMap { LoomGallery.page($0) }
        let size = NSSize(width: 640, height: 720)
        print("gallery bench: \(frames) frames paced at 120 Hz per page, app trust, \(Int(size.width))x\(Int(size.height)), scripted keys; ms are the plugin frame (physics, on tick and its re-render, transforms, 3D encode; excluding the wait for a drawable, which is vsync)")
        for page in pages {
            guard let doc = try? LoomCompiler.compile(page.source, prelude: LoomPrelude.telegram, libraries: GalleryHost.libraries) else { print("gallery \(page.id) failed to compile"); continue }
            autoreleasepool {
                let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let view = LoomView(document: doc, context: GalleryHost.context(), frame: NSRect(origin: .zero, size: size), trust: .app)
                window.contentView = view
                window.orderFrontRegardless()
                view.startSources()
                view.updateNow()
                let p2 = view.plugin(LoomPhysicsPlugin.self)
                let p3 = view.plugin(LoomScenePlugin.self)
                var samples: [Double] = []
                var waits = 0.0
                samples.reserveCapacity(frames)
                for f in 0..<(frames + 60) {
                    autoreleasepool {
                        let t0 = CACurrentMediaTime()
                        script(view, f)
                        p2?.tick(1 / 120)
                        p3?.tick(1 / 120)
                        let wait = (p3?.stats.drawableWaitMs ?? 0) + (p2?.stats.drawableWaitMs ?? 0)
                        let dt = (CACurrentMediaTime() - t0) * 1000 - wait
                        if f >= 60 { waits += wait }
                        if f >= 60 { samples.append(dt) }
                        CATransaction.flush()
                        p3?.waitForGPU()
                        let next = t0 + 1.0 / 120
                        while CACurrentMediaTime() < next { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: max(0, next - CACurrentMediaTime()))) }
                    }
                }
                samples.sort()
                let avg = samples.reduce(0, +) / Double(samples.count)
                let gpu = p3.map { String(format: " gpu %.3f ms (last frame), nodes %d, draws %d", $0.stats.gpuMs, $0.stats.nodes, $0.stats.drawCalls) } ?? ""
                let bodies = p2.map { " bodies \($0.stats.bodies)" } ?? ""
                print(String(format: "gallery %@ avg %.3f ms p95 %.3f max %.3f, drawable wait avg %.3f ms%@%@", page.id, avg, samples[samples.count * 95 / 100], samples.last ?? 0, waits / Double(samples.count), bodies, gpu))
                window.close()
            }
        }
    }
}
