#!/usr/bin/env python3
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
RUST_WS = Path(__file__).resolve().parent.parent
SWIFT_SRC = ROOT / "packages" / "ChatHistoryPosition" / "Sources" / "ChatHistoryChanges"

SWIFT_DRIVER = r'''
import Foundation
import ChatHistoryChanges

struct Rng {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func usizeRange(_ lo: Int, _ hiIncl: Int) -> Int {
        let span = UInt64(hiIncl - lo + 1)
        return lo + Int(next() % span)
    }
    mutating func i64Range(_ lo: Int64, _ hiIncl: Int64) -> Int64 {
        let span = UInt64(bitPattern: hiIncl &- lo) &+ 1
        return lo &+ Int64(bitPattern: next() % span)
    }
    mutating func chancePct(_ pct: UInt64) -> Bool { (next() % 100) < pct }
}

struct Hasher128 {
    var h1: UInt64 = 0xcbf2_9ce4_8422_2325
    var h2: UInt64 = 0x9E37_79B9_7F4A_7C15
    @inline(__always) mutating func u64(_ v: UInt64) {
        h1 = (h1 ^ v) &* 0x100_0000_01b3
        let r = (h2 << 13) | (h2 >> 51)
        h2 = (r &+ (v ^ 0xBF58_476D_1CE4_E5B9)) &* 0x94D0_49BB_1331_11EB
    }
    @inline(__always) mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }
    @inline(__always) mutating func u8(_ v: UInt8) { u64(UInt64(v)) }
    @inline(__always) mutating func bool(_ v: Bool) { u64(v ? 1 : 0) }
    @inline(__always) mutating func f64(_ v: Double) { u64(v.bitPattern) }
    @inline(__always) mutating func ids(_ xs: [Int64]) {
        u64(UInt64(xs.count))
        for x in xs { i64(x) }
    }
    mutating func event(_ e: HistoryChangeEvent<Int64>) {
        switch e {
        case .appendedAtBottom(let x, let d): u8(1); ids(x); u8(d.rawValue)
        case .ownSendStarted(let x): u8(2); ids(x)
        case .ownSendCompleted(let x): u8(3); ids(x)
        case .ownSendFailed(let x): u8(4); ids(x)
        case .insertedAbove(let x): u8(5); ids(x)
        case .insertedBelow(let x): u8(6); ids(x)
        case .inserted(let x, let l): u8(7); ids(x); u8(l.rawValue)
        case .deleted(let x, let l): u8(8); ids(x); u8(l.rawValue)
        case .edited(let x, let l): u8(9); i64(x); u8(l.rawValue)
        case .resized(let x, let l): u8(10); i64(x); u8(l.rawValue)
        case .attributesChanged(let x, let l): u8(11); i64(x); u8(l.rawValue)
        case .regrouped(let r, let i, let l): u8(12); ids(r); ids(i); u8(l.rawValue)
        case .dateHeaderChanged(let r, let i): u8(13); ids(r); ids(i)
        case .replaced(let o, let n, let l): u8(14); i64(o); i64(n); u8(l.rawValue)
        case .moved(let x): u8(15); ids(x)
        case .windowReplaced(let r, let i): u8(16); u64(UInt64(r)); u64(UInt64(i))
        }
    }
    mutating func result(_ c: HistoryChanges<Int64>, _ p: HistoryMotionPlan<Int64>) {
        u64(UInt64(c.commonCount))
        ids(c.arrivals)
        u64(UInt64(c.events.count))
        for e in c.events { event(e) }
        bool(p.slides); bool(p.resizes); bool(p.follows)
        let enter = p.enter.sorted { $0.key < $1.key }
        u64(UInt64(enter.count))
        for (k, v) in enter {
            i64(k)
            switch v {
            case .slide(let d): u8(1); f64(d)
            case .rise(let d): u8(2); f64(d)
            case .fade: u8(3)
            }
        }
        ids(p.exit.sorted())
        ids(p.reshaped.sorted())
        ids(p.hiddenArrivals)
        u64(UInt64(p.policies.count))
        for mp in p.policies { event(mp.event); u8(mp.style.rawValue) }
    }
}

func hexU64(_ v: UInt64) -> String {
    let digits: [UInt8] = Array("0123456789abcdef".utf8)
    var buf = [UInt8](repeating: 48, count: 16)
    var x = v
    for i in stride(from: 15, through: 0, by: -1) { buf[i] = digits[Int(x & 0xf)]; x >>= 4 }
    return String(decoding: buf, as: UTF8.self)
}

func encList<T>(_ xs: [T], _ f: (T) -> String) -> String { "[" + xs.map(f).joined(separator: ",") + "]" }
func encEvent(_ e: HistoryChangeEvent<Int64>) -> String {
    switch e {
    case .appendedAtBottom(let x, let d): return "AB(\(encList(x) { "\($0)" }),\(d.rawValue))"
    case .ownSendStarted(let x): return "OSS(\(encList(x) { "\($0)" }))"
    case .ownSendCompleted(let x): return "OSC(\(encList(x) { "\($0)" }))"
    case .ownSendFailed(let x): return "OSF(\(encList(x) { "\($0)" }))"
    case .insertedAbove(let x): return "IA(\(encList(x) { "\($0)" }))"
    case .insertedBelow(let x): return "IB(\(encList(x) { "\($0)" }))"
    case .inserted(let x, let l): return "IN(\(encList(x) { "\($0)" }),\(l.rawValue))"
    case .deleted(let x, let l): return "DL(\(encList(x) { "\($0)" }),\(l.rawValue))"
    case .edited(let x, let l): return "ED(\(x),\(l.rawValue))"
    case .resized(let x, let l): return "RS(\(x),\(l.rawValue))"
    case .attributesChanged(let x, let l): return "AC(\(x),\(l.rawValue))"
    case .regrouped(let r, let i, let l): return "RG(\(encList(r) { "\($0)" }),\(encList(i) { "\($0)" }),\(l.rawValue))"
    case .dateHeaderChanged(let r, let i): return "DH(\(encList(r) { "\($0)" }),\(encList(i) { "\($0)" }))"
    case .replaced(let o, let n, let l): return "RP(\(o),\(n),\(l.rawValue))"
    case .moved(let x): return "MV(\(encList(x) { "\($0)" }))"
    case .windowReplaced(let r, let i): return "WR(\(r),\(i))"
    }
}

func dumpFields(_ c: HistoryChanges<Int64>, _ p: HistoryMotionPlan<Int64>) -> String {
    let enter = p.enter.sorted { $0.key < $1.key }.map { k, v -> String in
        switch v {
        case .slide(let d): return "\(k):S(\(hexU64(d.bitPattern)))"
        case .rise(let d): return "\(k):R(\(hexU64(d.bitPattern)))"
        case .fade: return "\(k):F"
        }
    }
    let exit = p.exit.sorted().map { "\($0)" }
    let reshaped = p.reshaped.sorted().map { "\($0)" }
    let pol = p.policies.map { "(\(encEvent($0.event)),\($0.style.rawValue))" }
    return [
        "commonCount=\(c.commonCount)",
        "arrivals=\(encList(c.arrivals) { "\($0)" })",
        "events=\(encList(c.events, encEvent))",
        "slides=\(p.slides ? 1 : 0)",
        "resizes=\(p.resizes ? 1 : 0)",
        "follows=\(p.follows ? 1 : 0)",
        "enter=[\(enter.joined(separator: ","))]",
        "exit=[\(exit.joined(separator: ","))]",
        "reshaped=[\(reshaped.joined(separator: ","))]",
        "hiddenArrivals=\(encList(p.hiddenArrivals) { "\($0)" })",
        "policies=[\(pol.joined(separator: ","))]",
    ].joined(separator: ";")
}

let KINDS: [HistoryRowKind] = [.message, .service, .dateHeader, .separator, .placeholder, .accessory]
let DIRS: [HistoryRowDirection] = [.incoming, .outgoing, .none]
let DELS: [HistoryRowDelivery] = [.none, .sending, .sent, .failed]
let SUPS: [HistoryMotionSuppression] = [.none, .opening, .hidden, .reducedMotion, .reflow, .navigation]
let EXTR: [Double] = [0.0, -0.0, 0.5, -0.5, 0.5000000000000001, -0.5000000000000001, 40.0, -40.0, 1e100, -1e100, Double.greatestFiniteMagnitude, .nan, .infinity, -.infinity]

struct Case {
    let prev: [HistoryChangeRow<Int64>]
    let next: [HistoryChangeRow<Int64>]
    let vp: HistoryChangeViewport<Int64>
    let sup: HistoryMotionSuppression
    let engineFollows: Bool
    let animatesChanges: Bool
    let composerGap: Double
    let visAfter: Set<Int64>
    let heights: [Int64: Double]
}

func runCase(_ c: Case) -> (HistoryChanges<Int64>, HistoryMotionPlan<Int64>) {
    let ch = HistoryChangeClassifier.classify(previous: c.prev, next: c.next, viewport: c.vp)
    let ctx = HistoryMotionContext<Int64>(suppression: c.sup, engineFollows: c.engineFollows, animatesChanges: c.animatesChanges,
                                          composerGap: c.composerGap, visibleAfter: { c.visAfter.contains($0) }, height: { c.heights[$0] ?? 40.0 })
    let pl = HistoryMotionPlanner.plan(ch, viewport: c.vp, context: ctx)
    return (ch, pl)
}

func genRandomCase(_ rng: inout Rng, maxLen: Int, extreme: Bool) -> Case {
    let nPrev = rng.usizeRange(0, maxLen)
    let nNext = rng.usizeRange(0, maxLen)
    let baseId: Int64 = (extreme && rng.chancePct(15)) ? (rng.chancePct(50) ? Int64.min + 100 : Int64.max - 100) : 100
    var prev: [HistoryChangeRow<Int64>] = []
    prev.reserveCapacity(nPrev)
    for i in 0..<nPrev {
        let id = rng.chancePct(8) ? (baseId &+ rng.i64Range(0, 4)) : (baseId &- Int64(i))
        let h = (extreme && rng.chancePct(25)) ? EXTR[Int(rng.next() % UInt64(EXTR.count))] : Double(rng.i64Range(0, 200))
        let gk: Int64? = rng.chancePct(22) ? rng.i64Range(1, 12) : nil
        prev.append(HistoryChangeRow(id: id, kind: KINDS[Int(rng.next() % UInt64(KINDS.count))],
                                     direction: DIRS[Int(rng.next() % UInt64(DIRS.count))],
                                     delivery: DELS[Int(rng.next() % UInt64(DELS.count))],
                                     groupKey: gk, contentRevision: rng.i64Range(0, 3), attributeRevision: rng.i64Range(0, 3),
                                     height: h, replaces: nil))
    }
    var next: [HistoryChangeRow<Int64>] = []
    next.reserveCapacity(nNext)
    for i in 0..<nNext {
        let useOld = !prev.isEmpty && rng.chancePct(60)
        var row: HistoryChangeRow<Int64>
        if useOld {
            row = prev[Int(rng.next() % UInt64(prev.count))]
        } else {
            let k = KINDS[Int(rng.next() % UInt64(KINDS.count))]
            let d = DIRS[Int(rng.next() % UInt64(DIRS.count))]
            let dl = DELS[Int(rng.next() % UInt64(DELS.count))]
            let gk: Int64? = rng.chancePct(22) ? rng.i64Range(1, 12) : nil
            let h = (extreme && rng.chancePct(25)) ? EXTR[Int(rng.next() % UInt64(EXTR.count))] : Double(rng.i64Range(0, 200))
            row = HistoryChangeRow(id: baseId &+ (200 + Int64(i)), kind: k, direction: d, delivery: dl, groupKey: gk, height: h)
        }
        if rng.chancePct(20) {
            row.height = (extreme && rng.chancePct(30)) ? EXTR[Int(rng.next() % UInt64(EXTR.count))] : (row.height + Double(rng.i64Range(-2, 2)) * 0.5)
        }
        if rng.chancePct(15) { row.contentRevision &+= 1 }
        if rng.chancePct(15) { row.attributeRevision &+= 1 }
        if rng.chancePct(15) { row.delivery = DELS[Int(rng.next() % UInt64(DELS.count))] }
        if rng.chancePct(12) { row.groupKey = rng.chancePct(50) ? nil : rng.i64Range(1, 12) }
        if !useOld && !prev.isEmpty && rng.chancePct(20) { row.replaces = prev[Int(rng.next() % UInt64(prev.count))].id }
        next.append(row)
    }
    var vis = Set<Int64>(), visAfter = Set<Int64>(), heights = [Int64: Double]()
    var anchor: Int64? = nil
    for r in prev {
        if rng.chancePct(25) { vis.insert(r.id) }
        if rng.chancePct(30) { visAfter.insert(r.id) }
        if anchor == nil && rng.chancePct(10) { anchor = r.id }
        heights[r.id] = (extreme && rng.chancePct(20)) ? EXTR[Int(rng.next() % UInt64(EXTR.count))] : Double(rng.i64Range(10, 120))
    }
    for r in next {
        if rng.chancePct(25) { vis.insert(r.id) }
        if rng.chancePct(30) { visAfter.insert(r.id) }
        if anchor == nil && rng.chancePct(10) { anchor = r.id }
        heights[r.id] = (extreme && rng.chancePct(20)) ? EXTR[Int(rng.next() % UInt64(EXTR.count))] : Double(rng.i64Range(10, 120))
    }
    let vp = HistoryChangeViewport(visible: vis, anchor: anchor, following: rng.chancePct(50), containsNewest: rng.chancePct(70))
    let sup = SUPS[Int(rng.next() % UInt64(SUPS.count))]
    let gap = (extreme && rng.chancePct(20)) ? EXTR[Int(rng.next() % UInt64(EXTR.count))] : Double(rng.i64Range(0, 24))
    return Case(prev: prev, next: next, vp: vp, sup: sup, engineFollows: rng.chancePct(40), animatesChanges: rng.chancePct(70),
                composerGap: gap, visAfter: visAfter, heights: heights)
}

func genLargeCase(_ size: Int, _ seed: UInt64) -> Case {
    var rng = Rng(seed)
    var prev: [HistoryChangeRow<Int64>] = []
    prev.reserveCapacity(size)
    for i in 0..<size {
        var r = HistoryChangeRow<Int64>(id: Int64(size) - Int64(i), direction: .incoming, height: 40.0 + Double(i % 5) * 10.0)
        if i % 37 == 0 { r.kind = .dateHeader }
        prev.append(r)
    }
    var next: [HistoryChangeRow<Int64>] = []
    next.reserveCapacity(size + 5)
    next.append(HistoryChangeRow(id: Int64(size) + 2, direction: .incoming, height: 55.0))
    next.append(HistoryChangeRow(id: Int64(size) + 1, direction: .outgoing, delivery: .sending, height: 42.0))
    for (i, r) in prev.enumerated() {
        if i == 10 || (size > 100 && i == size / 2) { continue }
        var nr = r
        if i == 5 { nr.contentRevision += 1; nr.height += 20.0 }
        else if i == 15 { nr.height += 2.0 }
        else if i == 25 { nr.attributeRevision += 1 }
        next.append(nr)
    }
    var vis = Set<Int64>(), va = Set<Int64>(), hs = [Int64: Double]()
    for i in 0..<min(size, 20) {
        vis.insert(prev[i].id); va.insert(prev[i].id); hs[prev[i].id] = prev[i].height
    }
    va.insert(Int64(size) + 2); va.insert(Int64(size) + 1)
    hs[Int64(size) + 2] = 55.0; hs[Int64(size) + 1] = 42.0
    let vp = HistoryChangeViewport(visible: vis, anchor: nil, following: rng.chancePct(50), containsNewest: true)
    return Case(prev: prev, next: next, vp: vp, sup: .none, engineFollows: rng.chancePct(50), animatesChanges: true,
                composerGap: 12.0, visAfter: va, heights: hs)
}

func genIndexedAlbumCase(_ seed: UInt64) -> Case {
    var rng = Rng(seed)
    var prev: [HistoryChangeRow<Int64>] = (0..<36).map { HistoryChangeRow<Int64>(id: Int64(700 + $0), direction: .incoming, groupKey: Int64($0), height: 40.0) }
    for i in 0..<12 { prev.append(HistoryChangeRow<Int64>(id: Int64(100 - i), direction: .incoming, height: 40.0)) }
    var next: [HistoryChangeRow<Int64>] = (0..<72).reversed().map { HistoryChangeRow<Int64>(id: Int64(800 + $0), direction: .incoming, groupKey: Int64($0 % 36), height: 40.0) }
    for i in 0..<12 { next.append(HistoryChangeRow<Int64>(id: Int64(100 - i), direction: .incoming, height: 40.0)) }
    let vis: Set<Int64> = [100, 99, 98, 97]
    let vp = HistoryChangeViewport(visible: vis, anchor: nil, following: true, containsNewest: true)
    return Case(prev: prev, next: next, vp: vp, sup: SUPS[Int(rng.next() % UInt64(SUPS.count))], engineFollows: false, animatesChanges: true,
                composerGap: 12.0, visAfter: vis, heights: [:])
}

final class Out {
    var buf = Data()
    init() { buf.reserveCapacity(1 << 20) }
    func line(_ s: String) {
        buf.append(contentsOf: s.utf8)
        buf.append(10)
        if buf.count >= (1 << 19) { flush() }
    }
    func flush() {
        if !buf.isEmpty { FileHandle.standardOutput.write(buf); buf.removeAll(keepingCapacity: true) }
    }
}

func encRow(_ r: HistoryChangeRow<Int64>) -> String {
    let k = KINDS.firstIndex(of: r.kind)!
    let d = DIRS.firstIndex(of: r.direction)!
    let dl = DELS.firstIndex(of: r.delivery)!
    let gk = r.groupKey.map { "\($0)" } ?? "_"
    let rep = r.replaces.map { "\($0)" } ?? "_"
    return "\(r.id),\(k),\(d),\(dl),\(gk),\(r.contentRevision),\(r.attributeRevision),\(hexU64(r.height.bitPattern)),\(rep)"
}

func emitScenario(_ name: String, _ c: Case, _ out: Out) {
    let (ch, pl) = runCase(c)
    let pStr = c.prev.map(encRow).joined(separator: " ")
    let nStr = c.next.map(encRow).joined(separator: " ")
    let vStr = c.vp.visible.sorted().map { "\($0)" }.joined(separator: ",")
    let aStr = c.vp.anchor.map { "\($0)" } ?? "_"
    let vaStr = c.visAfter.sorted().map { "\($0)" }.joined(separator: ",")
    let hStr = c.heights.sorted { $0.key < $1.key }.map { "\($0.key):\(hexU64($0.value.bitPattern))" }.joined(separator: ",")
    let supIdx = SUPS.firstIndex(of: c.sup)!
    out.line("INP \(name)|\(pStr)|\(nStr)|\(vStr)|\(aStr)|\(c.vp.following ? 1 : 0)|\(c.vp.containsNewest ? 1 : 0)|\(supIdx)|\(c.engineFollows ? 1 : 0)|\(c.animatesChanges ? 1 : 0)|\(hexU64(c.composerGap.bitPattern))|\(vaStr)|\(hStr)")
    out.line("EXP \(name) \(dumpFields(ch, pl))")
}

func runScenarios(_ out: Out) {
    func inc(_ id: Int64, h: Double = 40, g: Int64? = nil, c: Int64 = 0, a: Int64 = 0) -> HistoryChangeRow<Int64> {
        HistoryChangeRow(id: id, kind: .message, direction: .incoming, delivery: .none, groupKey: g, contentRevision: c, attributeRevision: a, height: h)
    }
    func outg(_ id: Int64, _ dl: HistoryRowDelivery = .sent, h: Double = 40, rep: Int64? = nil) -> HistoryChangeRow<Int64> {
        HistoryChangeRow(id: id, kind: .message, direction: .outgoing, delivery: dl, height: h, replaces: rep)
    }
    func srv(_ id: Int64, h: Double = 30) -> HistoryChangeRow<Int64> { HistoryChangeRow(id: id, kind: .service, height: h) }
    func dh(_ id: Int64) -> HistoryChangeRow<Int64> { HistoryChangeRow(id: id, kind: .dateHeader, height: 30) }
    func sep(_ id: Int64) -> HistoryChangeRow<Int64> { HistoryChangeRow(id: id, kind: .separator, height: 30) }
    func ph(_ id: Int64, h: Double = 40) -> HistoryChangeRow<Int64> { HistoryChangeRow(id: id, kind: .placeholder, direction: .incoming, height: h) }
    func acc(_ id: Int64, h: Double = 40) -> HistoryChangeRow<Int64> { HistoryChangeRow(id: id, kind: .accessory, height: h) }
    func hist(_ newest: Int64, _ count: Int) -> [HistoryChangeRow<Int64>] { (0..<count).map { inc(newest - Int64($0)) } }

    let base = hist(100, 12)
    let defVis: Set<Int64> = [100, 99, 98, 97]
    func addCls(_ name: String, _ prev: [HistoryChangeRow<Int64>], _ next: [HistoryChangeRow<Int64>], vis: Set<Int64> = defVis, anc: Int64? = nil, fol: Bool = true, cn: Bool = true) {
        let vp = HistoryChangeViewport(visible: vis, anchor: anc, following: fol, containsNewest: cn)
        emitScenario("cls_\(name)", Case(prev: prev, next: next, vp: vp, sup: .none, engineFollows: false, animatesChanges: true, composerGap: 12, visAfter: vis, heights: [:]), out)
    }

    addCls("01", base, [inc(101)] + base)
    addCls("02", base, [inc(102), inc(101)] + base)
    addCls("03", base, [outg(5001, .sending)] + base)
    addCls("04", base, [outg(101)] + base)
    addCls("05", [outg(5001, .sending)] + base, [outg(5001, .sent)] + base)
    addCls("06", [outg(5001, .sending)] + base, [outg(5001, .failed)] + base)
    addCls("07", [outg(5001, .sending)] + base, [outg(101, .sent, rep: 5001)] + base)
    addCls("08", [outg(5001, .sending, h: 40)] + base, [outg(101, .sent, h: 60, rep: 5001)] + base)
    addCls("09", base, [inc(102), outg(5001, .sending)] + base)
    addCls("10", [outg(5001, .sending)] + base, [inc(102), outg(101, .sent, rep: 5001)] + base)
    addCls("11", base, [inc(101)] + base.filter { $0.id != 98 })
    addCls("12", base, base.filter { $0.id != 92 })
    addCls("13", base, base.filter { $0.id != 100 }, vis: [97, 96, 95])
    addCls("14", base, [inc(101)] + base + hist(88, 3))
    addCls("15", base, hist(103, 3) + base, cn: false)
    addCls("16", base, Array(base[0..<2]) + [inc(1099)] + Array(base[2...]))
    addCls("17", base, Array(base[0..<8]) + [inc(1093)] + Array(base[8...]))
    addCls("18", base, [inc(100, h: 80, c: 1)] + Array(base[1...]))
    addCls("19", base, [inc(100, h: 70)] + Array(base[1...]))
    addCls("20", base, [inc(100, a: 3)] + Array(base[1...]))
    addCls("21", base, Array(base[0..<9]) + [inc(91, a: 9)] + Array(base[10...]))
    addCls("22", [ph(9001)] + base, [inc(101)] + base)
    addCls("23", [ph(9001, h: 40)] + base, [inc(101, h: 52)] + base, vis: [9001, 100, 99, 98])
    addCls("24", [dh(-1)] + base, [inc(101), dh(-2), dh(-1)] + base)
    addCls("25", [inc(101), dh(-1)] + base, [inc(101), dh(-2)] + base, vis: [101, -1, 100])
    addCls("26", [acc(-10), acc(-11)] + base, [acc(-10), acc(-11), inc(101)] + base)
    addCls("27", base, [sep(-5)] + base)
    addCls("28", base, [inc(102), outg(101, .sending), sep(-5)] + base)
    addCls("29", [srv(100)] + Array(base[1...]), [inc(101), srv(100)] + Array(base[1...]))
    addCls("30", [inc(7000, h: 200, g: 7)] + base, [inc(7002, h: 100, g: 7), inc(7001, h: 100, g: 7)] + base, vis: [7000, 100, 99])
    addCls("31", [inc(710, g: 7), ph(900), inc(810, g: 8), inc(712, g: 7), inc(812, g: 8)] + base,
           [inc(811, g: 8), inc(713, g: 7), inc(714, g: 7), inc(815, g: 8), inc(816, g: 8)] + base)
    addCls("32", [ph(900), inc(710, g: 7), inc(711, g: 7), inc(810, g: 8)] + base, [inc(712, g: 7), inc(811, g: 8)] + base)
    var p33: [HistoryChangeRow<Int64>] = (0..<36).map { inc(700 + Int64($0), g: Int64($0)) }; p33.append(contentsOf: base)
    var n33: [HistoryChangeRow<Int64>] = (0..<72).reversed().map { inc(800 + Int64($0), g: Int64($0 % 36)) }; n33.append(contentsOf: base)
    addCls("33", p33, n33)
    var p34: [HistoryChangeRow<Int64>] = (0..<8).map { inc(700 + Int64($0), g: Int64($0)) }
    p34.append(contentsOf: [ph(900), inc(708, g: 8), inc(709, g: 9)]); p34.append(contentsOf: base)
    var n34: [HistoryChangeRow<Int64>] = [inc(880, g: 8), inc(881, g: 8)]
    for i in 0..<64 { n34.append(inc(800 + Int64(i), g: Int64(i / 8))) }; n34.append(contentsOf: base)
    addCls("34", p34, n34)
    addCls("35", [inc(7000, h: 200, g: 7)] + base, [inc(7000, h: 300, g: 7, c: 1)] + base, vis: [7000, 100, 99])
    addCls("36", [outg(101), inc(102)] + base, [inc(102), outg(101)] + base, vis: [101, 102, 100])
    addCls("37", [inc(101), sep(-5)] + base, [inc(101)] + base, vis: [101, -5, 100])
    addCls("38", base, hist(500, 10))
    addCls("39", [], base)
    addCls("40", base, base)
    let accs: [HistoryChangeRow<Int64>] = (0..<6).map { acc(100 - Int64($0)) }
    addCls("41", accs, [acc(101)] + accs + [acc(10)], vis: [100, 99])
    addCls("edge_priority", [inc(4), outg(3, .sending), outg(2, .sending), inc(1)],
           [outg(5, .sent, rep: 3), outg(3, .sent, rep: 2), outg(6, .failed, rep: 2), inc(1)], vis: [4, 3])
    addCls("edge_dup", [inc(2), inc(2, h: 50), inc(1)], [inc(2, h: 50), inc(2), inc(1)], vis: [2])
    addCls("edge_anchor", base, [inc(100, a: 1)] + Array(base[1..<9]) + [inc(91, a: 1)] + Array(base[10...]), vis: [], anc: 95, fol: false)

    func addPlan(_ name: String, _ prev: [HistoryChangeRow<Int64>], _ next: [HistoryChangeRow<Int64>],
                 vis: Set<Int64> = defVis, va: Set<Int64> = defVis, fol: Bool = true, cn: Bool = true,
                 ef: Bool = false, sup: HistoryMotionSuppression = .none, anim: Bool = true) {
        let vp = HistoryChangeViewport(visible: vis, anchor: nil, following: fol, containsNewest: cn)
        emitScenario("plan_\(name)", Case(prev: prev, next: next, vp: vp, sup: sup, engineFollows: ef, animatesChanges: anim, composerGap: 12, visAfter: va, heights: [:]), out)
    }
    addPlan("01", base, [inc(100, a: 4)] + Array(base[1...]))
    addPlan("02", base, base.filter { $0.id != 92 })
    addPlan("03", base, Array(base[0..<9]) + [inc(91, h: 90, c: 2)] + Array(base[10...]))
    addPlan("04", base, base + hist(88, 20))
    addPlan("05", base, hist(110, 10) + base, fol: false, cn: false)
    addPlan("06", base, base.filter { $0.id != 98 }, va: [100, 99, 97, 96])
    addPlan("07", base, [inc(100, h: 90, c: 1)] + Array(base[1...]))
    addPlan("08", base, [inc(100, h: 90, c: 1)] + Array(base[1...]), anim: false)
    addPlan("09", base, base.filter { $0.id != 98 }, anim: false)
    addPlan("10", base, [inc(101)] + base, va: [101, 100, 99], anim: false)
    addPlan("11", base, [inc(101), sep(-5)] + base, va: [101, -5, 100])
    addPlan("12", base, [inc(101)] + base, va: [50, 49], sup: .navigation)
    addPlan("13", base, [inc(101)] + base, va: [101, 100], sup: .opening)
    addPlan("14", base, [inc(101)] + base, va: [101, 100], sup: .hidden)
    addPlan("15", base, [inc(102), outg(5001, .sending)] + base, va: [102, 5001, 100], ef: true)
    addPlan("16", base, [inc(102), outg(5001, .sending)] + base, va: [102, 5001, 100])
    addPlan("17", base, [inc(101)] + base.filter { $0.id != 98 }, va: [101, 100, 99, 97], ef: true)
    addPlan("18", base, [inc(101)] + base + hist(88, 10), va: [101, 100, 99], ef: true)
    addPlan("19", [outg(5001, .sending)] + base, [outg(101, .sent, rep: 5001)] + base, vis: [5001, 100, 99], va: [101, 100, 99])
    addPlan("20", [ph(9001)] + base, [inc(101)] + base, vis: [9001, 100, 99], va: [101, 100, 99])
    addPlan("21", [inc(7000, h: 200, g: 7)] + base, [inc(7002, h: 100, g: 7), inc(7001, h: 100, g: 7)] + base, vis: [7000, 100], va: [7002, 7001, 100])
}

let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : "random"
let out = Out()
switch mode {
case "scenarios":
    runScenarios(out)
case "random":
    let firstSeed = UInt64(args[2])!, numSeeds = UInt64(args[3])!, steps = Int(args[4])!, maxLen = Int(args[5])!
    let extreme = args.count > 6 && args[6] == "1"
    for seed in firstSeed..<(firstSeed + numSeeds) {
        var rng = Rng(seed)
        for step in 0..<steps {
            let c = genRandomCase(&rng, maxLen: maxLen, extreme: extreme)
            let (ch, pl) = runCase(c)
            var h = Hasher128()
            h.result(ch, pl)
            out.line("\(seed) \(step) \(hexU64(h.h1))\(hexU64(h.h2))")
        }
    }
case "dump_random":
    let seed = UInt64(args[2])!, targetStep = Int(args[3])!, maxLen = Int(args[4])!
    let extreme = args.count > 5 && args[5] == "1"
    var rng = Rng(seed)
    for step in 0...targetStep {
        let c = genRandomCase(&rng, maxLen: maxLen, extreme: extreme)
        if step == targetStep {
            let (ch, pl) = runCase(c)
            out.line(dumpFields(ch, pl))
        }
    }
case "large":
    for (idx, size) in [0, 1, 200, 1_000, 10_000, 50_000, 100_000].enumerated() {
        let c = genLargeCase(size, 7000 + UInt64(idx))
        let (ch, pl) = runCase(c)
        out.line("large_\(size) \(dumpFields(ch, pl))")
    }
    for seed: UInt64 in 1...10 {
        let c = genIndexedAlbumCase(seed)
        let (ch, pl) = runCase(c)
        out.line("album_\(seed) \(dumpFields(ch, pl))")
    }
default:
    fputs("unknown mode \(mode)\n", stderr)
    exit(1)
}
out.flush()
'''


