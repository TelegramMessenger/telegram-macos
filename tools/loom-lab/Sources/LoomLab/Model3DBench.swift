import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import Loom3D
import LoomGLTF

enum Model3DBench {
    static func crowdScene(count: Int, offscreen: Bool = false, model: String = "hero.usdz", mix: Bool = false) -> String {
        let clips = model == "hero.usdz" ? ["walk", "run", "idle", "jump"] : ["walk", "run", "idle", "dance"]
        var lines: [String] = []
        let zOffset = offscreen ? 120 : 0
        lines.append("Scene3D(camera: .perspective(fov: 48, position: [0, 8, 16], target: [0, 1, 0]), background: \"#141925\", fog: [25, 70], fogColor: \"#141925\") {")
        lines.append("    Light(.ambient, intensity: 0.5)")
        lines.append("    Light(.directional, intensity: 0.9, direction: [-0.4, -1, -0.5])")
        lines.append("    Mesh(.plane).size([60, 1, 60]).color(\"#2b3648\")")
        for i in 0 ..< count {
            let col = i % 10
            let row = i / 10
            let x = Double(col) * 1.4 - 6.3
            let z = Double(row) * 1.6 - 3.2 + Double(zOffset)
            let clip = clips[i % clips.count]
            let spd = 0.85 + Double(i % 5) * 0.1
            let start = Double(i % 7) * 0.12
            let layers = mix ? ".mix(\"run\", weight: \(Double(i % 5) * 0.2)).mix(\"wave\", weight: 1, joint: \"chest\")" : ""
            lines.append("    Model(\"\(model)\").position([\(x), 0, \(z)]).rotation([0, \((i * 37) % 360), 0]).play(\"\(clip)\", loop: true, speed: \(spd), time: \(start))\(layers).id(\"c\(i)\")")
        }
        lines.append("}.frame(width: 392, height: 640)")
        return lines.joined(separator: "\n")
    }

