import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import Loom3D

enum Physics3DBench {
    static func pile(_ n: Int) -> String {
        """
        Scene3D(camera: .perspective(fov: 45, position: [0, 14, 18], target: [0, 2, 0]), background: "#e9e4da") {
            Light(.ambient, intensity: 0.5)
            Light(.directional, intensity: 0.8, direction: [-0.5, -1, -0.4])
            Mesh(.plane).size([16, 1, 16]).color("#b9ad94").body3d(.static)
            Mesh(.box).size([16, 3, 0.4]).position([0, 1.5, -8]).color("#a39678").body3d(.static)
            Mesh(.box).size([16, 3, 0.4]).position([0, 1.5, 8]).color("#a39678").body3d(.static)
            Mesh(.box).size([0.4, 3, 16]).position([-8, 1.5, 0]).color("#a39678").body3d(.static)
            Mesh(.box).size([0.4, 3, 16]).position([8, 1.5, 0]).color("#a39678").body3d(.static)
            for i in range(\(n / 2)) key i {
                Mesh(.box).size(0.7).position([(i % 10) * 1.3 - 6, 2 + floor(i / 100) * 1.1, (floor(i / 10) % 10) * 1.3 - 6]).rotation([i * 7, i * 13, 0]).color("#d9824b").body3d(.dynamic)
            }
            for i in range(\(n / 2)) key i {
                Mesh(.sphere).size(0.7).position([(i % 10) * 1.3 - 5.5, 6 + floor(i / 100) * 1.1, (floor(i / 10) % 10) * 1.3 - 5.5]).color("#4f7cff").body3d(.dynamic, restitution: 0.2)
            }
        }.frame(width: 392, height: 640)
        """
    }

    static func key(_ v: LoomView, _ code: UInt16, _ chars: String) {
        for down in [true, false] {
            guard let e = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
            down ? v.keyDown(with: e) : v.keyUp(with: e)
        }
    }

    static func run() {
        Loom3D.install()
        LoomView.framesIgnoreOcclusion = true
        let size = NSSize(width: 392, height: 640)
        let aims: [(UInt16, String)] = [(123, ""), (124, ""), (124, ""), (123, ""), (126, ""), (125, "")]
        let scenes: [(String, () -> String?, (LoomView, Int) -> Void)] = [
            ("pebblemill", { try? String(contentsOf: demoDirectory().appendingPathComponent("games/pebblemill.loom"), encoding: .utf8) }, { v, f in
                if f % 600 == 599 { key(v, 15, "r"); return }
                guard f % 45 == 0 else { return }
                let (code, chars) = aims[(f / 45) % aims.count]
                key(v, code, chars)
                key(v, 49, " ")
            }),
            ("pile400", { pile(400) }, { _, _ in }),
        ]
        let frames = CommandLine.arguments.firstIndex(of: "--frames").flatMap { i in i + 1 < CommandLine.arguments.count ? Int(CommandLine.arguments[i + 1]) : nil } ?? 1200
        print("physics3d bench: \(frames) frames at 120 Hz per scene (60 Hz physics, 4 substeps), app trust, \(Int(size.width))x\(Int(size.height)) at 2x, GPU waited for after every frame, cpu excludes the wait for a drawable")
        for (name, source, script) in scenes {
            guard let text = source(), let doc = try? LoomCompiler.compile(text) else { print("physics3d \(name) failed to compile"); continue }
            autoreleasepool {
                let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let view = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: .app)
                window.contentView = view
                view.startSources()
                view.updateNow()
                guard let p = view.plugin(LoomScenePlugin.self) else { print("physics3d \(name) has no scene"); return }
                for f in 0..<60 { script(view, f); p.tick(1 / 120); CATransaction.flush(); p.waitForGPU() }
                let mem0 = Game3DBench.footprintMB()
                let blocks0 = Game3DBench.blocks()
                let eval0 = view.runtime.stats.evaluations
                let steps0 = p.physicsStats?.steps ?? 0
                var cpu: Double = 0, gpu: Double = 0, instr: UInt64 = 0, maxCPU: Double = 0, awakeFrames = 0
                var settledAt = -1
                var samples: [Double] = []
                samples.reserveCapacity(frames)
                for f in 0..<frames {
                    autoreleasepool {
                        let i0 = GameBench.instructions()
                        let t0 = CACurrentMediaTime()
                        script(view, f + 60)
                        p.tick(1 / 120)
                        let dt = (CACurrentMediaTime() - t0) * 1000 - p.stats.drawableWaitMs
                        instr += GameBench.instructions() - i0
                        cpu += dt
                        maxCPU = max(maxCPU, dt)
                        samples.append(dt)
                        if (p.physicsStats?.awake ?? 0) > 0 { awakeFrames += 1 } else if settledAt < 0 { settledAt = f }
                        CATransaction.flush()
                        p.waitForGPU()
                        gpu += p.stats.gpuMs
                    }
                }
                let grown = Game3DBench.blocks() - blocks0
                samples.sort()
                let s = p.stats
                let ph = p.physicsStats ?? ScenePhysicsStats()
                print(String(format: "physics3d %@ frames %d bodies %d joints %d awake-frames %d settled %d steps %d cpu %.3f ms/frame p95 %.3f max %.3f %.3f M instr/frame gpu %.3f ms/frame memory %.1f MB (+%.1f) blocks %+d evaluations %d draws %d",
                             name, frames, ph.bodies, ph.joints, awakeFrames, settledAt, ph.steps - steps0, cpu / Double(frames), samples[frames * 95 / 100], maxCPU, Double(instr) / 1e6 / Double(frames), gpu / Double(frames), Game3DBench.footprintMB(), Game3DBench.footprintMB() - mem0, grown, view.runtime.stats.evaluations - eval0, s.drawCalls))
                window.close()
            }
        }
    }
}
