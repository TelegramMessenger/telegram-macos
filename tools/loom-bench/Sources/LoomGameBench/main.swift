import AppKit
import Foundation
import QuartzCore
import simd
import LoomCore
import LoomUI
import LoomCompiler
import Loom2D
import Loom3D
import Loom3DPhysics

typealias MallocLogger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

var allocations = 0
var counting = false
let mallocLoggerSlot = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger")?.assumingMemoryBound(to: MallocLogger?.self)
let countingLogger: MallocLogger = { type, _, _, _, _, _ in
    if counting && type & 2 != 0 && pthread_main_np() != 0 { allocations += 1 }
}

func startCounting() { allocations = 0; counting = true; mallocLoggerSlot?.pointee = countingLogger }
func stopCounting() -> Int { counting = false; mallocLoggerSlot?.pointee = nil; return allocations }

func threadNs() -> UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }

func procInstructions() -> Double {
    var info = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
    return r == 0 ? Double(info.ri_instructions) : 0
}

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1048576 : 0
}

struct Sample {
    var instr: Double
    var medianMs: Double
    var p95Ms: Double
    var allocs: Double
    var drops60: Int
    var drops120: Int
}

func run(frames: Int, warmup: Int = 20, _ body: () -> Void) -> Sample {
    for _ in 0..<warmup { body() }
    var times: [Double] = []
    times.reserveCapacity(frames)
    startCounting()
    let i0 = procInstructions()
    for _ in 0..<frames {
        let t0 = threadNs()
        body()
        times.append(Double(threadNs() - t0) / 1e6)
    }
    let instr = procInstructions() - i0
    let allocs = stopCounting()
    times.sort()
    return Sample(instr: instr / Double(frames) / 1e6, medianMs: times[times.count / 2], p95Ms: times[min(times.count - 1, times.count * 95 / 100)],
                  allocs: Double(allocs) / Double(frames), drops60: times.filter { $0 > 1000.0 / 60 }.count, drops120: times.filter { $0 > 1000.0 / 120 }.count)
}

let header = """
import v from "loom:vec3"
state ents = map(range(N), i => ["x": i % 40 * 20, "y": floor(i / 40) * 20, "vx": i % 7 - 3, "vy": i % 5 - 2])
state rocks = map(range(16), i => ["x": i % 4 * 200 + 100, "y": floor(i / 4) * 150 + 75])
state out = 0
state hud = 0

"""

struct Scenario {
    let id: String
    let op: String
    let loom: String
    let swift: (Int) -> () -> Void
    var render = false
}

struct Ent { var x: Double; var y: Double; var vx: Double; var vy: Double }

func ents(_ n: Int) -> [Ent] {
    var out: [Ent] = []
    for i in 0..<n {
        let x = Double(i % 40 * 20), y = Double(i / 40 * 20)
        let vx = Double(i % 7 - 3), vy = Double(i % 5 - 2)
        out.append(Ent(x: x, y: y, vx: vx, vy: vy))
    }
    return out
}
func rock(_ i: Int) -> SIMD2<Double> {
    let x: Double = Double(i % 4 * 200 + 100)
    let y: Double = Double(i / 4 * 150 + 75)
    return SIMD2<Double>(x, y)
}
let rocks: [SIMD2<Double>] = (0..<16).map(rock)

var sink = 0.0

