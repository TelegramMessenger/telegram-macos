import AppKit
import LoomCompiler
import LoomCore
import LoomUI
@_spi(Benchmark) import Loom3D

enum Game3DBench {
    static func footprintMB(details: Bool = false) -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        if details {
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            print("memory bytes footprint \(info.phys_footprint) internal \(info.internal) compressed \(info.compressed) graphics \(info.ledger_tag_graphics_footprint) graphicsCompressed \(info.ledger_tag_graphics_footprint_compressed) media \(info.ledger_tag_media_footprint) device \(info.device) mallocUsed \(heap.size_in_use) mallocAllocated \(heap.size_allocated)")
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    static func blocks() -> Int {
        var s = malloc_statistics_t()
        malloc_zone_statistics(nil, &s)
        return Int(s.blocks_in_use)
    }

    static func field(_ n: Int) -> String {
        """
        voxels bush(palette: ["g": "#5fae4f", "d": "#3f7f37", "b": "#6b4423"], size: [4, 4, 4], data: \"\"\"
        .... .bb. .bb. ....
        .gg. gddg gddg .gg.
        .gg. gddg gddg .gg.
        .... .gg. .gg. ....
        \"\"\", scale: 0.25)
        Scene3D(camera: .perspective(fov: 45, position: [0, 18, 22]), background: "#cfe8ff", fog: [20, 60]) {
            Light(.ambient, intensity: 0.5)
            Light(.directional, intensity: 0.8, direction: [-0.5, -1, -0.4])
            Mesh(.plane).size([80, 1, 80]).color("#9ccf7a")
            for i in range(\(n)) key i {
                Voxels("bush").position([(i % 50) - 25, 0, floor(i / 50) - 20]).spin([0, 20 + i % 30, 0])
            }
        }.frame(width: 392, height: 640)
        """
    }

    static func key(_ v: LoomView, _ code: UInt16, _ chars: String, down: Bool) {
        guard let e = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        down ? v.keyDown(with: e) : v.keyUp(with: e)
    }

    static func run() {
        Loom3D.install()
        LoomView.framesIgnoreOcclusion = true
        let size = NSSize(width: 392, height: 640)
        let pattern: [(UInt16, String)] = [(126, ""), (126, ""), (123, ""), (126, ""), (126, ""), (124, ""), (126, ""), (125, ""), (126, ""), (126, "")]
        var scenes: [(String, () -> String?, (LoomView, LoomScenePlugin, Int) -> Void)] = [
            ("mossling", { try? String(contentsOf: demoDirectory().appendingPathComponent("games/mossling.loom"), encoding: .utf8) }, { v, p, f in
                guard f % 24 == 0 else { return }
                if v.runtime.value(of: "dead") == .bool(true) {
                    key(v, 49, " ", down: true); key(v, 49, " ", down: false)
                    return
                }
                let (code, chars) = pattern[(f / 24) % pattern.count]
                key(v, code, chars, down: true)
                key(v, code, chars, down: false)
            }),
            ("field2000", { field(2000) }, { _, _, _ in }),
        ]
        let sculpt = CommandLine.arguments.contains("--sculpt")
        if let i = CommandLine.arguments.firstIndex(of: "--doc"), i + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[i + 1]
            scenes = [((path as NSString).lastPathComponent, { try? String(contentsOfFile: path, encoding: .utf8) }, { _, _, _ in })]
        } else if sculpt {
            scenes = [("Juniper Ridge 512", {
                let path = demoDirectory().appendingPathComponent("games/terrain.loom")
                guard let demo = try? String(contentsOf: path, encoding: .utf8),
                      let dimensions = demo.range(of: "Terrain(size: [64, 64], cell: 0.5") else { return nil }
                return demo.replacingCharacters(in: dimensions, with: "Terrain(size: [512, 512], cell: 0.0625")
            }, { _, _, _ in })]
        }
        let frames = max(1, CommandLine.arguments.firstIndex(of: "--frames").flatMap { i in i + 1 < CommandLine.arguments.count ? Int(CommandLine.arguments[i + 1]) : nil } ?? (sculpt ? 240 : 1200))
        print("game3d bench: \(frames) frames at 120 Hz per scene, app trust, \(Int(size.width))x\(Int(size.height)) at 2x, GPU waited for after every frame, cpu excludes the wait for a drawable")
        for (name, source, script) in scenes {
            guard let text = source(), let doc = try? LoomCompiler.compile(text) else { print("game3d \(name) failed to compile"); continue }
            autoreleasepool {
                let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let sceneStart = CACurrentMediaTime()
                let view = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: .app)
                window.contentView = view
                view.startSources()
                view.updateNow()
                guard let p = view.plugin(LoomScenePlugin.self) else {
                    let b0 = blocks()
                    for _ in 0..<frames { autoreleasepool { _ = view.handle("tick", [.double(0.008)]); CATransaction.flush() } }
                    print("game3d \(name) has no scene; \(frames) ticks through LoomView.handle grew blocks by \(blocks() - b0)")
                    return
                }
                if sculpt && p.scene.node("ridge")?.kind != .terrain {
                    print("game3d sculpt needs a terrain with id ridge")
                    return
                }
                if sculpt && CommandLine.arguments.contains("--blocks") {
                    key(view, 11, "b", down: true)
                    key(view, 11, "b", down: false)
                }
                var fullMs = 0.0
                let warmStart = CACurrentMediaTime()
                var warmFrames = 0
                var loadingMs: [Double] = [], loadThreadMs: [Double] = []
                let terrain = p.scene.nodes.contains { $0.kind == .terrain }
                while warmFrames < 60 || (p.scene.hasTerrainWork && warmFrames < 4096) {
                    let loading = p.scene.hasTerrainWork
                    let start = CACurrentMediaTime()
                    let threadStart = loading ? clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) : 0
                    script(view, p, warmFrames)
                    p.tick(1 / 120)
                    if loading {
                        let elapsed = (CACurrentMediaTime() - start) * 1000 - p.stats.drawableWaitMs
                        loadingMs.append(elapsed)
                        loadThreadMs.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - threadStart) / 1e6)
                        if CommandLine.arguments.contains("--load-trace") {
                            print(String(format: "load tick %d cpu %.3f draws %d", warmFrames + 1, elapsed, p.stats.drawCalls))
                        }
                    }
                    CATransaction.flush()
                    p.waitForGPU()
                    if loading && !p.scene.hasTerrainWork { fullMs = (CACurrentMediaTime() - sceneStart) * 1000 }
                    if loading && p.scene.hasTerrainWork {
                        let remaining = 1.0 / 120 - (CACurrentMediaTime() - start)
                        if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
                    }
                    warmFrames += 1
                }
                if terrain {
                    if !loadingMs.isEmpty {
                        loadingMs.sort()
                        loadThreadMs.sort()
                        print(String(format: "game3d %@ terrain load %d frames CPU p95 %.3f max %.3f ms, thread p95 %.3f max %.3f ms", name, loadingMs.count, loadingMs[loadingMs.count * 95 / 100], loadingMs.last ?? 0, loadThreadMs[loadThreadMs.count * 95 / 100], loadThreadMs.last ?? 0))
                    }
                    print(String(format: "game3d %@ terrain full %.2f ms %@", name, fullMs, p.terrainMemory()))
                    let resident = p.scene.nodes.reduce(0) { $0 + ($1.mesh?.triangles ?? 0) }
                    print(String(format: "game3d %@ warmup %d frames %.1f ms, %d resident mesh triangles, ready %@",
                                 name, warmFrames, (CACurrentMediaTime() - warmStart) * 1000, resident, p.scene.hasTerrainWork ? "false" : "true"))
                }
                if !p.stats.metal { print("game3d \(name) Metal unavailable, timings cover the headless scene update") }
                let mem0 = footprintMB()
                let blocks0 = blocks()
                var cpu: Double = 0, gpu: Double = 0, instr: UInt64 = 0, maxCPU: Double = 0
                let bytesBefore = p.uploadedMeshBytes
                let brush: [Value] = [.string("ridge"), .double(0), .double(0), .double(3), .double(0.02)]
                var samples: [Double] = []
                samples.reserveCapacity(frames)
                for f in 0..<frames {
                    autoreleasepool {
                        let i0 = GameBench.instructions()
                        let t0 = CACurrentMediaTime()
                        if sculpt { p.perform("g3d.sculpt", brush) }
                        script(view, p, f + warmFrames)
                        p.tick(1 / 120)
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
                let grown = blocks() - blocks0
                samples.sort()
                let s = p.stats
                let score = view.runtime.value(of: "best").map { "\($0.text)" } ?? "-"
                print(String(format: "game3d %@ frames %d nodes %d instances %d draws %d triangles %d cpu %.3f ms/frame p95 %.3f max %.3f %.3f M instr/frame gpu %.3f ms/frame memory %.1f MB (+%.1f) skipped %d ticks %d blocks %+d best %@",
                             name, frames, s.nodes, s.instances, s.drawCalls, s.triangles, cpu / Double(frames), samples[frames * 95 / 100], maxCPU, Double(instr) / 1e6 / Double(frames), gpu / Double(frames), footprintMB(details: terrain), footprintMB() - mem0, s.skipped, s.ticks, grown, score))
                if sculpt {
                    print(String(format: "sculpt %@ %@ %d frames, mean %.3f p95 %.3f max %.3f ms, %.0f mesh bytes/frame",
                                 name, CommandLine.arguments.contains("--blocks") ? "blocks" : "smooth", frames, cpu / Double(frames),
                                 samples[frames * 95 / 100], maxCPU, Double(p.uploadedMeshBytes - bytesBefore) / Double(frames)))
                }
                if CommandLine.arguments.contains("--vm-footprint") {
                    let report = Process()
                    report.executableURL = URL(fileURLWithPath: "/usr/bin/footprint")
                    report.arguments = ["-f", "bytes", "-p", String(getpid())]
                    do {
                        try report.run()
                        report.waitUntilExit()
                    } catch { print("footprint failed: \(error)") }
                }
                window.close()
            }
        }
    }
}
