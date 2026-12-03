import AppKit
import Foundation
import LoomCore
import LoomUI
import LoomCompiler
import LoomTools
import Loom2D
import Loom3D

let combined = """
import p2d
import g3d
VStack {
    Physics(gravity: [0, 900], hz: 120) {
        for i in range(500) key i {
            Rect().frame(width: 10 + i % 3 * 4, height: 10 + i % 5 * 2).offset(x: 20 + i % 25 * 30, y: 10 + floor(i / 25) * 22).rotation(i * 13).body(.dynamic, restitution: 0.1)
        }
        Rect().frame(width: 600, height: 14).offset(x: 100, y: 560).rotation(4).body(.static)
    }.frame(width: 800, height: 600)
    Scene3D(camera: .perspective(fov: 50, position: [0, 12, 22]), shadows: false) {
        Mesh(.plane).size([40, 1, 40]).body3d(.static)
        for i in range(200) key i {
            Mesh(.box).size(0.6).position([i % 10 * 1.1 - 5, 1 + floor(i / 50) * 1.2 + i % 7 * 0.2, floor(i / 10) % 5 * 1.1 - 2.5]).body3d(.dynamic)
        }
        Mesh(.sphere).size(2).position([0, 9, 0]).body3d(.soft, pressure: 1.1, particles: 66, drag: true).id("soft")
    }.frame(width: 800, height: 600)
}
"""

struct Stats { var median: Double; var p95: Double; var max: Double; var avg: Double }

func stats(_ t: [Double]) -> Stats {
    let s = t.sorted()
    return Stats(median: s[s.count / 2], p95: s[min(s.count - 1, Int(Double(s.count) * 0.95))], max: s.last ?? 0, avg: s.reduce(0, +) / Double(max(1, s.count)))
}

func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

func measure(_ name: String, _ source: String, frames: Int, warmup: Int = 30, trust: LoomTrust = .app, kick: ((LoomPhysicsPlugin?, LoomScenePlugin?) -> Void)? = nil) -> String {
    let doc: Document
    do { doc = try LoomCompiler.compile(source) } catch { return "| \(name) | compile error: \(error) | | | | |" }
    let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 800, height: 1200), trust: trust)
    view.startSources()
    view.updateNow()
    let p2 = view.plugin(LoomPhysicsPlugin.self)
    let p3 = view.plugin(LoomScenePlugin.self)
    var t2: [Double] = [], t3: [Double] = []
    for f in 0..<(frames + warmup) {
        if f % 120 == 0 { kick?(p2, p3) }
        var a = now()
        p2?.tick(1 / 60)
        var b = now()
        if f >= warmup && p2 != nil { t2.append(Double(b - a) / 1e6) }
        a = now()
        p3?.tick(1 / 60)
        b = now()
        if f >= warmup && p3 != nil { t3.append(Double(b - a) / 1e6) }
    }
    func cell(_ t: [Double]) -> String {
        guard !t.isEmpty else { return "– | – | –" }
        let s = stats(t)
        return String(format: "%.3f | %.3f | %.3f", s.median, s.p95, s.max)
    }
    return "| \(name) | \(frames) | \(cell(t2)) | \(cell(t3)) |"
}

Loom2D.install()
Loom3D.install()
Loom3D.headless = true
let args = CommandLine.arguments
let frames = args.firstIndex(of: "--frames").flatMap { Int(args[$0 + 1]) } ?? 600
if !args.contains("--flight") {
print("| Scene | Frames | 2D median ms | 2D p95 ms | 2D max ms | 3D median ms | 3D p95 ms | 3D max ms |")
print("|---|---|---|---|---|---|---|---|")
print(measure("combined: 2D 500 bodies + 3D 200 bodies + soft body", combined, frames: frames) { p2, p3 in
    p2?.perform("p2d.shake", [.int(600)])
    p3?.perform("g3d.wake", [])
})
if !args.contains("--combined-only") {
    for page in LoomGallery.pages where page.id.hasPrefix("physics-") || page.id.hasPrefix("g3d-joints") || page.id.hasPrefix("g3d-stress") {
        print(measure(page.id, page.source, frames: frames / 2, trust: .user) { p2, p3 in
            p2?.perform("p2d.wake", [])
            p3?.perform("g3d.wake", [])
        })
    }
}
}

import Loom3DPhysics
import simd
import LoomGalleryDemos

func threadMs() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1048576 : 0
}

func procInstructions() -> Double {
    var info = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
    return r == 0 ? Double(info.ri_instructions) : 0
}

func flock(_ n: Int, logic: Bool) -> String {
    """
    import g3d
    import flight from "loom:flight"
    state birds = map(range(\(n)), i => flight.start)
    on fixedTick(dt) {
        \(logic ? "" : "if false {")
        for i in range(\(n)) {
            let id = "b" + str(i)
            let b = g3d.body(id)
            let s = flight.step(flight.bird, birds[i], b, [], flight.controls(0.2, 0.3, 0, 0, i % 2 == 0), [1, 0, 0], 9.81, dt)
            g3d.force(id, s.force)
            g3d.setSpin(id, s.spin)
            birds[i] = s
        }
        \(logic ? "" : "}")
    }
    Scene3D(tickHz: 60, tickBudget: 1000) {
        for i in range(\(n)) key i {
            Mesh(.box).size([0.3, 0.2, 0.5]).position([i % 8 * 6, 200, floor(i / 8) * 6]).body3d(.custom, mass: 0.4, velocity: [0, 0, -9], collide: false).id("b" + str(i))
        }
    }.frame(height: 300)
    """
}