def build_both(tmp: Path):
    swift_files = sorted(str(p) for p in SWIFT_SRC.glob("*.swift"))
    driver_swift = tmp / "main.swift"
    driver_swift.write_text(SWIFT_DRIVER)
    swift_bin = tmp / "swift_diff"
    subprocess.run(
        [
            "swiftc",
            "-O",
            "-j",
            "6",
            "-module-name",
            "ChatHistoryChanges",
            "-emit-library",
            "-emit-module",
            "-emit-module-path",
            str(tmp / "ChatHistoryChanges.swiftmodule"),
            "-o",
            str(tmp / "libChatHistoryChanges.dylib"),
            *swift_files,
        ],
        check=True,
    )
    subprocess.run(
        [
            "swiftc",
            "-O",
            "-j",
            "6",
            "-I",
            str(tmp),
            "-L",
            str(tmp),
            "-lChatHistoryChanges",
            "-Xlinker",
            "-rpath",
            "-Xlinker",
            str(tmp),
            "-o",
            str(swift_bin),
            str(driver_swift),
        ],
        check=True,
    )
    env = dict(os.environ)
    env["RUSTFLAGS"] = "-C overflow-checks=on"
    target_dir = Path(env.get("CARGO_TARGET_DIR", str(RUST_WS / "target")))
    subprocess.run(
        [
            "cargo",
            "build",
            "--release",
            "--manifest-path",
            str(RUST_WS / "Cargo.toml"),
            "-p",
            "telegram-chat-changes",
            "--example",
            "changes_diff",
            "-j",
            "6",
        ],
        env=env,
        check=True,
    )
    rust_bin = target_dir / "release" / "examples" / "changes_diff"
    return swift_bin, rust_bin


