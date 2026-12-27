#!/usr/bin/env python3
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
RUST_WS = Path(__file__).resolve().parent.parent
SWIFT_SRC = ROOT / "packages" / "ChatHistoryPosition" / "Sources" / "ChatHistoryPosition"
SWIFT_SUPPORT = ROOT / "packages" / "ChatHistoryPosition" / "Tests" / "ChatHistoryPositionTests" / "Support"

SWIFT_DRIVER = r'''
import Foundation
@testable import ChatHistoryPosition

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

    mutating func optHit(_ h: RowHit?) {
        guard let r = h else { u8(0); return }
        u8(1); i64(r.key.raw); u64(UInt64(r.index)); i64(r.topPx); i64(r.heightPx); u8(r.flags.rawValue); i64(r.order.major); i64(Int64(r.order.minor))
    }
    mutating func curve(_ c: MotionCurve) {
        switch c {
        case .easeOut(let d): u8(1); f64(d)
        case .bezier(let x1, let y1, let x2, let y2, let d): u8(2); f64(x1); f64(y1); f64(x2); f64(y2); f64(d)
        case .spring(let m, let s, let d, let dur, let del): u8(3); f64(m); f64(s); f64(d); f64(dur); f64(del)
        }
    }
    mutating func anchor(_ a: Anchor) { i64(a.key.raw); i64(a.pointPx); u8(a.line.rawValue); i64(a.distancePx) }
    mutating func screenAnchor(_ a: ScreenAnchor) { i64(a.key.raw); u64(UInt64(a.index)); i64(a.pointPx); i64(a.screenYPx) }
    mutating func placement(_ p: Placement) {
        switch p {
        case .newestEdge: u8(1)
        case .oldestEdge: u8(2)
        case .top(let k, let g): u8(3); i64(k.raw); i64(g)
        case .bottom(let k, let g): u8(4); i64(k.raw); i64(g)
        case .center(let k): u8(5); i64(k.raw)
        case .rect(let k, let r): u8(6); i64(k.raw); i64(r.minPx); i64(r.maxPx)
        case .minimalVisible(let k): u8(7); i64(k.raw)
        case .keep(let k): u8(8); i64(k.raw)
        }
    }
    mutating func timerKind(_ k: TimerKind) {
        switch k {
        case .highlightEnd(let id): u8(1); u64(id.raw)
        case .highlightFadeEnd(let id): u8(2); u64(id.raw)
        case .showProgress(let id): u8(3); u64(id.raw)
        case .inputIdle(let s): u8(4); u64(s)
        }
    }
    mutating func mode(_ m: ModeSummary) {
        u8(m.kind.rawValue)
        if let a = m.anchor { u8(1); anchor(a) } else { u8(0) }
        if let h = m.hold { u8(1); u8(h.rawValue) } else { u8(0) }
        if let p = m.pin { u8(1); i64(p.revealedTrailingPx) } else { u8(0) }
        if let id = m.navigating { u8(1); u64(id.raw) } else { u8(0) }
        if let pl = m.navigationPlacement { u8(1); placement(pl) } else { u8(0) }
        bool(m.awaitingWindow)
        if let t = m.tracking { u8(1); u8(t.rawValue) } else { u8(0) }
        i64(m.bottomSlackPx)
    }
    mutating func lines(_ l: Lines) { i64(l.viewportPx); i64(l.topPx); i64(l.bottomPx); i64(l.restGapPx); i64(l.topClearancePx); i64(l.scale.factor) }
    mutating func decision(_ d: Decision, _ e: PositionEngine) {
        u64(d.sequence); i64(d.offsetPx)
        switch d.anchor {
        case .none: u8(0)
        case .edge(let p): u8(1); i64(p.revealedTrailingPx)
        case .point(let sa): u8(2); screenAnchor(sa)
        }
        switch d.motion {
        case .instant: u8(0)
        case .animated(let c): u8(1); curve(c)
        }
        switch d.navigation {
        case .none: u8(0)
        case .start(let s): u8(1); u64(s.id.raw); i64(s.targetOffsetPx); u8(s.style.rawValue); curve(s.curve); bool(s.towardNewestEdge)
        case .retarget(let r): u8(2); u64(r.id.raw); i64(r.targetOffsetPx); f64(r.minimumRemaining); bool(r.towardNewestEdge)
        case .cancel(let id): u8(3); u64(id.raw)
        }
        u64(UInt64(d.ended.count))
        for x in d.ended { u64(x.id.raw); bool(x.landed); u8(x.reason.rawValue) }
        u64(UInt64(d.highlights.count))
        for c in d.highlights {
            switch c {
            case .start(let s): u8(1); i64(s.key.raw); u64(s.id.raw); f64(s.startedAt.seconds); u8(s.request.kind.rawValue); u64(s.request.payload); f64(s.duration)
            case .moved(let f, let t, let id): u8(2); i64(f.raw); i64(t.raw); u64(id.raw)
            case .fadeOut(let k, let id, let f, let dur): u8(3); i64(k.raw); u64(id.raw); f64(f.seconds); f64(dur)
            case .clear(let k, let id): u8(4); i64(k.raw); u64(id.raw)
            }
        }
        u64(UInt64(d.timers.count))
        for t in d.timers { timerKind(t.kind); f64(t.at.seconds) }
        u64(UInt64(d.cancelledTimers.count))
        for t in d.cancelledTimers { timerKind(t) }
        u64(UInt64(d.requests.count))
        for r in d.requests {
            switch r {
            case .loadPage(let dir): u8(1); u8(dir.rawValue)
            case .loadWindow(let target, let id):
                u8(2)
                switch target {
                case .around(let hr): u8(1); u64(hr.raw)
                case .newest: u8(2)
                case .oldest: u8(3)
                }
                u64(id.raw)
            case .cancelWindow(let id): u8(3); u64(id.raw)
            case .progress(let id, let v): u8(4); u64(id.raw); bool(v)
            case .toast(let t): u8(5); u8(t.rawValue)
            case .flight(let k, let a): u8(6); i64(k.raw); bool(a)
            }
        }
        mode(d.mode); i64(d.bottomSlackPx); bool(d.changesGeometry)
        u64(UInt64(d.appliedIntents.count))
        for id in d.appliedIntents { u64(id.raw) }
        if let r = d.holdRelease { u8(1); u8(r.rawValue) } else { u8(0) }
        if let r = d.instantReason { u8(1); u8(r.rawValue) } else { u8(0) }
        if let pf = d.pinFollow { u8(1); i64(pf.fromOffsetPx); screenAnchor(pf.held); curve(pf.curve) } else { u8(0) }
        mode(e.summary); i64(e.offsetPx); u64(UInt64(e.rowCount)); lines(e.lines)
    }
}

func hexU64(_ v: UInt64) -> String {
    let digits: [UInt8] = Array("0123456789abcdef".utf8)
    var buf = [UInt8](repeating: 48, count: 16)
    var x = v
    for i in stride(from: 15, through: 0, by: -1) { buf[i] = digits[Int(x & 0xf)]; x >>= 4 }
    return String(decoding: buf, as: UTF8.self)
}
func hexF64(_ v: Double) -> String { hexU64(v.bitPattern) }
func b01(_ b: Bool) -> String { b ? "1" : "0" }
func encOpt<T>(_ v: T?, _ f: (T) -> String) -> String { v.map(f) ?? "_" }
func encList<T>(_ xs: [T], _ f: (T) -> String) -> String { "[" + xs.map(f).joined(separator: ",") + "]" }
func encLines(_ l: Lines) -> String { "L(\(l.viewportPx),\(l.topPx),\(l.bottomPx),\(l.restGapPx),\(l.topClearancePx),\(l.scale.factor))" }
func encCurve(_ c: MotionCurve) -> String {
    switch c {
    case .easeOut(let d): return "EO(\(hexF64(d)))"
    case .bezier(let x1, let y1, let x2, let y2, let d): return "BZ(\(hexF64(x1)),\(hexF64(y1)),\(hexF64(x2)),\(hexF64(y2)),\(hexF64(d)))"
    case .spring(let m, let s, let d, let dur, let del): return "SP(\(hexF64(m)),\(hexF64(s)),\(hexF64(d)),\(hexF64(dur)),\(hexF64(del)))"
    }
}
func encConfig(_ c: PositionConfiguration) -> String {
    "CFG(\(encCurve(c.navigationCurve)),\(encCurve(c.rowCurve)),\(encCurve(c.settleCurve)),\(c.motion.rawValue),\(hexF64(c.resumeMinimum)),\(hexF64(c.highlightDuration)),\(hexF64(c.supersedeFade)),\(hexF64(c.interruptedVisiblePoints)),\(c.pageAheadViewports),\(hexF64(c.progressDelay)),\(c.anchorScanLimit),\(b01(c.recordsFirstKey)))"
}
func encRowSpec(_ r: RowSpec) -> String { "RS(\(r.key.raw),\(r.heightPx),\(r.flags.rawValue),\(r.order.major),\(r.order.minor),\(b01(r.isArrival)))" }
func encRowHit(_ r: RowHit) -> String { "RH(\(r.key.raw),\(r.index),\(r.topPx),\(r.heightPx),\(r.flags.rawValue),\(r.order.major),\(r.order.minor))" }
func encAnchor(_ a: Anchor) -> String { "A(\(a.key.raw),\(a.pointPx),\(a.line.rawValue),\(a.distancePx))" }
func encSA(_ a: ScreenAnchor) -> String { "SA(\(a.key.raw),\(a.index),\(a.pointPx),\(a.screenYPx))" }
func encPP(_ p: PresentedPoint) -> String { "PP(\(p.key.raw),\(p.pointPx),\(p.screenYPx))" }
func encFR(_ r: FocusRect) -> String { "FR(\(r.minPx),\(r.maxPx))" }
func encHR(_ h: HighlightRequest) -> String { "HR(\(h.kind.rawValue),\(h.payload))" }
func encWE(_ w: WindowEdges) -> String { "WE(\(b01(w.containsOldest)),\(b01(w.containsNewest)))" }
func encIP(_ p: InsertPoint) -> String {
    switch p {
    case .start: return "IP_S"; case .end: return "IP_E"; case .index(let i): return "IP_I(\(i))"
    case .after(let k): return "IP_A(\(k.raw))"; case .before(let k): return "IP_B(\(k.raw))"
    }
}
func encCL(_ l: ChangeLocation) -> String {
    switch l {
    case .end: return "CL_E"; case .start: return "CL_S"; case .at(let y): return "CL_A(\(y))"; case .whole: return "CL_W"; case .reflow: return "CL_R"
    }
}
func encOp(_ op: RowOp) -> String {
    switch op {
    case .insert(let s, let p): return "OP_INS(\(encList(s, encRowSpec)),\(encIP(p)))"
    case .delete(let ks): return "OP_DEL(\(encList(ks) { "\($0.raw)" }))"
    case .update(let k, let h, let l, let u): return "OP_UPD(\(k.raw),\(h),\(encCL(l)),\(b01(u)))"
    case .rename(let k, let nk): return "OP_REN(\(k.raw),\(nk.raw))"
    case .regroup(let ks, let s, let l): return "OP_REG(\(encList(ks) { "\($0.raw)" }),\(encRowSpec(s)),\(encCL(l)))"
    case .replaceWindow(let s): return "OP_REP(\(encList(s, encRowSpec)))"
    case .setFlags(let k, let f): return "OP_FLG(\(k.raw),\(f.rawValue))"
    case .move(let k, let p, let o): return "OP_MOV(\(k.raw),\(encIP(p)),\(encOpt(o) { "HO(\($0.major),\($0.minor))" }))"
    }
}
func encOpenPlace(_ p: OpeningPlacement) -> String {
    switch p {
    case .newest: return "OP_NEW"; case .unread(let d): return "OP_UNR(\(d.raw))"
    case .saved(let k, let d, let o): return "OP_SAV(\(k.raw),\(d),\(o.major),\(o.minor))"
    case .focus(let k, let r): return "OP_FOC(\(k.raw),\(encOpt(r, encFR)))"
    case .anchorOnly(let k): return "OP_ANC(\(k.raw))"; case .oldest: return "OP_OLD"
    }
}
func encIntent(_ i: Intent) -> String {
    let k: String
    switch i.kind {
    case .open(let o): k = "K_OPEN(\(encOpenPlace(o.placement)),\(encOpt(o.highlight, encHR)))"
    case .jump(let j):
        let jt: String = switch j.target { case .loaded(let x): "JT_L(\(x.raw))"; case .unloaded(let r): "JT_U(\(r.raw))" }
        let jp: String = switch j.placement { case .center: "JP_C"; case .top(let g): "JP_T(\(g))"; case .minimalVisible: "JP_M" }
        k = "K_JUMP(\(jt),\(jp),\(encOpt(j.rect, encFR)),\(b01(j.animated)),\(encOpt(j.highlight, encHR)),\(b01(j.skipsWhenFullyVisible)))"
    case .goDown: k = "K_GD"
    case .toNewest(let tn): k = "K_TN(\(b01(tn.animated)),\(tn.reason.rawValue))"
    case .toOldest(let a): k = "K_TO(\(b01(a)))"
    case .keepInPlace(let key): k = "K_KIP(\(key.raw))"
    case .reveal(let key, let a): k = "K_REV(\(key.raw),\(b01(a)))"
    case .promptHold(let key, let g): k = "K_PH(\(key.raw),\(g))"
    case .ownSend(let key): k = "K_OS(\(key.raw))"
    case .reselect: k = "K_RES"
    }
    return "I(\(i.id.raw),\(k))"
}
func encRes(_ r: TargetResolution) -> String {
    switch r {
    case .found(let id, let k, let rect): return "TR_F(\(id.raw),\(k.raw),\(encOpt(rect, encFR)))"
    case .quoteMissing(let id, let k): return "TR_Q(\(id.raw),\(k.raw))"
    case .missing(let id): return "TR_M(\(id.raw))"
    }
}
func encTx(_ t: PositionTransaction) -> String {
    let a: String = switch t.animation { case .structural: "TA_S"; case .instant: "TA_I"; case .curve(let c): "TA_C(\(encCurve(c)))" }
    return "TX(\(encList(t.ops, encOp)),\(encOpt(t.window, encWE)),\(encOpt(t.lines, encLines)),\(encOpt(t.linesCurve, encCurve)),\(encList(t.intents, encIntent)),\(encList(t.resolutions, encRes)),\(a),\(t.cause.rawValue))"
}
func encSnap(_ s: Snapshot) -> String { "S(\(hexF64(s.time.seconds)),\(s.modelOffsetPx),\(s.presentedOffsetPx),\(encOpt(s.top, encPP)),\(b01(s.isVisible)))" }
func encTK(_ k: TimerKind) -> String {
    switch k {
    case .highlightEnd(let id): return "TK_HE(\(id.raw))"; case .highlightFadeEnd(let id): return "TK_HF(\(id.raw))"
    case .showProgress(let id): return "TK_SP(\(id.raw))"; case .inputIdle(let s): return "TK_II(\(s))"
    }
}
func encTRQ(_ t: TimerRequest) -> String { "TRQ(\(encTK(t.kind)),\(hexF64(t.at.seconds)))" }
func encEvent(_ e: PositionEvent) -> String {
    switch e {
    case .inputBegan(let k): return "EV_IB(\(k.rawValue))"
    case .inputStep(let k, let s): return "EV_IS(\(k.rawValue),\(hexF64(s)))"
    case .inputEnded(let k): return "EV_IE(\(k.rawValue))"
    case .frame: return "EV_FR"
    case .navigationMotionEnded(let id): return "EV_NE(\(id.raw))"
    case .timer(let r): return "EV_TM(\(encTRQ(r)))"
    case .visibility(let v): return "EV_VS(\(b01(v)))"
    case .pageFailed(let d): return "EV_PF(\(d.rawValue))"
    case .motionPolicy(let p): return "EV_MP(\(p.rawValue))"
    }
}
func encPlacement(_ p: Placement) -> String {
    switch p {
    case .newestEdge: return "PL_NE"; case .oldestEdge: return "PL_OE"
    case .top(let k, let g): return "PL_T(\(k.raw),\(g))"; case .bottom(let k, let g): return "PL_B(\(k.raw),\(g))"
    case .center(let k): return "PL_C(\(k.raw))"; case .rect(let k, let r): return "PL_R(\(k.raw),\(encFR(r)))"
    case .minimalVisible(let k): return "PL_M(\(k.raw))"; case .keep(let k): return "PL_K(\(k.raw))"
    }
}
func encMode(_ m: ModeSummary) -> String {
    "MS(\(m.kind.rawValue),\(encOpt(m.anchor, encAnchor)),\(encOpt(m.hold) { "\($0.rawValue)" }),\(encOpt(m.pin) { "\($0.revealedTrailingPx)" }),\(encOpt(m.navigating) { "\($0.raw)" }),\(encOpt(m.navigationPlacement, encPlacement)),\(b01(m.awaitingWindow)),\(encOpt(m.tracking) { "\($0.rawValue)" }),\(m.bottomSlackPx))"
}
func encDecision(_ d: Decision, _ e: PositionEngine) -> String {
    let anc: String = switch d.anchor { case .none: "DA_N"; case .edge(let p): "DA_E(\(p.revealedTrailingPx))"; case .point(let sa): "DA_P(\(encSA(sa)))" }
    let mot: String = switch d.motion { case .instant: "M_I"; case .animated(let c): "M_A(\(encCurve(c)))" }
    let nav: String = switch d.navigation {
        case .none: "NC_N"
        case .start(let s): "NC_S(\(s.id.raw),\(s.targetOffsetPx),\(s.style.rawValue),\(encCurve(s.curve)),\(b01(s.towardNewestEdge)))"
        case .retarget(let r): "NC_R(\(r.id.raw),\(r.targetOffsetPx),\(hexF64(r.minimumRemaining)),\(b01(r.towardNewestEdge)))"
        case .cancel(let id): "NC_C(\(id.raw))"
    }
    let end = encList(d.ended) { "NE(\($0.id.raw),\(b01($0.landed)),\($0.reason.rawValue))" }
    let hl = encList(d.highlights) { c in
        switch c {
        case .start(let s): return "HC_S(\(s.key.raw),\(s.id.raw),\(hexF64(s.startedAt.seconds)),\(encHR(s.request)),\(hexF64(s.duration)))"
        case .moved(let f, let t, let id): return "HC_M(\(f.raw),\(t.raw),\(id.raw))"
        case .fadeOut(let k, let id, let f, let dur): return "HC_F(\(k.raw),\(id.raw),\(hexF64(f.seconds)),\(hexF64(dur)))"
        case .clear(let k, let id): return "HC_C(\(k.raw),\(id.raw))"
        }
    }
    let req = encList(d.requests) { r in
        switch r {
        case .loadPage(let dir): return "AR_LP(\(dir.rawValue))"
        case .loadWindow(let target, let id):
            let t: String = switch target { case .around(let hr): "WT_A(\(hr.raw))"; case .newest: "WT_N"; case .oldest: "WT_O" }
            return "AR_LW(\(t),\(id.raw))"
        case .cancelWindow(let id): return "AR_CW(\(id.raw))"
        case .progress(let id, let v): return "AR_PR(\(id.raw),\(b01(v)))"
        case .toast(let t): return "AR_TO(\(t.rawValue))"
        case .flight(let k, let a): return "AR_FL(\(k.raw),\(b01(a)))"
        }
    }
    return [
        "seq=\(d.sequence)", "off=\(d.offsetPx)", "anc=\(anc)", "mot=\(mot)", "nav=\(nav)",
        "end=\(end)", "hl=\(hl)", "tmr=\(encList(d.timers, encTRQ))", "ctmr=\(encList(d.cancelledTimers, encTK))",
        "req=\(req)", "mode=\(encMode(d.mode))", "slk=\(d.bottomSlackPx)", "chg=\(b01(d.changesGeometry))",
        "app=\(encList(d.appliedIntents) { "\($0.raw)" })",
        "hrel=\(encOpt(d.holdRelease) { "\($0.rawValue)" })",
        "ireas=\(encOpt(d.instantReason) { "\($0.rawValue)" })",
        "pf=\(encOpt(d.pinFollow) { "PF(\($0.fromOffsetPx),\(encSA($0.held)),\(encCurve($0.curve)))" })",
        "esum=\(encMode(e.summary))", "eoff=\(e.offsetPx)", "ecnt=\(e.rowCount)", "el=\(encLines(e.lines))",
    ].joined(separator: ";")
}

final class Out {
    var buf = Data()
    init() { buf.reserveCapacity(1 << 20) }
    func line(_ s: String) {
        buf.append(contentsOf: s.utf8); buf.append(10)
        if buf.count >= (1 << 19) { flush() }
    }
    func flush() {
        if !buf.isEmpty { FileHandle.standardOutput.write(buf); buf.removeAll(keepingCapacity: true) }
    }
}

func randomFlags(_ rng: inout Rng) -> RowFlags {
    switch rng.usizeRange(0, 19) {
    case 0, 1: return .notAnchorable
    case 2: return .dateHeader
    case 3: return [.dateHeader, .notAnchorable]
    case 4: return .unreadDivider
    case 5, 6: return .sponsored
    default: return []
    }
}
func randomHeight(_ rng: inout Rng) -> Px {
    let r = rng.usizeRange(0, 99)
    if r < 6 { return 0 }
    if r < 8 { return RowSpec.maxHeightPx }
    if r < 14 { return rng.i64Range(600, 4_000) }
    return rng.i64Range(1, 600)
}

func runRandomGeoSeed(_ seed: UInt64, steps: Int, dumpStep: Int?, _ out: Out) {
    var rng = Rng(seed)
    var geo = RowGeometry(reserving: Int(seed % 3) * 128)
    var keys: [RowKey] = []
    var nextKey: Int64 = 1
    var scale = PixelScale.two
    let initN = rng.usizeRange(0, 120)
    var initRows: [RowSpec] = []
    initRows.reserveCapacity(initN)
    for i in 0..<initN {
        let k = RowKey(nextKey); nextKey += 1; keys.append(k)
        initRows.append(RowSpec(key: k, heightPx: randomHeight(&rng), flags: randomFlags(&rng), order: HistoryOrder(major: Int64(i + 1) * 1000)))
    }
    geo.replaceAll(initRows)
    for step in 0..<steps {
        let c = geo.count
        let roll = rng.usizeRange(0, 99)
        let shrinking = c > 600
        var opRet: Int64 = 0
        if c == 0 || (roll < 30 && !shrinking) {
            let at = rng.usizeRange(0, c)
            let len = rng.chancePct(15) ? rng.usizeRange(9, 48) : rng.usizeRange(1, 6)
            var batch: [RowSpec] = []
            batch.reserveCapacity(len)
            for j in 0..<len {
                let k: RowKey
                if c > 0 && rng.chancePct(4) { k = keys[rng.usizeRange(0, c - 1)] } else { k = RowKey(nextKey); nextKey += 1 }
                batch.append(RowSpec(key: k, heightPx: randomHeight(&rng), flags: randomFlags(&rng), order: HistoryOrder(major: nextKey * 1000 + Int64(j)), isArrival: rng.chancePct(10)))
            }
            var insertedKeys: [RowKey] = []
            let added = geo.insert(batch, at: at) { insertedKeys.append($0.key) }
            keys.insert(contentsOf: insertedKeys, at: at)
            opRet = Int64(added)
        } else if roll < 45 || (shrinking && roll < 65) {
            let idx = rng.usizeRange(0, c - 1)
            let k = rng.chancePct(5) ? RowKey(-1) : keys[idx]
            if let rem = geo.remove(k) { keys.remove(at: idx); opRet = rem.topPx }
        } else if roll < 54 || (shrinking && roll < 82) {
            let lo = rng.usizeRange(0, c - 1)
            let hi = min(c + 2, lo + rng.usizeRange(1, 20))
            geo.removeRange(lo..<hi)
            keys.removeSubrange(lo..<min(hi, keys.count))
        } else if roll < 72 {
            let k = keys[rng.usizeRange(0, c - 1)]
            let h = randomHeight(&rng)
            if let (o, n) = geo.replaceHeight(k, h) { opRet = o ^ n }
        } else if roll < 78 {
            let k = keys[rng.usizeRange(0, c - 1)]
            geo.setFlags(k, randomFlags(&rng))
        } else if roll < 84 {
            let idx = rng.usizeRange(0, c - 1)
            let k = keys[idx]
            let nk: RowKey = rng.chancePct(25) ? keys[rng.usizeRange(0, c - 1)] : { let t = RowKey(nextKey); nextKey += 1; return t }()
            let ok = geo.rename(k, to: nk)
            if ok && k != nk { keys[idx] = nk }
            opRet = ok ? 1 : 0
        } else if roll < 94 {
            let from = rng.usizeRange(0, c - 1)
            let k = keys[from]
            let to = rng.usizeRange(0, c - 1)
            if let hit = geo.remove(k) {
                keys.remove(at: from)
                let ord = HistoryOrder(major: hit.order.major, minor: hit.order.minor &+ 1)
                geo.insert([RowSpec(key: hit.key, heightPx: hit.heightPx, flags: hit.flags, order: ord)], at: to)
                keys.insert(k, at: to)
            }
        } else if roll < 98 {
            let n = rng.usizeRange(0, 80)
            var rows: [RowSpec] = []; rows.reserveCapacity(n); keys.removeAll(keepingCapacity: true)
            for j in 0..<n {
                let k = RowKey(nextKey); nextKey += 1; keys.append(k)
                rows.append(RowSpec(key: k, heightPx: randomHeight(&rng), flags: randomFlags(&rng), order: HistoryOrder(major: Int64(j + 1) * 1000)))
            }
            geo.replaceAll(rows)
        } else {
            let nf: Int64 = [1, 2, 3, 4][rng.usizeRange(0, 3)]
            let ns = PixelScale(factor: nf)
            geo.rescale(from: scale, to: ns)
            scale = ns
        }
        let nc = geo.count, tot = geo.totalPx
        let f = geo.first(), l = geo.last()
        let qk: RowKey? = nc > 0 ? keys[rng.usizeRange(0, nc - 1)] : nil
        let khit = qk.flatMap { geo.hit($0) }
        let knext = khit.flatMap { geo.next(after: $0) }
        let kprev = khit.flatMap { geo.previous(before: $0) }
        let qy: Px = tot > 0 ? rng.i64Range(-2, min(tot, 1 << 40) + 2) : 0
        let atY = geo.row(at: qy)
        let fra = geo.firstReadingAnchor(atOrBelow: qy, scanLimit: rng.usizeRange(0, 8))
        let lpt = geo.lastPinTarget(scanLimit: rng.usizeRange(0, 8))
        if dumpStep == step {
            out.line("count=\(nc);total=\(tot);ret=\(opRet);first=\(encOpt(f, encRowHit));last=\(encOpt(l, encRowHit));hit=\(encOpt(khit, encRowHit));next=\(encOpt(knext, encRowHit));prev=\(encOpt(kprev, encRowHit));atY=\(encOpt(atY, encRowHit));fra=\(encOpt(fra, encRowHit));lpt=\(encOpt(lpt, encRowHit))")
            return
        }
        if dumpStep == nil {
            var h = Hasher128()
            h.u64(UInt64(nc)); h.i64(tot); h.i64(opRet)
            h.optHit(f); h.optHit(l); h.optHit(khit); h.optHit(knext); h.optHit(kprev); h.optHit(atY); h.optHit(fra); h.optHit(lpt)
            out.line("\(seed) \(step) \(hexU64(h.h1))\(hexU64(h.h2))")
        }
    }
}

func runRandomEngineSeed(_ seed: UInt64, steps: Int, dumpStep: Int?, _ out: Out) {
    var rng = Rng(seed)
    var lines = Lines(viewportPx: 1600, topPx: 120, bottomPx: 1440, restGapPx: 40, topClearancePx: 80, scale: .two)
    let engine = PositionEngine(lines: lines, configuration: PositionConfiguration(), expectedRows: 128)
    var keys: [RowKey] = []
    var nextKey: Int64 = 1
    var time = 1000.0
    var lastTimers: [TimerRequest] = []
    var awaitingId: IntentId? = nil
    var glidingId: IntentId? = nil
    var visible = true

    let initN = rng.usizeRange(0, 60)
    var initRows: [RowSpec] = []
    initRows.reserveCapacity(initN)
    for i in 0..<initN {
        let k = RowKey(nextKey); nextKey += 1; keys.append(k)
        initRows.append(RowSpec(key: k, heightPx: rng.i64Range(20, 300), flags: randomFlags(&rng), order: HistoryOrder(major: Int64(i + 1) * 60)))
    }
    let openId = engine.mintIntentId()
    let openTx = PositionTransaction(ops: [.replaceWindow(initRows)], window: WindowEdges(containsOldest: rng.chancePct(70), containsNewest: rng.chancePct(80)),
                                     lines: lines, intents: [Intent(id: openId, kind: .open(Opening(placement: .newest)))], cause: .opening)
    let d0 = engine.apply(openTx, snapshot: Snapshot(time: PositionTime(seconds: time), modelOffsetPx: 0, presentedOffsetPx: 0, top: nil, isVisible: true))
    lastTimers.append(contentsOf: d0.timers)

    let causes: [TransactionCause] = [.history, .remainder, .pageOlder, .pageNewer, .theme, .width, .insets, .loading, .send]
    let inputKinds: [UserInputKind] = [.trackpad, .wheel, .momentum]

    for step in 0..<steps {
        time += 1.0 / 120.0
        let off = engine.offsetPx
        let pres = off + rng.i64Range(-200, 200)
        let topPt: PresentedPoint? = (!keys.isEmpty && rng.chancePct(40))
            ? PresentedPoint(key: keys[rng.usizeRange(0, keys.count - 1)], pointPx: rng.i64Range(0, 60), screenYPx: rng.i64Range(0, 300)) : nil
        let snap = Snapshot(time: PositionTime(seconds: time), modelOffsetPx: off, presentedOffsetPx: pres, top: topPt, isVisible: visible)

        let dec: Decision
        if rng.chancePct(35) {
            let ev: PositionEvent
            switch rng.usizeRange(0, 10) {
            case 0: ev = .inputBegan(inputKinds[rng.usizeRange(0, 2)])
            case 1, 2: ev = .inputStep(.wheel, settleAfter: 0.1)
            case 3: ev = .inputEnded(.wheel)
            case 4: ev = .frame
            case 5: ev = .navigationMotionEnded(glidingId ?? IntentId(raw: 1))
            case 6: ev = lastTimers.popLast().map { .timer($0) } ?? .frame
            case 7: visible.toggle(); ev = .visibility(visible)
            case 8: ev = .pageFailed(rng.chancePct(50) ? .older : .newer)
            case 9: ev = .motionPolicy(rng.chancePct(50) ? .reduced : .standard)
            default: ev = .frame
            }
            dec = engine.handle(ev, snapshot: snap)
        } else {
            var tx = PositionTransaction()
            tx.cause = causes[rng.usizeRange(0, 8)]
            switch rng.usizeRange(0, 4) {
            case 0: tx.animation = .instant
            case 1: tx.animation = .curve(.easeOut(duration: 0.25))
            default: tx.animation = .structural
            }
            if rng.chancePct(15) {
                var nl = lines
                switch rng.usizeRange(0, 3) {
                case 0:
                    let nf: Int64 = [1, 2, 3][rng.usizeRange(0, 2)]
                    let ns = PixelScale(factor: nf)
                    nl = Lines(viewportPx: lines.scale.rescale(lines.viewportPx, to: ns), topPx: lines.scale.rescale(lines.topPx, to: ns),
                               bottomPx: lines.scale.rescale(lines.bottomPx, to: ns), restGapPx: lines.scale.rescale(lines.restGapPx, to: ns),
                               topClearancePx: lines.scale.rescale(lines.topClearancePx, to: ns), scale: ns)
                    tx.cause = .scale
                case 1:
                    nl.topPx = rng.i64Range(40, 260); nl.bottomPx = rng.i64Range(900, 1500)
                default:
                    let d = rng.i64Range(-200, 200)
                    nl.viewportPx = max(400, nl.viewportPx + d)
                    nl.bottomPx = max(nl.topPx + 200, nl.bottomPx + d)
                }
                tx.lines = nl
                if rng.chancePct(50) { tx.linesCurve = .easeOut(duration: 0.25) }
            }
            if rng.chancePct(10) { tx.window = WindowEdges(containsOldest: rng.chancePct(60), containsNewest: rng.chancePct(70)) }
            let nOps = rng.usizeRange(0, 3)
            for _ in 0..<nOps {
                let c = keys.count, opKind = rng.usizeRange(0, 7)
                if c == 0 || (opKind == 0 && c < 200) {
                    let cnt = rng.usizeRange(1, 4)
                    var rows: [RowSpec] = []
                    for j in 0..<cnt {
                        let k = RowKey(nextKey); nextKey += 1
                        rows.append(RowSpec(key: k, heightPx: rng.i64Range(0, 400), flags: randomFlags(&rng), order: HistoryOrder(major: nextKey * 60 + Int64(j)), isArrival: rng.chancePct(40)))
                    }
                    let at: InsertPoint
                    switch rng.usizeRange(0, 4) {
                    case 0: at = .start
                    case 1: at = .end
                    case 2: at = .index(Int(rng.i64Range(-2, Int64(c) + 2)))
                    case 3 where c > 0: at = .after(keys[rng.usizeRange(0, c - 1)])
                    default: at = c > 0 ? .before(keys[rng.usizeRange(0, c - 1)]) : .end
                    }
                    tx.ops.append(.insert(rows, at: at))
                } else if opKind == 1 && c > 0 {
                    let cnt = rng.usizeRange(1, min(3, c)), start = rng.usizeRange(0, c - 1)
                    var del: [RowKey] = []
                    for j in 0..<cnt { if start + j < c { del.append(keys[start + j]) } }
                    tx.ops.append(.delete(del))
                } else if opKind == 2 && c > 0 {
                    let k = keys[rng.usizeRange(0, c - 1)]
                    let loc: ChangeLocation
                    switch rng.usizeRange(0, 4) {
                    case 0: loc = .end; case 1: loc = .start; case 2: loc = .at(rng.i64Range(-20, 200)); case 3: loc = .whole; default: loc = .reflow
                    }
                    tx.ops.append(.update(k, heightPx: rng.i64Range(-10, 500), location: loc, byUser: rng.chancePct(30)))
                } else if opKind == 3 && c > 0 {
                    let k = keys[rng.usizeRange(0, c - 1)]; let nk = RowKey(nextKey); nextKey += 1
                    tx.ops.append(.rename(k, to: nk))
                } else if opKind == 4 && c >= 2 {
                    let a = rng.usizeRange(0, c - 2); let nk = RowKey(nextKey); nextKey += 1
                    let spec = RowSpec(key: nk, heightPx: rng.i64Range(40, 400), order: HistoryOrder(major: nextKey * 60))
                    tx.ops.append(.regroup([keys[a], keys[a + 1]], into: spec, location: .whole))
                } else if opKind == 5 && c > 0 {
                    tx.ops.append(.setFlags(keys[rng.usizeRange(0, c - 1)], randomFlags(&rng)))
                } else if opKind == 6 && c > 0 {
                    let k = keys[rng.usizeRange(0, c - 1)]
                    tx.ops.append(.move(k, to: rng.chancePct(50) ? .start : .end))
                } else {
                    let rn = rng.usizeRange(0, 30)
                    var rows: [RowSpec] = []
                    for j in 0..<rn {
                        let k: RowKey = (!keys.isEmpty && rng.chancePct(40)) ? keys[rng.usizeRange(0, keys.count - 1)] : { let t = RowKey(nextKey); nextKey += 1; return t }()
                        rows.append(RowSpec(key: k, heightPx: rng.i64Range(0, 400), flags: randomFlags(&rng), order: HistoryOrder(major: Int64(j + 1) * 60), isArrival: rng.chancePct(20)))
                    }
                    tx.ops.append(.replaceWindow(rows))
                }
            }
            if let aid = awaitingId, rng.chancePct(40) {
                if !keys.isEmpty && rng.chancePct(70) {
                    let k = keys[rng.usizeRange(0, keys.count - 1)]
                    tx.resolutions.append(rng.chancePct(20) ? .quoteMissing(aid, k) : .found(aid, k, rng.chancePct(30) ? FocusRect(minPx: 20, maxPx: 80) : nil))
                } else { tx.resolutions.append(.missing(aid)) }
            }
            if rng.chancePct(35) {
                let nInt = rng.chancePct(20) ? 2 : 1
                for _ in 0..<nInt {
                    let id = engine.mintIntentId()
                    let k = !keys.isEmpty ? keys[rng.usizeRange(0, keys.count - 1)] : RowKey(999_999)
                    let hl: HighlightRequest? = rng.chancePct(50) ? HighlightRequest(kind: .message) : nil
                    let kind: IntentKind
                    switch rng.usizeRange(0, 9) {
                    case 0:
                        let target: JumpTarget = rng.chancePct(75) ? .loaded(k) : .unloaded(HistoryRef(raw: rng.next() % 1000))
                        let place: JumpPlacement = switch rng.usizeRange(0, 2) { case 0: .center; case 1: .top(gapPx: rng.i64Range(0, 100)); default: .minimalVisible }
                        kind = .jump(Jump(target: target, placement: place, rect: rng.chancePct(20) ? FocusRect(minPx: 10, maxPx: 90) : nil, animated: rng.chancePct(75), highlight: hl, skipsWhenFullyVisible: rng.chancePct(60)))
                    case 1: kind = .goDown
                    case 2: kind = .toNewest(ToNewest(animated: rng.chancePct(80), reason: .other))
                    case 3: kind = .toOldest(animated: rng.chancePct(80))
                    case 4: kind = .keepInPlace(k)
                    case 5: kind = .reveal(k, animated: rng.chancePct(80))
                    case 6: kind = .promptHold(k, gapPx: rng.i64Range(0, 40))
                    case 7: kind = .ownSend(k)
                    case 8: kind = .reselect
                    default:
                        let op: OpeningPlacement = switch rng.usizeRange(0, 5) {
                        case 0: .newest; case 1: .unread(divider: k); case 2: .saved(k, distancePx: rng.i64Range(-40, 40), order: HistoryOrder(major: nextKey * 30))
                        case 3: .focus(k, rng.chancePct(30) ? FocusRect(minPx: 10, maxPx: 50) : nil); case 4: .anchorOnly(k); default: .oldest
                        }
                        kind = .open(Opening(placement: op, highlight: hl))
                    }
                    tx.intents.append(Intent(id: id, kind: kind))
                }
            }
            dec = engine.apply(tx, snapshot: snap)
            lines = engine.lines
            if dec.changesGeometry || !tx.ops.isEmpty {
                keys.removeAll(keepingCapacity: true)
                var h = engine.geometry.first()
                while let cur = h { keys.append(cur.key); h = engine.geometry.next(after: cur) }
            }
        }
        for tr in dec.timers { if lastTimers.count < 16 { lastTimers.append(tr) } }
        awaitingId = dec.mode.awaitingWindow ? dec.mode.navigating : nil
        glidingId = !dec.mode.awaitingWindow ? dec.mode.navigating : nil

        let qy = rng.i64Range(-100, 1700)
        let qk = engine.key(atScreenY: qy)
        let qfr = engine.firstRow(inScreenRange: lines.topPx..<lines.bottomPx) { $0.heightPx > 0 }
        if dumpStep == step {
            out.line("\(encDecision(dec, engine));qk=\(encOpt(qk) { "\($0.raw)" });qfr=\(encOpt(qfr, encRowHit))")
            return
        }
        if dumpStep == nil {
            var h = Hasher128()
            h.decision(dec, engine)
            if let k = qk { h.u8(1); h.i64(k.raw) } else { h.u8(0) }
            h.optHit(qfr)
            out.line("\(seed) \(step) \(hexU64(h.h1))\(hexU64(h.h2))")
        }
    }
}

func runExtreme(_ out: Out) {
    let floats: [Double] = [0.0, -0.0, 0.0001, -0.0001, 0.24, -0.24, 0.25, -0.25, 0.5, -0.5, 2.5, -2.5, 10.25, -10.75, 1e19, -1e19, Double.greatestFiniteMagnitude, -Double.greatestFiniteMagnitude]
    let nonFinite: [Double] = [.nan, .infinity, -.infinity]
    let factors: [Int64] = [Int64.min, -5, 0, 1, 2, 3, 7, 64, Int64.max]
    var step = 0
    for f in factors {
        let s = PixelScale(factor: f)
        out.line("extreme \(step) fac=\(s.factor);eps=\(s.epsilonPx)"); step += 1
        for x in floats + nonFinite {
            let bs = PixelScale(backingScale: x)
            out.line("extreme \(step) bs=\(bs.factor);px=\(s.px(x));hpx=\(s.heightPx(x))"); step += 1
        }
    }
    let scalePairs: [Int64] = [1, 2, 3, 16, 64]
    let pxVals: [Px] = [0, 1, -1, 3, -3, 5, -5, 333, 1 << 40, -(1 << 40)]
    for a in scalePairs {
        let sa = PixelScale(factor: a)
        for b in scalePairs {
            let sb = PixelScale(factor: b)
            for v in pxVals {
                out.line("extreme \(step) resc=\(sa.rescale(v, to: sb));pt=\(hexF64(sa.points(v)))"); step += 1
            }
        }
    }
    let locs: [ChangeLocation] = [.end, .start, .at(-50), .at(0), .at(40), .whole, .reflow]
    for loc in locs {
        for oldH: Px in [0, 1, 3, 100, 1 << 24] {
            for newH: Px in [-10, 0, 1, 2, 60, 150, 1 << 24] {
                for pt: Px in [-20, 0, 1, 33, 40, 80, 100, 1 << 23] {
                    out.line("extreme \(step) map=\(loc.map(pointPx: pt, oldHeightPx: oldH, newHeightPx: newH))"); step += 1
                }
            }
        }
    }
    let lines = Lines(viewportPx: 1600, topPx: 120, bottomPx: 1440, restGapPx: 40, topClearancePx: 80, scale: .two)
    var cfg = PositionConfiguration(); cfg.interruptedVisiblePoints = .nan
    let engine = PositionEngine(lines: lines, configuration: cfg, expectedRows: 16)
    let rows = [
        RowSpec(key: RowKey(1), heightPx: 0, order: HistoryOrder(major: 1)),
        RowSpec(key: RowKey(2), heightPx: RowSpec.maxHeightPx, order: HistoryOrder(major: 2), isArrival: true),
        RowSpec(key: RowKey(3), heightPx: -50, flags: .sponsored, order: HistoryOrder(major: 3)),
    ]
    let id1 = engine.mintIntentId()
    let tx = PositionTransaction(ops: [.replaceWindow(rows)], intents: [Intent(id: id1, kind: .open(Opening(placement: .newest, highlight: HighlightRequest(kind: .message, payload: 7))))], cause: .opening)
    for t in [0.0, -0.0, .nan, .infinity, -.infinity] {
        let d = engine.apply(tx, snapshot: Snapshot(time: PositionTime(seconds: t), modelOffsetPx: 0, presentedOffsetPx: 0, top: nil, isVisible: true))
        out.line("extreme \(step) \(encDecision(d, engine))"); step += 1
        let d2 = engine.handle(.inputStep(.wheel, settleAfter: t), snapshot: Snapshot(time: PositionTime(seconds: t), modelOffsetPx: d.offsetPx, presentedOffsetPx: d.offsetPx, top: nil, isVisible: true))
        out.line("extreme \(step) \(encDecision(d2, engine))"); step += 1
    }
}

func runLarge(_ out: Out) {
    let lines = Lines(viewportPx: 1600, topPx: 120, bottomPx: 1440, restGapPx: 40, topClearancePx: 80, scale: .two)
    for n in [0, 1, 200, 1_000, 10_000, 50_000, 100_000] {
        let engine = PositionEngine(lines: lines, configuration: PositionConfiguration(), expectedRows: max(16, n))
        var rows: [RowSpec] = []; rows.reserveCapacity(n)
        for i in 0..<n { rows.append(RowSpec(key: RowKey(Int64(i) + 1), heightPx: 60 + (Int64(i) * 37) % 400, order: HistoryOrder(major: Int64(i) + 1))) }
        let openId = engine.mintIntentId()
        let openTx = PositionTransaction(ops: [.replaceWindow(rows)], window: WindowEdges(containsOldest: false, containsNewest: true), lines: lines,
                                         intents: [Intent(id: openId, kind: .open(Opening(placement: .newest)))], cause: .opening)
        let d1 = engine.apply(openTx, snapshot: Snapshot(time: PositionTime(seconds: 1000.0), modelOffsetPx: 0, presentedOffsetPx: 0, top: nil, isVisible: true))
        out.line("large_\(n)_open \(encDecision(d1, engine))")

        let page = (0..<50).map { RowSpec(key: RowKey(-1000 - Int64($0)), heightPx: 80 + Int64($0 % 5) * 20, order: HistoryOrder(major: -1000 - Int64($0))) }
        let d2 = engine.apply(PositionTransaction(ops: [.insert(page, at: .start)], cause: .pageOlder),
                              snapshot: Snapshot(time: PositionTime(seconds: 1001.0), modelOffsetPx: d1.offsetPx, presentedOffsetPx: d1.offsetPx, top: nil, isVisible: true))
        out.line("large_\(n)_ins50 \(encDecision(d2, engine))")

        let targetKey = n > 0 ? RowKey(Int64(n / 2) + 1) : RowKey(-1000)
        let d3 = engine.apply(PositionTransaction(ops: [.update(targetKey, heightPx: 312, location: .end, byUser: false)]),
                              snapshot: Snapshot(time: PositionTime(seconds: 1002.0), modelOffsetPx: d2.offsetPx, presentedOffsetPx: d2.offsetPx, top: nil, isVisible: true))
        out.line("large_\(n)_upd \(encDecision(d3, engine))")

        let d4 = engine.handle(.inputStep(.wheel, settleAfter: 0.1),
                               snapshot: Snapshot(time: PositionTime(seconds: 1003.0), modelOffsetPx: d3.offsetPx - 48, presentedOffsetPx: d3.offsetPx - 48, top: nil, isVisible: true))
        out.line("large_\(n)_scroll \(encDecision(d4, engine))")

        let jid = engine.mintIntentId()
        let d5 = engine.apply(PositionTransaction(intents: [Intent(id: jid, kind: .jump(Jump(target: .loaded(targetKey), highlight: HighlightRequest(kind: .message))))]),
                              snapshot: Snapshot(time: PositionTime(seconds: 1004.0), modelOffsetPx: d4.offsetPx, presentedOffsetPx: d4.offsetPx, top: nil, isVisible: true))
        out.line("large_\(n)_jump \(encDecision(d5, engine))")
    }
}

final class ScenarioEmitter {
    let scenario: Scenario, sim: PositionSim, server: HistoryServer, decider: PositionEngine, out: Out
    var frame = -1, queued: [PositionTransaction] = [], lastLocationIntent: Intent?, mintedKeys: Int64 = 800_000
    init(_ scenario: Scenario, _ cfg: PositionConfiguration, _ out: Out) {
        self.scenario = scenario; self.out = out
        decider = PositionEngine(lines: scenario.world.lines, configuration: cfg)
        sim = PositionSim(world: scenario.world, clock: VirtualClock(start: PositionTime(seconds: 1_000 - VirtualClock.frame)))
        server = HistoryServer(world: scenario.world)
        sim.onEvent = { [weak self] in self?.handle($0) }
        out.line("CMD SESSION \(scenario.name)")
        out.line("CMD INIT \(encLines(scenario.world.lines)) \(encConfig(cfg)) 512")
    }
    func mint() -> IntentId {
        let id = decider.mintIntentId()
        out.line("CMD MINT")
        out.line("EXP MINT \(id.raw)")
        return id
    }
    func run() {
        let world = scenario.world
        func open(_ placement: OpeningPlacement, highlight: HighlightRequest? = nil) {
            let intent = Intent(id: mint(), kind: .open(Opening(placement: placement, highlight: highlight)))
            lastLocationIntent = intent
            apply(PositionTransaction(ops: [.replaceWindow(world.loadedSpecs())], window: world.windowEdges, lines: world.lines, intents: [intent], cause: .opening))
        }
        switch scenario.start {
        case .open(.newest), .pinned: open(.newest)
        case .open(.unread(let row)): open(.unread(divider: RowKey(world.history[row].key)))
        case .open(.saved(let row, let distance)): open(.saved(RowKey(world.history[row].key), distancePx: world.scale.px(distance), order: world.history[row].order))
        case .open(.focus(let row, let rect)): open(.focus(RowKey(world.history[row].key), rect), highlight: HighlightRequest(kind: .message))
        case .open(.anchorOnly(let row)): open(.anchorOnly(RowKey(world.history[row].key)))
        case .open(.oldest): open(.oldest)
        case .reading(let row, let offset):
            open(.saved(RowKey(world.history[row].key), distancePx: world.scale.px(-offset), order: world.history[row].order))
            sim.input(.wheel(lines: 0)); sim.stepInput()
        case .held(let row, let placement):
            open(.newest)
            dispatch(.jump(.key(world.history[row].key), JumpSpec(placement: placement, animated: false, highlight: nil)))
            drain()
        }
        for f in 0..<scenario.frames {
            frame = f; sim.beginFrame(f)
            queued.append(contentsOf: server.deliverDue(frame: f))
            for event in scenario.events[f] ?? [] { dispatch(event) }
            drain()
            sim.stepInput()
            if sim.isInputActive { handle(.frame) }
            _ = sim.endFrame(anchor: nil)
        }
    }
    func key(_ ref: RowRef) -> RowKey? {
        switch ref {
        case .r(let index): return index < scenario.world.history.count ? RowKey(scenario.world.history[index].key) : nil
        case .key(let raw): return RowKey(raw)
        case .newest: return sim.keys.last
        }
    }
    func intent(_ kind: IntentKind) -> PositionTransaction {
        let made = Intent(id: mint(), kind: kind)
        if case .open = kind { lastLocationIntent = made } else if case .jump = kind { lastLocationIntent = made }
        return PositionTransaction(intents: [made], cause: .history)
    }
    func location(_ spec: LocationSpec) -> ChangeLocation {
        switch spec { case .end: .end; case .start: .start; case .at(let y): .at(sim.lines.scale.px(y)); case .whole: .whole }
    }
    func insertPoint(_ spec: InsertSpec) -> InsertPoint? {
        switch spec {
        case .before(let ref): return key(ref).flatMap { sim.geometry.topPx(of: $0) != nil ? .before($0) : nil }
        case .after(let ref): return key(ref).flatMap { sim.geometry.topPx(of: $0) != nil ? .after($0) : nil }
        }
    }
    func edit(_ ops: [RowOp], cause: TransactionCause = .history) -> PositionTransaction { server.record(ops); return PositionTransaction(ops: ops, cause: cause) }
    func jump(_ target: JumpTarget, spec: JumpSpec) -> PositionTransaction {
        intent(.jump(Jump(target: target, placement: spec.placement, rect: spec.rect, animated: spec.animated,
                          highlight: spec.highlight.map { HighlightRequest(kind: $0) }, skipsWhenFullyVisible: spec.skipsWhenFullyVisible)))
    }
    func transaction(for event: ScenarioEvent) -> PositionTransaction? {
        let scale = sim.lines.scale
        switch event {
        case .insert(let count, let height, let spec):
            guard let point = insertPoint(spec) else { return nil }
            let specs = (0..<count).map { i -> RowSpec in mintedKeys += 1; return RowSpec(key: RowKey(mintedKeys), heightPx: scale.heightPx(height), order: HistoryOrder(major: 0, minor: Int32(i))) }
            return edit([.insert(specs, at: point)])
        case .incoming(let height): mintedKeys += 1; return server.incoming(key: mintedKeys, heightPt: height)
        case .delete(let refs): return edit([.delete(refs.compactMap(key))])
        case .grow(let ref, let by, let at, let byUser):
            guard let k = key(ref), let h = sim.geometry.row(of: k)?.heightPx else { return nil }
            return edit([.update(k, heightPx: h + scale.px(by), location: location(at), byUser: byUser)])
        case .setHeight(let ref, let pt, let at): return key(ref).map { edit([.update($0, heightPx: scale.heightPx(pt), location: location(at), byUser: false)]) }
        case .rename(let ref, let to): return key(ref).map { edit([.rename($0, to: RowKey(to))]) }
        case .regroup(let refs, let into, let height):
            let members = refs.compactMap(key)
            guard let first = members.first, let index = server.index(of: first) else { return nil }
            return edit([.regroup(members, into: RowSpec(key: RowKey(into), heightPx: scale.heightPx(height), order: server.history[index].order), location: .whole)])
        case .move(let ref, let spec):
            guard let k = key(ref), let point = insertPoint(spec) else { return nil }
            return edit([.move(k, to: point)])
        case .replaceWindow(let rows): return PositionTransaction(ops: [.replaceWindow(server.setLoaded(rows))], window: server.windowEdges, cause: .remainder)
        case .reflow(let sel, let factor):
            let ks: [RowKey] = switch sel { case .all: sim.keys; case .rows(let refs): refs.compactMap(key) }
            return edit(ks.compactMap { k in sim.geometry.row(of: k).map { .update(k, heightPx: Px((Double($0.heightPx) * factor).rounded()), location: .reflow, byUser: false) } }, cause: .width)
        case .jump(let ref, let spec): return key(ref).map { jump(.loaded($0), spec: spec) }
        case .jumpUnloaded(let idx, let spec): return jump(.unloaded(HistoryRef(raw: UInt64(max(0, idx)))), spec: spec)
        case .goDown: return intent(.goDown)
        case .toNewest: return intent(.toNewest(ToNewest(animated: true, reason: .other)))
        case .toOldest: return intent(.toOldest(animated: true))
        case .reselect: return intent(.reselect)
        case .keepInPlace(let ref): return key(ref).map { intent(.keepInPlace($0)) }
        case .promptHold(let ref, let gap): return key(ref).map { intent(.promptHold($0, gapPx: scale.px(gap))) }
        case .insets(let top, let bottom, let curve):
            var l = sim.lines; if let top { l.topPx = scale.px(top) }; if let bottom { l.bottomPx = scale.px(bottom) }
            return PositionTransaction(lines: l, linesCurve: curve, cause: .insets)
        case .viewport(let h):
            var l = sim.lines; let d = scale.px(h) - l.viewportPx; l.viewportPx += d; l.bottomPx += d
            return PositionTransaction(lines: l, cause: .insets)
        case .scale(let factor):
            let o = sim.lines, n = PixelScale(factor: factor)
            return PositionTransaction(lines: Lines(viewportPx: o.scale.rescale(o.viewportPx, to: n), topPx: o.scale.rescale(o.topPx, to: n),
                                                    bottomPx: o.scale.rescale(o.bottomPx, to: n), restGapPx: o.scale.rescale(o.restGapPx, to: n),
                                                    topClearancePx: o.scale.rescale(o.topClearancePx, to: n), scale: n), cause: .scale)
        case .reSetLocation: return lastLocationIntent.map { PositionTransaction(intents: [$0], cause: .history) }
        case .input, .hide, .show: return nil
        }
    }
    func dispatch(_ event: ScenarioEvent) {
        switch event {
        case .input(let input): drain(); sim.input(input)
        case .hide: drain(); sim.setVisible(false); handle(.visibility(false))
        case .show: drain(); sim.setVisible(true); handle(.visibility(true))
        default: if let t = transaction(for: event) { queued.append(t); if !scenario.coalescesPerFrame { drain() } }
        }
    }
    func drain() {
        guard !queued.isEmpty else { return }
        let parts = queued; queued.removeAll()
        if scenario.coalescesPerFrame { apply(ScenarioRunner.merge(parts)) } else { for part in parts { apply(part) } }
    }
    func apply(_ t: PositionTransaction) {
        let s = sim.snapshot(at: sim.clock.now)
        let d = decider.apply(t, snapshot: s)
        out.line("CMD APPLY \(encTx(t)) | \(encSnap(s))")
        out.line("EXP \(encDecision(d, decider))")
        sim.apply(d, publish: t, frame: frame)
        for req in d.requests { server.handle(req, frame: frame) }
    }
    func handle(_ e: PositionEvent) {
        let s = sim.snapshot(at: sim.clock.now)
        let d = decider.handle(e, snapshot: s)
        out.line("CMD HANDLE \(encEvent(e)) | \(encSnap(s))")
        out.line("EXP \(encDecision(d, decider))")
        if case .frame = e, d.offsetPx == sim.modelOffsetPx, d.mode == sim.mode, d.highlights.isEmpty, d.ended.isEmpty,
           d.timers.isEmpty, d.requests.isEmpty, case .none = d.navigation { return }
        sim.apply(d, publish: nil, frame: frame)
        for req in d.requests { server.handle(req, frame: frame) }
    }
}

func runScenarios(_ out: Out) {
    var list: [(Scenario, PositionConfiguration)] = []
    func add(_ s: Scenario, _ c: PositionConfiguration = PositionConfiguration()) { list.append((s, c)) }

    add(Scenario(name: "C1", world: .w300(loaded: 250..<300), start: .open(.newest), frames: 40).at(3, .replaceWindow(rows: 200..<300)))
    add(Scenario(name: "C2", world: .w5(), start: .open(.newest), frames: 50).at(5, .incoming(heightPt: 60)))
    do {
        var world = World.w300d()
        let divider = RowKey(600_192)
        world.history.insert(WorldRow(key: divider.raw, heightPt: 30, flags: [.unreadDivider, .notAnchorable],
                                      order: HistoryOrder(major: 1_700_000_000 + 192 * 60, minor: -2)), at: world.history.firstIndex { $0.key == 1_192 }!)
        world.loaded = 0..<world.history.count
        add(Scenario(name: "C3", world: world, start: .open(.unread(row: world.history.firstIndex { $0.key == divider.raw }!)), frames: 70)
            .at(4, .grow(.r(world.history.count - 1), byPt: 50, at: .end, byUser: false))
            .at(6, .incoming(heightPt: 90))
            .at(8, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
    }
    add(Scenario(name: "C4", start: .open(.unread(row: 298)), frames: 40).at(4, .incoming(heightPt: 70)))
    add(Scenario(name: "C5", start: .open(.saved(row: 120, distancePt: 30)), frames: 40)
        .at(3, .grow(.r(119), byPt: 40, at: .end, byUser: false)).at(5, .grow(.r(125), byPt: 40, at: .end, byUser: false)))
    add(Scenario(name: "C5_clamp", start: .open(.saved(row: 299, distancePt: 0)), frames: 10))
    add(Scenario(name: "C13", start: .open(.saved(row: 100, distancePt: 0)), frames: 50)
        .at(2, .insert(count: 5, heightPt: 64, at: .before(.r(90)))).at(4, .grow(.r(100), byPt: 30, at: .end, byUser: false))
        .at(6, .insert(count: 3, heightPt: 50, at: .after(.r(104)))))
    add(Scenario(name: "C6", start: .open(.focus(row: 150, rect: nil)), frames: 30).at(5, .incoming(heightPt: 80)))
    add(Scenario(name: "C6_clamp", start: .open(.focus(row: 298, rect: nil)), frames: 30).at(5, .incoming(heightPt: 80)))
    do {
        var tallWorld = World.w300(); tallWorld.history[150].heightPt = 1500
        add(Scenario(name: "C7", world: tallWorld, start: .open(.focus(row: 150, rect: nil)), frames: 10))
        add(Scenario(name: "C7_quote", world: tallWorld, start: .open(.focus(row: 150, rect: FocusRect(minPx: 1600, maxPx: 1800))), frames: 10))
    }
    add(Scenario(name: "C8", start: .open(.anchorOnly(row: 150)), frames: 40)
        .at(4, .keepInPlace(.r(150)), .insert(count: 2, heightPt: 70, at: .after(.r(150)))))
    add(Scenario(name: "C9", start: .open(.oldest), frames: 30).at(3, .grow(.r(3), byPt: 50, at: .end, byUser: false)))
    add(Scenario(name: "C16", start: .pinned, frames: 60)
        .at(2, .hide).at(4, .incoming(heightPt: 120)).at(6, .jump(.r(150), JumpSpec())).at(8, .incoming(heightPt: 60)).at(20, .show))

    add(Scenario(name: "C17", start: .reading(row: 106, offsetPt: 0), frames: 80).at(2, .jump(.r(104), JumpSpec())))
    add(Scenario(name: "C18", start: .pinned, frames: 80).at(2, .jump(.r(100), JumpSpec())))
    add(Scenario(name: "C19", world: .w300(loaded: 200..<300), start: .pinned, frames: 120).at(2, .jumpUnloaded(historyIndex: 60, JumpSpec())))
    add(Scenario(name: "C36", world: .w300(loaded: 200..<300), start: .pinned, frames: 40).at(2, .jumpUnloaded(historyIndex: 5_000, JumpSpec())))
    add(Scenario(name: "C22", start: .reading(row: 100, offsetPt: 0), frames: 30).at(2, .jump(.r(101), JumpSpec())))
    add(Scenario(name: "C24", start: .pinned, frames: 80).at(2, .jump(.r(200), JumpSpec(placement: .top(gapPx: 80), highlight: nil))))
    add(Scenario(name: "C33", start: .pinned, frames: 30).at(2, .jump(.r(120), JumpSpec(animated: false, skipsWhenFullyVisible: false))))
    add(Scenario(name: "C165", start: .pinned, frames: 30)
        .at(2, .jump(.r(100), JumpSpec(animated: false))).at(4, .jump(.r(100), JumpSpec(animated: false)))
        .at(6, .jump(.r(200), JumpSpec(animated: false, highlight: nil))))
    for awaiting in [false, true] {
        for quote in [false, true] {
            var world = World.w300(); world.history[100].heightPt = 1800
            if awaiting { world.loaded = 200..<300 }
            let spec = quote ? JumpSpec(rect: FocusRect(minPx: 1580, maxPx: 1620), highlight: .quote) : JumpSpec(placement: .top(gapPx: 144), highlight: nil)
            add(Scenario(name: "scale_\(awaiting)_\(quote)", world: world, start: .pinned, frames: 120)
                .at(2, awaiting ? .jumpUnloaded(historyIndex: 100, spec) : .jump(.r(100), spec)).at(6, .scale(1)))
        }
    }
    add(Scenario(name: "C26", start: .reading(row: 280, offsetPt: 0), frames: 80).at(2, .toNewest).at(10, .incoming(heightPt: 90)))
    add(Scenario(name: "C27", world: .w300(loaded: 50..<150), start: .reading(row: 100, offsetPt: 0), frames: 100).at(2, .toNewest))
    do {
        var tallWorld = World.w300(); tallWorld.history[299].heightPt = 1400
        add(Scenario(name: "C28", world: tallWorld, start: .reading(row: 290, offsetPt: 0), frames: 140).at(2, .toNewest).at(70, .toNewest))
    }
    add(Scenario(name: "C29", start: .reading(row: 4, offsetPt: 0), frames: 80).at(2, .toOldest))
    add(Scenario(name: "C38", start: .reading(row: 150, offsetPt: 0), frames: 90).at(2, .jump(.r(146), JumpSpec())).at(12, .jump(.r(155), JumpSpec())))
    add(Scenario(name: "C41", start: .reading(row: 150, offsetPt: 0), frames: 90).at(2, .jump(.r(146), JumpSpec())).at(60, .reSetLocation))
    add(Scenario(name: "C42", start: .reading(row: 160, offsetPt: 0), frames: 100)
        .at(2, .jump(.r(140), JumpSpec())).at(5, .grow(.r(145), byPt: 120, at: .end, byUser: false))
        .at(9, .grow(.r(140), byPt: 80, at: .end, byUser: false), .insert(count: 3, heightPt: 50, at: .before(.r(138))))
        .at(14, .delete([.r(150)])))
    add(Scenario(name: "C44", start: .reading(row: 160, offsetPt: 0), frames: 100).at(2, .jump(.r(150), JumpSpec())).at(8, .delete([.r(150)])))
    add(Scenario(name: "C71_glide", start: .reading(row: 160, offsetPt: 0), frames: 100).at(2, .jump(.r(150), JumpSpec())).at(8, .rename(.r(150), toKey: 88_150)))

    add(Scenario(name: "C58", start: .reading(row: 100, offsetPt: 0), frames: 50).at(20, .grow(.r(102), byPt: 80, at: .end, byUser: false)))
    add(Scenario(name: "C58_oldest", start: .open(.oldest), frames: 40).at(5, .grow(.r(0), byPt: 100, at: .end, byUser: false)))
    for (idx, (at, offset, growth)) in [(LocationSpec.end, 0.0, 60.0), (.start, 20, 60), (.start, 0, 60), (.start, 0, -20), (.start, 10, -20)].enumerated() {
        add(Scenario(name: "C59_\(idx)", start: .reading(row: 100, offsetPt: offset), frames: 50).at(20, .grow(.r(100), byPt: growth, at: at, byUser: false)))
    }
    for (idx, y) in [10.0, 200.0].enumerated() {
        add(Scenario(name: "C66_\(idx)", start: .reading(row: 107, offsetPt: 100), frames: 50).at(20, .grow(.r(107), byPt: 40, at: .at(y), byUser: false)))
    }
    add(Scenario(name: "C64", start: .reading(row: 100, offsetPt: 10), frames: 50)
        .at(20, .setHeight(.r(98), pt: 160, at: .whole)).at(22, .grow(.r(99), byPt: 30, at: .start, byUser: false)))
    add(Scenario(name: "C60", start: .pinned, frames: 60).at(3, .grow(.r(299), byPt: 90, at: .end, byUser: false)).at(8, .grow(.r(297), byPt: 40, at: .start, byUser: false)))
    add(Scenario(name: "C61", start: .held(row: 150, placement: .center), frames: 50).at(5, .grow(.r(150), byPt: 60, at: .end, byUser: false)).at(9, .grow(.r(149), byPt: 30, at: .end, byUser: false)))
    add(Scenario(name: "C62", start: .reading(row: 100, offsetPt: 0), frames: 50)
        .at(20, .grow(.r(40), byPt: 300, at: .end, byUser: false), .grow(.r(180), byPt: -20, at: .end, byUser: false),
            .insert(count: 4, heightPt: 100, at: .before(.r(50))), .delete([.r(200), .r(201)])))
    add(Scenario(name: "C67", start: .reading(row: 100, offsetPt: 0), frames: 50)
        .at(20, .grow(.r(97), byPt: 20, at: .end, byUser: false), .grow(.r(98), byPt: 30, at: .end, byUser: false),
            .grow(.r(101), byPt: 40, at: .end, byUser: false), .grow(.r(103), byPt: -10, at: .end, byUser: false)))
    add(Scenario(name: "C71", start: .reading(row: 100, offsetPt: 30), frames: 50)
        .at(20, .rename(.r(100), toKey: 77_100)).at(24, .regroup([.key(77_100), .r(101)], intoKey: 77_200, heightPt: 106)))
    add(Scenario(name: "C140", start: .reading(row: 100, offsetPt: 0), frames: 50).at(20, .move(.r(98), to: .after(.r(103)))))
    add(Scenario(name: "C74", start: .reading(row: 100, offsetPt: 0), frames: 50).at(20, .delete([.r(102)])))
    add(Scenario(name: "C75", start: .reading(row: 105, offsetPt: 100), frames: 50).at(20, .delete([.r(105)])))
    add(Scenario(name: "C76", start: .held(row: 150, placement: .center), frames: 50).at(5, .delete([.r(150)])))
    add(Scenario(name: "C78", start: .pinned, frames: 50).at(4, .delete([.r(299)])))
    do {
        let dated = World.w300d()
        let first = dated.history.firstIndex { $0.key == 1_096 }!
        add(Scenario(name: "C72", world: dated, start: .reading(row: first, offsetPt: 0), frames: 50).at(20, .insert(count: 1, heightPt: 30, at: .before(.r(95)))))
        var adWorld = World.w300()
        adWorld.history.append(WorldRow(key: 990_000, heightPt: 120, flags: [.sponsored], order: HistoryOrder(major: 1_800_000_000)))
        adWorld.loaded = 0..<adWorld.history.count
        add(Scenario(name: "C79", world: adWorld, start: .pinned, frames: 40).at(5, .incoming(heightPt: 70)))
        var zeroWorld = World.w300(); zeroWorld.history[100].heightPt = 0
        add(Scenario(name: "C83", world: zeroWorld, start: .reading(row: 101, offsetPt: 0), frames: 40).at(20, .grow(.r(99), byPt: 20, at: .end, byUser: false)))
    }
    add(Scenario(name: "C99", start: .reading(row: 100, offsetPt: 40), frames: 50).at(20, .reflow(rows: .all, factor: 1.5)))
    add(Scenario(name: "C53", world: .w300(loaded: 50..<250), start: .reading(row: 150, offsetPt: 20), frames: 40).at(20, .replaceWindow(rows: 40..<260)))

    add(Scenario(name: "C85", start: .held(row: 150, placement: .center), frames: 40).at(5, .input(.wheel(lines: -2))))
    add(Scenario(name: "C47", start: .pinned, frames: 60).at(3, .input(.wheel(lines: 0))).at(5, .incoming(heightPt: 90)))
    add(Scenario(name: "release", start: .pinned, frames: 60).at(3, .input(.wheel(lines: -4))).at(30, .incoming(heightPt: 90)).at(32, .incoming(heightPt: 60)))
    add(Scenario(name: "C95", start: .reading(row: 296, offsetPt: 0), frames: 80).at(3, .input(.wheel(lines: 60))).at(40, .incoming(heightPt: 80)))
    add(Scenario(name: "C94", start: .reading(row: 110, offsetPt: 0), frames: 60).at(2, .jump(.r(105), JumpSpec())).at(14, .input(.wheel(lines: 0))))
    add(Scenario(name: "C127", start: .pinned, frames: 40).at(2, .jump(.r(100), JumpSpec())).at(3, .input(.wheel(lines: 0))))
    add(Scenario(name: "C39", world: .w300(loaded: 200..<300), start: .pinned, frames: 40).at(2, .jumpUnloaded(historyIndex: 50, JumpSpec())).at(4, .input(.wheel(lines: -1))))

    add(Scenario(name: "C119", start: .reading(row: 108, offsetPt: 0), frames: 200).at(2, .jump(.r(104), JumpSpec())).at(60, .grow(.r(104), byPt: 30, at: .end, byUser: false)))
    add(Scenario(name: "C122", start: .reading(row: 108, offsetPt: 0), frames: 200).at(2, .jump(.r(104), JumpSpec())).at(60, .jump(.r(110), JumpSpec())))
    add(Scenario(name: "C123", start: .reading(row: 108, offsetPt: 0), frames: 200).at(2, .jump(.r(104), JumpSpec())).at(60, .jump(.r(104), JumpSpec(skipsWhenFullyVisible: true))))
    add(Scenario(name: "hl_delete", start: .reading(row: 108, offsetPt: 0), frames: 120).at(2, .jump(.r(104), JumpSpec())).at(70, .delete([.r(104)])))
    add(Scenario(name: "hl_rename", start: .reading(row: 108, offsetPt: 0), frames: 120).at(2, .jump(.r(104), JumpSpec())).at(70, .rename(.r(104), toKey: 66_104)))
    add(Scenario(name: "C129", start: .reading(row: 200, offsetPt: 0), frames: 200).at(2, .jump(.r(195), JumpSpec(highlight: nil))).at(60, .toNewest).at(130, .keepInPlace(.r(299))))

    add(Scenario(name: "C14", start: .reading(row: 100, offsetPt: 0), frames: 50).at(20, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
    add(Scenario(name: "C102", start: .held(row: 150, placement: .top(gapPx: 0)), frames: 60).at(5, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
    add(Scenario(name: "C101", start: .reading(row: 100, offsetPt: 0), frames: 40).at(20, .viewport(heightPt: 700)))
    add(Scenario(name: "C103_pinned", start: .pinned, frames: 60).at(5, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25))))
    add(Scenario(name: "C103_reading", start: .reading(row: 100, offsetPt: 0), frames: 60).at(20, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25))))
    add(Scenario(name: "C150", start: .held(row: 150, placement: .minimalVisible), frames: 60).at(5, .insets(topPt: nil, bottomPt: 600, curve: .easeOut(duration: 0.25))))
    add(Scenario(name: "C106", start: .reading(row: 100, offsetPt: 0), frames: 40).at(20, .scale(1)).at(30, .grow(.r(98), byPt: 20, at: .end, byUser: false)))
    add(Scenario(name: "held_scale", start: .held(row: 150, placement: .top(gapPx: 0)), frames: 40).at(5, .scale(1)).at(15, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
    add(Scenario(name: "C93", world: .w300(loaded: 100..<200), start: .reading(row: 103, offsetPt: 0), frames: 40))
    add(Scenario(name: "C56", world: .w300(loaded: 180..<250), start: .reading(row: 230, offsetPt: 0), frames: 120)
        .at(5, .input(.wheel(lines: -80))).at(30, .input(.wheel(lines: -80))).at(55, .input(.wheel(lines: -80))))
    var reduced = PositionConfiguration(); reduced.motion = .reduced
    add(Scenario(name: "C139", start: .reading(row: 110, offsetPt: 0), frames: 40)
        .at(2, .jump(.r(104), JumpSpec())).at(10, .grow(.r(103), byPt: 30, at: .end, byUser: false)), reduced)

    func lifted(_ frames: Int = 60) -> Scenario {
        Scenario(name: "prompt", start: .pinned, frames: frames).at(2, .incoming(heightPt: 60), .promptHold(.key(800_001), gapPt: 0))
    }
    func streaming(_ s: Scenario, from start: Int, to end: Int, step: Int = 1, byPt g: Double = 10) -> Scenario {
        var copy = s.at(start, .incoming(heightPt: 40))
        for f in stride(from: start + 1, through: end, by: step) { copy = copy.at(f, .grow(.key(800_002), byPt: g, at: .end, byUser: false)) }
        return copy
    }
    add(lifted())
    add(streaming(lifted(140), from: 60, to: 100))
    add(streaming(lifted(240), from: 60, to: 170, byPt: 12))
    add(streaming(lifted(220), from: 60, to: 160, step: 2, byPt: 10).at(80, .input(.wheel(lines: -3))))
    add(streaming(lifted(160), from: 60, to: 110, step: 2, byPt: 6)
        .at(75, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25)))
        .at(95, .insets(topPt: nil, bottomPt: 720, curve: .easeOut(duration: 0.25))))
    add(streaming(lifted(120), from: 60, to: 100, step: 2, byPt: 6).at(70, .rename(.key(800_001), toKey: 900_001)))
    add(streaming(lifted(160), from: 60, to: 130, step: 2, byPt: 6).at(80, .hide).at(110, .show))

    add(Scenario(name: "everything_26", start: .pinned, frames: 75).at(31, .grow(.newest, byPt: 4, at: .end, byUser: false)).at(43, .insert(count: 1, heightPt: 210, at: .after(.r(228)))).at(47, .rename(.r(221), toKey: 700_001)))
    add(Scenario(name: "readingUpdates_27", start: .pinned, frames: 40).at(2, .insert(count: 3, heightPt: 31, at: .after(.r(299)))).at(3, .grow(.r(299), byPt: 126, at: .whole, byUser: false), .delete([.r(299)])))
    add(Scenario(name: "navigationStorm_89", world: .w300(top: 142), start: .held(row: 160, placement: .center), frames: 200)
        .at(133, .jump(.r(131), JumpSpec(placement: .minimalVisible, highlight: nil, skipsWhenFullyVisible: false)))
        .at(134, .keepInPlace(.r(297)), .keepInPlace(.r(229))))
    add(Scenario(name: "partialWindow_2039", world: .w300(loaded: 83..<143, top: 174), start: .held(row: 95, placement: .center), frames: 160)
        .at(39, .jumpUnloaded(historyIndex: 197, JumpSpec(highlight: nil))).at(63, .jumpUnloaded(historyIndex: 244, JumpSpec())).at(75, .jump(.r(132), JumpSpec())))
    add(Scenario(name: "pinnedArrivals_4053", world: .w300(top: 52), start: .pinned, frames: 70)
        .at(19, .input(.wheel(lines: 1))).at(21, .grow(.r(298), byPt: 61, at: .whole, byUser: false))
        .at(33, .insets(topPt: 139, bottomPt: 589, curve: nil), .delete([.r(299)])))

    for profile in FuzzProfile.allCases {
        for seed: UInt64 in 1...8 { add(FuzzStreams.scenario(profile: profile, seed: seed)) }
    }
    for (s, c) in list { ScenarioEmitter(s, c, out).run() }
}

let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : "extreme"
let out = Out()
switch mode {
case "extreme": runExtreme(out)
case "large": runLarge(out)
case "scenarios": runScenarios(out)
case "random_geo":
    let first = UInt64(args[2])!, count = UInt64(args[3])!, steps = Int(args[4])!
    for seed in first..<(first + count) { runRandomGeoSeed(seed, steps: steps, dumpStep: nil, out) }
case "dump_geo":
    let seed = UInt64(args[2])!, target = Int(args[3])!
    runRandomGeoSeed(seed, steps: target + 1, dumpStep: target, out)
case "random_engine":
    let first = UInt64(args[2])!, count = UInt64(args[3])!, steps = Int(args[4])!
    for seed in first..<(first + count) { runRandomEngineSeed(seed, steps: steps, dumpStep: nil, out) }
case "dump_engine":
    let seed = UInt64(args[2])!, target = Int(args[3])!
    runRandomEngineSeed(seed, steps: target + 1, dumpStep: target, out)
default:
    fputs("unknown mode \(mode)\n", stderr); exit(1)
}
out.flush()
'''