    static func measure(name: String, source: String, frames: Int) -> (cpuAvg: Double, cpuP95: Double, cpuMax: Double, instrM: Double, gpuAvg: Double, memMB: Double, memDeltaMB: Double, stats: LoomSceneStats, grownBlocks: Int) {
        let size = NSSize(width: 392, height: 640)
        guard let doc = try? LoomCompiler.compile(source) else {
            fatalError("models3d bench failed to compile \(name)")
        }
        var out: (Double, Double, Double, Double, Double, Double, Double, LoomSceneStats, Int) = (0, 0, 0, 0, 0, 0, 0, LoomSceneStats(), 0)
        autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: .app)
            window.contentView = view
            view.startSources()
            view.updateNow()
            guard let p = view.plugin(LoomScenePlugin.self) else {
                fatalError("models3d bench missing LoomScenePlugin")
            }
            for _ in 0 ..< 60 {
                p.tick(1.0 / 120.0)
                CATransaction.flush()
                p.waitForGPU()
            }
            let mem0 = Game3DBench.footprintMB()
            let blocks0 = Game3DBench.blocks()
            var cpu: Double = 0, gpu: Double = 0, instr: UInt64 = 0, maxCPU: Double = 0
            var samples: [Double] = []
            samples.reserveCapacity(frames)
            for _ in 0 ..< frames {
                autoreleasepool {
                    let i0 = GameBench.instructions()
                    let t0 = CACurrentMediaTime()
                    p.tick(1.0 / 120.0)
                    let dt = (CACurrentMediaTime() - t0) * 1000 - p.stats.drawableWaitMs
                    instr += GameBench.instructions() - i0
                    cpu += dt
                    maxCPU = max(maxCPU, dt)
                    samples.append(dt)
                    CATransaction.flush()
                    p.waitForGPU()
                    gpu += p.stats.gpuMs
                }
            }
            let grown = Game3DBench.blocks() - blocks0
            samples.sort()
            let memNow = Game3DBench.footprintMB()
            out = (
                cpu / Double(frames),
                samples[frames * 95 / 100],
                maxCPU,
                Double(instr) / 1e6 / Double(frames),
                gpu / Double(frames),
                memNow,
                memNow - mem0,
                p.stats,
                grown
            )
            window.close()
        }
        return out
    }

    static func measureMemoryPerCharacter(count: Int, model: String = "hero.usdz") -> (sharedAssetBytes: Int, perCharacterKB: Double) {
        let asset = ModelLibrary.asset(named: model, trust: .app)
        let sharedBytes = asset?.byteCost ?? 0
        var s0 = malloc_statistics_t()
        var s1 = malloc_statistics_t()
        var players: [AnimationPlayer3D] = []
        players.reserveCapacity(count)
        if let asset {
            malloc_zone_statistics(nil, &s0)
            for i in 0 ..< count {
                let p = AnimationPlayer3D(asset: asset)
                p.play(clip: i % 2 == 0 ? "walk" : "run", loop: true, blend: 0.2)
                p.advance(dt: 0.05)
                p.evaluatePose()
                players.append(p)
            }
            malloc_zone_statistics(nil, &s1)
        }
        let deltaBytes = max(0, Int(s1.size_in_use) - Int(s0.size_in_use))
        withExtendedLifetime(players) {}
        return (sharedBytes, Double(deltaBytes) / Double(max(1, count)) / 1024.0)
    }

    static func run() {
        Loom3D.install()
        DemoModels.register()
        LoomView.framesIgnoreOcclusion = true
        let frames = CommandLine.arguments.firstIndex(of: "--frames").flatMap { i in i + 1 < CommandLine.arguments.count ? Int(CommandLine.arguments[i + 1]) : nil } ?? 1200
        let count = CommandLine.arguments.firstIndex(of: "--count").flatMap { i in i + 1 < CommandLine.arguments.count ? Int(CommandLine.arguments[i + 1]) : nil } ?? 50
        guard frames > 0, count > 0 else {
            fputs("models3d bench requires positive frame and character counts\n", stderr)
            exit(1)
        }
        let model = CommandLine.arguments.firstIndex(of: "--model").flatMap { i in i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : nil } ?? "hero.usdz"
        let mix = CommandLine.arguments.contains("--mix")
        if model.hasSuffix(".glb") {
            let glb = DemoGLTF3D.glb()
            var best = Double.greatestFiniteMagnitude, total = 0.0
            let runs = 50
            for _ in 0 ..< runs {
                let t0 = CACurrentMediaTime()
                _ = try? GLTFImporter.payload(from: glb, options: .plugin)
                let ms = (CACurrentMediaTime() - t0) * 1000
                best = min(best, ms); total += ms
            }
            let payload = (try? GLTFImporter.payload(from: glb, options: .plugin))?.encoded().count ?? 0
            print(String(format: "gltf import %@ %d bytes -> payload %d bytes: avg %.3f ms min %.3f ms (%d runs, plugin limits)", model, glb.count, payload, total / Double(runs), best, runs))
        }
        print("models3d bench: model \(model)\(mix ? " with .mix run+wave layers" : "")")
        print("models3d bench: \(count) animated skinned characters at 120 Hz (\(frames) frames, 392x640 @ 2x, GPU waited per frame, frame budget 8.33 ms)")
        let (sharedBytes, perCharKB) = measureMemoryPerCharacter(count: count, model: model)
        let onScreen = measure(name: "crowd\(count)", source: crowdScene(count: count, offscreen: false, model: model, mix: mix), frames: frames)
        guard onScreen.stats.metal, onScreen.stats.instances > 0, onScreen.stats.drawCalls > 0 else {
            fputs("models3d bench could not render Metal frames\n", stderr)
            exit(1)
        }
        print(String(format: "models3d crowd%d frames %d nodes %d instances %d draws %d triangles %d culled %d cpu %.3f ms/frame p95 %.3f max %.3f %.3f M instr/frame gpu %.3f ms/frame memory %.1f MB (%+.2f) blocks %+d sharedAsset %.1f KB perChar %.2f KB",
                     count, frames, onScreen.stats.nodes, onScreen.stats.instances, onScreen.stats.drawCalls, onScreen.stats.triangles, onScreen.stats.culled,
                     onScreen.cpuAvg, onScreen.cpuP95, onScreen.cpuMax, onScreen.instrM, onScreen.gpuAvg, onScreen.memMB, onScreen.memDeltaMB, onScreen.grownBlocks,
                     Double(sharedBytes) / 1024.0, perCharKB))
        let culled = measure(name: "culled\(count)", source: crowdScene(count: count, offscreen: true, model: model, mix: mix), frames: min(frames, 300))
        print(String(format: "models3d culled%d frames %d nodes %d instances %d draws %d triangles %d culled %d cpu %.3f ms/frame p95 %.3f %.3f M instr/frame gpu %.3f ms/frame",
                     count, min(frames, 300), culled.stats.nodes, culled.stats.instances, culled.stats.drawCalls, culled.stats.triangles, culled.stats.culled,
                     culled.cpuAvg, culled.cpuP95, culled.instrM, culled.gpuAvg))
    }
}