let scenarios: [Scenario] = [
    Scenario(id: "vec", op: "vector math (cross, norm, dot, scale, add)", loom: """
    on frame(dt) {
        let r = map(range(N), i => v.dot(v.norm(v.cross([i, 1, 2], [2, i, 1])), v.add(v.scale([1, 2, 3], dt), [i, 0, 1])))
        out = r[0]
    }
    VStack { Text("vec") }
    """, swift: { n in
        { var acc = 0.0
            for i in 0..<n {
                let a = SIMD3<Double>(Double(i), 1, 2), b = SIMD3<Double>(2, Double(i), 1)
                let c = simd_cross(a, b), l = simd_length(c)
                let nrm = l > 1e-6 ? c / l : .zero
                acc += simd_dot(nrm, SIMD3<Double>(1, 2, 3) * (1.0 / 60) + SIMD3<Double>(Double(i), 0, 1))
            }
            sink += acc }
    }),
    Scenario(id: "integrate", op: "integration (map over entity records, one state write)", loom: """
    on frame(dt) {
        ents = map(ents, e => ["x": e.x + e.vx * dt * 60, "y": e.y + e.vy * dt * 60, "vx": e.vx, "vy": e.vy])
    }
    VStack { Text("integrate") }
    """, swift: { n in
        var es = ents(n)
        return { for i in es.indices { es[i].x += es[i].vx; es[i].y += es[i].vy }; sink += es[0].x }
    }),
    Scenario(id: "collide", op: "collision (walls + 16 circle obstacles per entity)", loom: """
    func hits(e) = any(rocks, r => (e.x - r.x) * (e.x - r.x) + (e.y - r.y) * (e.y - r.y) < 400)
    func bounce(e) {
        let vx = e.x < 0 || e.x > 800 ? -e.vx : e.vx
        let vy = e.y < 0 || e.y > 600 ? -e.vy : e.vy
        let hit = hits(e)
        return ["x": e.x + vx, "y": e.y + vy, "vx": hit ? -vx : vx, "vy": hit ? -vy : vy]
    }
    on frame(dt) { ents = map(ents, e => bounce(e)) }
    VStack { Text("collide") }
    """, swift: { n in
        var es = ents(n)
        return {
            for i in es.indices {
                var e = es[i]
                if e.x < 0 || e.x > 800 { e.vx = -e.vx }
                if e.y < 0 || e.y > 600 { e.vy = -e.vy }
                let p = SIMD2(e.x, e.y)
                if rocks.contains(where: { simd_length_squared(p - $0) < 400 }) { e.vx = -e.vx; e.vy = -e.vy }
                e.x += e.vx; e.y += e.vy
                es[i] = e
            }
            sink += es[0].x
        }
    }),
    Scenario(id: "writes", op: "state writes (ents[i] = record in a for loop)", loom: """
    on frame(dt) {
        for i in range(N) {
            let e = ents[i]
            ents[i] = ["x": e.x + e.vx, "y": e.y + e.vy, "vx": e.vx, "vy": e.vy]
        }
    }
    VStack { Text("writes") }
    """, swift: { n in
        var es = ents(n)
        return { for i in 0..<n { let e = es[i]; es[i] = Ent(x: e.x + e.vx, y: e.y + e.vy, vx: e.vx, vy: e.vy) }; sink += es[0].x }
    }),
    Scenario(id: "fields", op: "field writes (ents[i].x = … in a for loop)", loom: """
    on frame(dt) {
        for i in range(N) {
            ents[i].x = ents[i].x + ents[i].vx
        }
    }
    VStack { Text("fields") }
    """, swift: { n in
        var es = ents(n)
        return { for i in 0..<n { es[i].x += es[i].vx }; sink += es[0].x }
    }),
    Scenario(id: "layers", op: "sprite/layer updates (N views follow integrated positions, render)", loom: """
    on frame(dt) {
        ents = map(ents, e => ["x": e.x + e.vx * dt * 60, "y": e.y + e.vy * dt * 60, "vx": e.vx, "vy": e.vy])
    }
    ZStack(alignment: .topLeading) {
        for e, i in ents key i { Circle().fill(.accent).frame(width: 8, height: 8).offset(x: e.x, y: e.y) }
    }.frame(width: 800, height: 600)
    """, swift: { n in
        var es = ents(n)
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let layers = (0..<n).map { _ -> CALayer in
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
            l.cornerRadius = 4
            l.backgroundColor = NSColor.systemBlue.cgColor
            root.addSublayer(l)
            return l
        }
        return {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for i in es.indices {
                es[i].x += es[i].vx; es[i].y += es[i].vy
                layers[i].position = CGPoint(x: es[i].x + 4, y: es[i].y + 4)
            }
            CATransaction.commit()
        }
    }, render: true),
    Scenario(id: "signals", op: "signals (one HUD slot changes per frame next to N static views, render)", loom: """
    on frame(dt) { hud = hud + 1 }
    VStack(alignment: .leading) {
        Text("score \\(hud)")
        for e, i in ents key i { Rect().fill(.accent).frame(width: 8, height: 2) }
    }.frame(width: 800)
    """, swift: { n in
        let root = CALayer()
        let text = CATextLayer()
        root.addSublayer(text)
        for _ in 0..<n { let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: 8, height: 2); root.addSublayer(l) }
        var hud = 0
        return {
            hud += 1
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            text.string = "score \(hud)"
            CATransaction.commit()
        }
    }, render: true),
]