def build_both(tmp: Path):
    swift_files = sorted(str(p) for p in SWIFT_SRC.glob("*.swift"))
    support_files = sorted(str(p) for p in SWIFT_SUPPORT.glob("*.swift"))
    driver_swift = tmp / "main.swift"
    driver_swift.write_text(SWIFT_DRIVER)
    swift_bin = tmp / "swift_diff"
    subprocess.run(
        [
            "swiftc",
            "-O",
            "-j",
            "6",
            "-enable-testing",
            "-module-name",
            "ChatHistoryPosition",
            "-emit-library",
            "-emit-module",
            "-emit-module-path",
            str(tmp / "ChatHistoryPosition.swiftmodule"),
            "-o",
            str(tmp / "libChatHistoryPosition.dylib"),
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
            "-lChatHistoryPosition",
            "-Xlinker",
            "-rpath",
            "-Xlinker",
            str(tmp),
            "-o",
            str(swift_bin),
            *support_files,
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
            "telegram-chat-position",
            "--example",
            "position_diff",
            "-j",
            "6",
        ],
        env=env,
        check=True,
    )
    rust_bin = target_dir / "release" / "examples" / "position_diff"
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


def compare_direct(swift_bin: Path, rust_bin: Path, mode: str) -> int:
    s_lines = subprocess.check_output([str(swift_bin), mode], text=True).splitlines()
    r_lines = subprocess.check_output([str(rust_bin), mode], text=True).splitlines()
    if len(s_lines) != len(r_lines):
        print(f"DIFFERENCE mode={mode} line count Swift={len(s_lines)} Rust={len(r_lines)}")
        sys.exit(1)
    for i, (sl, rl) in enumerate(zip(s_lines, r_lines)):
        if sl != rl:
            sp = sl.split(" ", 2)
            rp = rl.split(" ", 2)
            if len(sp) == 3 and len(rp) == 3:
                print_field_diff(sp[0], sp[1], sp[2], rp[2])
            else:
                k, sv = sl.split(" ", 1)
                _, rv = rl.split(" ", 1)
                print_field_diff(k, i, sv, rv)
    return len(s_lines)