struct SwiftBird {
    var phase: Float = 0
}

func swiftBirdStep(_ w: P3World, _ body: Int32, _ s: inout SwiftBird, flap: Bool, dt: Float) {
    let q = w.rotation(body)
    let f = simd_act(q, V3(0, 0, -1)), u = simd_act(q, V3(0, 1, 0)), r = simd_act(q, V3(1, 0, 0))
    let vel = w.linearVelocity(body)
    let va = vel - V3(1, 0, 0)
    let speed = simd_length(va)
    let aoa = atan2(-simd_dot(va, u), max(0.01, simd_dot(va, f)))
    let bank = atan2(-r.y, u.y), pitch = asin(max(-1, min(1, f.y)))
    let lift: Float = 0.3, slope: Float = 5, stall: Float = 0.28
    let over = abs(aoa) - stall
    let cl = over > 0 ? slope * stall * (aoa < 0 ? -1 : 1) * max(0.2, 1 - over / stall) : slope * aoa
    let liftDir = simd_length(simd_cross(r, va)) > 1e-6 ? simd_normalize(simd_cross(r, va)) : V3.zero
    var acc = liftDir * (lift * speed * speed * cl) - va * (lift * speed * (0.02 + 0.08 * cl * cl)) - r * (simd_dot(va, r) * 2)
    if flap {
        s.phase = (s.phase + dt * 4).truncatingRemainder(dividingBy: 1)
        acc += (f * 0.55 + u * 0.85) * (9 * (0.6 + 0.4 * sin(s.phase * 6.283185)))
    }
    let rollW = max(-3, min(3, (0.3 * 0.9 - bank) * 4)), pitchW = max(-2.5, min(2.5, (0.2 * 0.6 - pitch) * 3))
    let turn = -9.81 * sin(bank) / cos(max(-1.2, min(1.2, bank))) / max(3, speed)
    let slip = -atan2(simd_dot(va, r), max(1, simd_dot(va, f))) * 4
    w.applyForce(body, acc * w.mass(body))
    w.setAngularVelocity(body, f * rollW + r * pitchW + V3(0, turn + slip, 0))
}

func swiftFlock(_ n: Int, steps: Int) -> Double {
    let w = P3World()
    var bodies: [Int32] = []
    for i in 0..<n {
        var d = P3BodyDef(type: .dynamic, position: V3(Float(i % 8) * 6, 200, Float(i / 8) * 6), rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
        d.linearVelocity = V3(0, 0, -9)
        let b = w.createBody(d)
        var sd = P3ShapeDef()
        sd.category = 0
        sd.mask = 0
        _ = w.addShape(b, .box(halfExtents: V3(0.15, 0.1, 0.25)), sd)
        bodies.append(b)
    }
    var states = [SwiftBird](repeating: SwiftBird(), count: n)
    var logic = 0.0
    for _ in 0..<steps {
        let t0 = threadMs()
        for (i, b) in bodies.enumerated() { swiftBirdStep(w, b, &states[i], flap: i % 2 == 0, dt: 1 / 60) }
        logic += threadMs() - t0
        w.step(1 / 60, substeps: 4)
    }
    return logic / Double(steps)
}

func loomFlock(_ n: Int, logic: Bool, frames: Int) -> (ms: Double, instr: Double) {
    let doc = try! LoomCompiler.compile(flock(n, logic: logic))
    let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .app)
    view.startSources()
    view.updateNow()
    let p = view.plugin(LoomScenePlugin.self)!
    for _ in 0..<30 { p.tick(1 / 60) }
    let i0 = procInstructions(), t0 = threadMs()
    for _ in 0..<frames { p.tick(1 / 60) }
    return ((threadMs() - t0) / Double(frames), (procInstructions() - i0) / Double(frames))
}

if args.contains("--flight") {
    print("| Birds | .loom logic ms/tick | .loom M instr/tick | Swift logic ms/tick | ratio |")
    print("|---|---|---|---|---|")
    for n in [1, 8, 32, 64] {
        let with = loomFlock(n, logic: true, frames: 300), without = loomFlock(n, logic: false, frames: 300)
        let swift = swiftFlock(n, steps: 300)
        let loom = max(0, with.ms - without.ms)
        print(String(format: "| %d | %.3f (%.4f per bird) | %.2f | %.4f (%.5f per bird) | %.0fx |", n, loom, loom / Double(n), (with.instr - without.instr) / 1e6, swift, swift / Double(n), loom / max(swift, 1e-6)))
    }
    let page = LoomGallery.pages.first { $0.id == "g3d-flight" }!
    let before = footprintMB()
    let doc = try! LoomCompiler.compile(page.source)
    let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 800, height: 600), trust: .user)
    view.startSources()
    view.updateNow()
    let p = view.plugin(LoomScenePlugin.self)!
    view.runtime.set("target", .list([.int(18), .double(6.1), .int(-26)]))
    var times: [Double] = []
    for _ in 0..<1200 {
        let t0 = threadMs()
        p.tick(1 / 60)
        times.append(threadMs() - t0)
    }
    let s = stats(times)
    print(String(format: "flight page (headless, CPU per frame incl. scene update, no GPU): median %.3f ms, p95 %.3f ms, max %.3f ms, avg %.3f ms; footprint %.1f -> %.1f MB (+%.1f); delivered %@", s.median, s.p95, s.max, s.avg, before, footprintMB(), footprintMB() - before, String(describing: view.runtime.value(of: "delivered") ?? .null)))
}