func compile(_ source: String) -> Document? {
    do { return try LoomCompiler.compile(source) } catch { print("compile error: \(error)"); return nil }
}

func measureLoom(_ s: Scenario, _ n: Int, trust: LoomTrust, frames: Int) -> Sample? {
    let src = header.replacingOccurrences(of: "range(N)", with: "range(\(n))") + s.loom.replacingOccurrences(of: "range(N)", with: "range(\(n))")
    guard let doc = compile(src) else { return nil }
    let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 800, height: 600), trust: trust)
    view.startSources()
    view.updateNow()
    let args: [Value] = [.double(1.0 / 60)]
    return run(frames: frames) {
        _ = view.handle("frame", args)
        if s.render { view.updateNow() }
    }
}

func hostSource(_ n: Int, logic: Bool) -> String {
    """
    import g3d
    state out = 0
    on fixedTick(dt) {
        \(logic ? "" : "if false {")
        for i in range(\(n)) {
            let id = "b" + str(i)
            let b = g3d.body(id)
            g3d.force(id, [0, b.mass * 9.81, -b.velocity[2] * 0.1])
            g3d.setSpin(id, b.up)
        }
        \(logic ? "" : "}")
    }
    Scene3D(tickHz: 60, tickBudget: 1000) {
        for i in range(\(n)) key i {
            Mesh(.box).size([0.3, 0.2, 0.5]).position([i % 32 * 2, 50, floor(i / 32) * 2]).body3d(.custom, mass: 0.4, velocity: [0, 0, -9], collide: false).id("b" + str(i))
        }
    }.frame(height: 300)
    """
}

func measureHost(_ n: Int, trust: LoomTrust, frames: Int) -> Sample? {
    func one(_ logic: Bool) -> Sample? {
        guard let doc = compile(hostSource(n, logic: logic)) else { return nil }
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        view.startSources()
        view.updateNow()
        guard let p = view.plugin(LoomScenePlugin.self) else { return nil }
        return run(frames: frames) { p.tick(1.0 / 60) }
    }
    guard let with = one(true), let without = one(false) else { return nil }
    return Sample(instr: with.instr - without.instr, medianMs: with.medianMs - without.medianMs, p95Ms: with.p95Ms - without.p95Ms, allocs: with.allocs - without.allocs, drops60: with.drops60, drops120: with.drops120)
}