def print_field_diff(seed, step, swift_dump: str, rust_dump: str):
    sf = swift_dump.strip().split(";")
    rf = rust_dump.strip().split(";")
    for a, b in zip(sf, rf):
        if a != b:
            field = a.split("=", 1)[0]
            sv = a.split("=", 1)[1] if "=" in a else a
            rv = b.split("=", 1)[1] if "=" in b else b
            print(f"DIFFERENCE seed={seed} step={step} field={field}")
            print(f"  Swift: {sv}")
            print(f"  Rust:  {rv}")
            sys.exit(1)
    print(f"DIFFERENCE seed={seed} step={step} field=<all>")
    print(f"  Swift: {swift_dump.strip()}")
    print(f"  Rust:  {rust_dump.strip()}")
    sys.exit(1)


def compare_scenarios(swift_bin: Path, rust_bin: Path) -> int:
    raw = subprocess.check_output([str(swift_bin), "scenarios"], text=True).splitlines()
    inputs = []
    expected = []
    for line in raw:
        if line.startswith("INP "):
            inputs.append(line[4:])
        elif line.startswith("EXP "):
            expected.append(line[4:])
    rust_out = subprocess.check_output([str(rust_bin), "replay"], input="\n".join(inputs) + "\n", text=True).splitlines()
    if len(expected) != len(rust_out):
        print(f"DIFFERENCE scenarios line count Swift={len(expected)} Rust={len(rust_out)}")
        sys.exit(1)
    for i, (sl, rl) in enumerate(zip(expected, rust_out)):
        if sl != rl:
            name, sv = sl.split(" ", 1)
            _, rv = rl.split(" ", 1)
            print_field_diff(name, i, sv, rv)
    return len(expected)