def compare_scenarios(swift_bin: Path, rust_bin: Path) -> int:
    raw = subprocess.check_output([str(swift_bin), "scenarios"], text=True).splitlines()
    cmds = []
    expected = []
    sessions = []
    cur_session = ""
    for line in raw:
        if line.startswith("CMD "):
            cmd = line[4:]
            cmds.append(cmd)
            if cmd.startswith("SESSION "):
                cur_session = cmd[8:]
                expected.append(cmd)
                sessions.append((cur_session, 0))
        elif line.startswith("EXP "):
            expected.append(line[4:])
            sessions.append((cur_session, len(expected)))
    rust_out = subprocess.check_output([str(rust_bin), "replay"], input="\n".join(cmds) + "\n", text=True).splitlines()
    if len(expected) != len(rust_out):
        print(f"DIFFERENCE scenarios line count Swift={len(expected)} Rust={len(rust_out)}")
        sys.exit(1)
    step = 0
    for (sess, _), sl, rl in zip(sessions, expected, rust_out):
        if sl != rl:
            print_field_diff(sess, step, sl, rl)
        step += 1
    return step


def compare_stream(swift_bin: Path, rust_bin: Path, mode: str, dump_mode: str, first_seed: int, num_seeds: int, steps: int) -> int:
    args = [mode, str(first_seed), str(num_seeds), str(steps)]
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
            s_dump = subprocess.check_output([str(swift_bin), dump_mode, seed, step], text=True)
            r_dump = subprocess.check_output([str(rust_bin), dump_mode, seed, step], text=True)
            print_field_diff(seed, step, s_dump, r_dump)
        count += 1
    s_rest = sp.stdout.read()
    r_rest = rp.stdout.read()
    sc = sp.wait()
    rc = rp.wait()
    if sc != 0 or rc != 0 or s_rest or r_rest:
        print(f"DIFFERENCE stream {mode} exit Swift={sc} Rust={rc}")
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
            lines.append("MODE random_geo 1 10 500")
            lines.extend(subprocess.check_output([str(swift_bin), "random_geo", "1", "10", "500"], text=True).splitlines())
            lines.append("MODE random_engine 1 10 500")
            lines.extend(subprocess.check_output([str(swift_bin), "random_engine", "1", "10", "500"], text=True).splitlines())
            record_path.write_text("\n".join(lines) + "\n")
            print(f"Recorded {len(lines)} lines ({record_path.stat().st_size} bytes) to {record_path}")
            return
        total = 0
        total += compare_direct(swift_bin, rust_bin, "extreme")
        total += compare_direct(swift_bin, rust_bin, "large")
        total += compare_scenarios(swift_bin, rust_bin)
        total += compare_stream(swift_bin, rust_bin, "random_geo", "dump_geo", 1, 50, 10_000)
        total += compare_stream(swift_bin, rust_bin, "random_engine", "dump_engine", 1, 100, 10_000)
        print(f"PASS chat-position: {total} steps compared (extreme, 0..100,000 rows, all scenarios + fuzz, 500k geo + 1M engine), 0 differences")


if __name__ == "__main__":
    main()