func swiftHost(_ n: Int) -> () -> Void {
    let w = P3World()
    var bodies: [Int32] = []
    for i in 0..<n {
        var d = P3BodyDef(type: .dynamic, position: V3(Float(i % 32) * 2, 50, Float(i / 32) * 2), rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
        d.linearVelocity = V3(0, 0, -9)
        let b = w.createBody(d)
        var sd = P3ShapeDef()
        sd.category = 0
        sd.mask = 0
        _ = w.addShape(b, .box(halfExtents: V3(0.15, 0.1, 0.25)), sd)
        bodies.append(b)
    }
    return {
        for b in bodies {
            let q = w.rotation(b)
            let v = w.linearVelocity(b)
            w.applyForce(b, V3(0, w.mass(b) * 9.81, -v.z * 0.1))
            w.setAngularVelocity(b, simd_act(q, V3(0, 1, 0)))
        }
    }
}

Loom2D.install()
Loom3D.install()
Loom3D.headless = true
let argv = CommandLine.arguments
let frames = argv.firstIndex(of: "--frames").flatMap { Int(argv[$0 + 1]) } ?? 300
let only = argv.firstIndex(of: "--only").map { argv[$0 + 1] }
let sizes = argv.firstIndex(of: "--n").map { argv[$0 + 1].split(separator: ",").compactMap { Int($0) } } ?? [10, 100, 1000]
let trusts: [(String, LoomTrust)] = argv.contains("--app-only") ? [("app", .app)] : (argv.contains("--user-only") ? [("user", .user)] : [("app", .app), ("user", .user)])
let profile = argv.firstIndex(of: "--profile").map { argv[$0 + 1] }

if let dump = argv.firstIndex(of: "--dump").map({ argv[$0 + 1] }), let s = scenarios.first(where: { $0.id == dump }) {
    let doc = compile(header.replacingOccurrences(of: "range(N)", with: "range(10)") + s.loom.replacingOccurrences(of: "range(N)", with: "range(10)"))!
    for (i, e) in doc.exprs.enumerated() { print(i, e.code.map { "\($0)" }.joined(separator: " ; ")) }
    for (i, a) in doc.actions.enumerated() { print("action", i, a.ops) }
    for i in doc.exprs.indices where doc.exprs[i].compiles { if let k = VM.kernelListing(program: doc.exprs, index: i) { print("kernel", i); print(k) } }
    let rt = LoomRuntime(document: doc, trust: .app)
    _ = rt.flush()
    for a in doc.actions.indices { if let k = VM.loopKernelListing(document: doc, header: a, locals: [.null, .list((0..<10).map { .int($0) }), .int(0), .int(0), rt.slots.first?.asList?.first ?? .null], slots: rt.slots) { print("loop", a); print(k) } }
    exit(0)
}

if let profile {
    let n = sizes.first ?? 100
    let trust = trusts.first?.1 ?? .app
    if profile == "host" {
        let doc = compile(hostSource(n, logic: true))!
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        view.startSources(); view.updateNow()
        let p = view.plugin(LoomScenePlugin.self)!
        for _ in 0..<frames { p.tick(1.0 / 60) }
    } else if let s = scenarios.first(where: { $0.id == profile }) {
        let doc = compile(header.replacingOccurrences(of: "range(N)", with: "range(\(n))") + s.loom.replacingOccurrences(of: "range(N)", with: "range(\(n))"))!
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 800, height: 600), trust: trust)
        view.startSources(); view.updateNow()
        for _ in 0..<frames { _ = view.handle("frame", [.double(1.0 / 60)]); if s.render { view.updateNow() } }
        let e = view.runtime.value(of: "ents")
        print("ents count", e?.asList?.count ?? -1, "first", e?.asList?.first.map { $0.text } ?? "nil", "error", view.runtime.lastActionError ?? "none")
    }
    exit(0)
}

let before = footprintMB()
print("| Operation | N | Swift M instr | Swift ms | Swift allocs | " + trusts.map { "\($0.0) M instr | \($0.0) ms med/p95 | \($0.0) allocs | \($0.0) drops 60/120 | \($0.0) x Swift" }.joined(separator: " | ") + " |")
print("|---|---|---|---|---|" + trusts.map { _ in "---|---|---|---|---|" }.joined() )
func row(_ name: String, _ n: Int, swift: Sample, loom: [Sample?]) {
    var cells = [name, String(n), String(format: "%.3f", swift.instr), String(format: "%.4f", swift.medianMs), String(format: "%.0f", swift.allocs)]
    for s in loom {
        guard let s else { cells += ["–", "–", "–", "–", "–"]; continue }
        cells += [String(format: "%.3f", s.instr), String(format: "%.3f/%.3f", s.medianMs, s.p95Ms), String(format: "%.0f", s.allocs), "\(s.drops60)/\(s.drops120)", String(format: "%.0f", s.instr / max(swift.instr, 0.0005))]
    }
    print("| " + cells.joined(separator: " | ") + " |")
}
for s in scenarios where only == nil || only == s.id {
    for n in sizes {
        let swift = run(frames: frames, s.swift(n))
        row(s.id, n, swift: swift, loom: trusts.map { measureLoom(s, n, trust: $0.1, frames: frames) })
    }
}
if only == nil || only == "host" {
    for n in sizes {
        let swift = run(frames: frames, swiftHost(n))
        row("host", n, swift: swift, loom: trusts.map { measureHost(n, trust: $0.1, frames: frames) })
    }
}
print(String(format: "footprint %.1f -> %.1f MB", before, footprintMB()))