def compare_large(swift_bin: Path, rust_bin: Path) -> int:
    s_out = subprocess.check_output([str(swift_bin), "large"], text=True).splitlines()
    r_out = subprocess.check_output([str(rust_bin), "large"], text=True).splitlines()
    if len(s_out) != len(r_out):
        print(f"DIFFERENCE large line count Swift={len(s_out)} Rust={len(r_out)}")
        sys.exit(1)
    for i, (sl, rl) in enumerate(zip(s_out, r_out)):
        if sl != rl:
            name, sv = sl.split(" ", 1)
            _, rv = rl.split(" ", 1)
            print_field_diff(name, i, sv, rv)
    return len(s_out)


def compare_stream(swift_bin: Path, rust_bin: Path, first_seed: int, num_seeds: int, steps: int, max_len: int, extreme: int) -> int:
    args = ["random", str(first_seed), str(num_seeds), str(steps), str(max_len), str(extreme)]
    sp = subprocess.Popen([str(swift_bin), *args], stdout=subprocess.PIPE, text=True, bufsize=1 << 18)
    rp = subprocess.Popen([str(rust_bin), *args], stdout=subprocess.PIPE, text=True, bufsize=1 << 18)
    count = 0
    assert sp.stdout is not None and rp.stdout is not None
    for sl, rl in zip(sp.stdout, rp.stdout):
        if sl != rl:
            sp.kill()
            rp.kill()
            parts = sl.strip().split(" ")
            seed, step = parts[0], parts[1]
            s_dump = subprocess.check_output([str(swift_bin), "dump_random", seed, step, str(max_len), str(extreme)], text=True)
            r_dump = subprocess.check_output([str(rust_bin), "dump_random", seed, step, str(max_len), str(extreme)], text=True)
            print_field_diff(seed, step, s_dump, r_dump)
        count += 1
    s_rest = sp.stdout.read()
    r_rest = rp.stdout.read()
    sc = sp.wait()
    rc = rp.wait()
    if sc != 0 or rc != 0 or s_rest or r_rest:
        print(f"DIFFERENCE stream exit Swift={sc} Rust={rc}")
        sys.exit(1)
    return count


def main():
    record_path = None
    if len(sys.argv) >= 3 and sys.argv[1] == "--record":
        record_path = Path(sys.argv[2])
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        swift_bin, rust_bin = build_both(tmp)
        if record_path is not None:
            lines = []
            lines.append("MODE random 1 20 500 24 0")
            lines.extend(subprocess.check_output([str(swift_bin), "random", "1", "20", "500", "24", "0"], text=True).splitlines())
            lines.append("MODE random 1001 10 200 24 1")
            lines.extend(subprocess.check_output([str(swift_bin), "random", "1001", "10", "200", "24", "1"], text=True).splitlines())
            record_path.write_text("\n".join(lines) + "\n")
            print(f"Recorded {len(lines)} lines ({record_path.stat().st_size} bytes) to {record_path}")
            return
        total = 0
        total += compare_scenarios(swift_bin, rust_bin)
        total += compare_large(swift_bin, rust_bin)
        total += compare_stream(swift_bin, rust_bin, 1, 100, 10_000, 24, 0)
        total += compare_stream(swift_bin, rust_bin, 1001, 10, 10_000, 24, 1)
        total += compare_stream(swift_bin, rust_bin, 2001, 20, 2_000, 96, 1)
        print(f"PASS chat-changes: {total} steps compared (all scenarios, 0..100,000 rows, extreme floats, 1.14M random), 0 differences")


if __name__ == "__main__":
    main()
