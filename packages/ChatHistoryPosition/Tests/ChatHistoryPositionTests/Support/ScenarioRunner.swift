import Foundation
@testable import ChatHistoryPosition

struct HighlightStartRecord: Hashable {
    var id: IntentId
    var key: RowKey
    var frame: Int
    var startedAt: Double
}

struct RunResult {
    var samples: [FrameSample] = []
    var records: [TransactionRecord] = []
    var decisions: [(decision: Decision, frame: Int)] = []
    var violations: [Violation] = []
    var navigationEnds: [(end: NavigationEnd, frame: Int)] = []
    var highlightStarts: [HighlightStartRecord] = []
    var intents: [(intent: Intent, frame: Int)] = []
    var checksByInvariant: [InvariantId: Int] = [:]

    var checks: Int { checksByInvariant.values.reduce(0, +) }
    var worstBlankPt: Double { samples.map(\.blankPt).max() ?? 0 }
    func sample(_ frame: Int) -> FrameSample? { samples.last { $0.frame == frame && $0.phase == .frame } }
    func row(_ key: RowKey, at frame: Int) -> RowSample? { sample(frame)?.row(key.raw) }
    func mode(at frame: Int) -> ModeSummary? { sample(frame)?.mode }
    func displacement(_ key: RowKey, frames: ClosedRange<Int>) -> Double? {
        guard let a = row(key, at: frames.lowerBound), let b = row(key, at: frames.upperBound) else { return nil }
        return b.presentedTopPt - a.presentedTopPt
    }
    var jumpIds: [IntentId] { intents.compactMap { if case .jump = $0.intent.kind { return $0.intent.id } else { return nil } } }
    func landingFrame(of jump: Int) -> Int? {
        let ids = jumpIds
        return jump < ids.count ? navigationEnds.first { $0.end.id == ids[jump] && $0.end.landed }?.frame : nil
    }
}

final class ScenarioRunner {
    let scenario: Scenario, sim: PositionSim, server: HistoryServer, oracle: HistoryPositionOracle
    private let decider: PositionEngine, referee: ContractReferee?
    private var result = RunResult(), frame = -1, queued: [PositionTransaction] = []
    private var anchor: (key: RowKey, pointPx: Px)?, lastLocationIntent: Intent?, mintedKeys: Int64 = 800_000, inFlightPages: [PageDirection] = []

    init(_ scenario: Scenario, decider: PositionEngine, referee: ContractReferee? = nil, oracle: HistoryPositionOracle = HistoryPositionOracle()) {
        self.scenario = scenario; self.decider = decider; self.referee = referee; self.oracle = oracle
        sim = PositionSim(world: scenario.world, clock: VirtualClock(start: PositionTime(seconds: 1_000 - VirtualClock.frame)))
        server = HistoryServer(world: scenario.world)
        sim.onEvent = { [weak self] in self?.handle($0) }
    }

    func run() -> RunResult {
        start()
        for f in 0..<scenario.frames {
            frame = f; sim.beginFrame(f)
            queued.append(contentsOf: server.deliverDue(frame: f))
            for event in scenario.events[f] ?? [] { dispatch(event) }
            drain()
            sim.stepInput()
            if sim.isInputActive { handle(.frame) }
            observe(annotated(sim.endFrame(anchor: anchor)))
        }
        result.violations = oracle.finish(); result.checksByInvariant = oracle.checksByInvariant
        return result
    }

    private func start() {
        let world = scenario.world
        func open(_ placement: OpeningPlacement, highlight: HighlightRequest? = nil) {
            let intent = Intent(id: decider.mintIntentId(), kind: .open(Opening(placement: placement, highlight: highlight)))
            remember(intent)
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
    }

    private func key(_ ref: RowRef) -> RowKey? {
        switch ref {
        case .r(let index): return index < scenario.world.history.count ? RowKey(scenario.world.history[index].key) : nil
        case .key(let raw): return RowKey(raw)
        case .newest: return sim.keys.last
        }
    }

    private func remember(_ intent: Intent) {
        result.intents.append((intent, frame))
        if case .open = intent.kind { lastLocationIntent = intent } else if case .jump = intent.kind { lastLocationIntent = intent }
    }

    private func intent(_ kind: IntentKind) -> PositionTransaction {
        let made = Intent(id: decider.mintIntentId(), kind: kind)
        remember(made)
        return PositionTransaction(intents: [made], cause: .history)
    }

    private func location(_ spec: LocationSpec) -> ChangeLocation {
        switch spec { case .end: .end; case .start: .start; case .at(let y): .at(sim.lines.scale.px(y)); case .whole: .whole }
    }

    private func insertPoint(_ spec: InsertSpec) -> InsertPoint? {
        switch spec {
        case .before(let ref): return key(ref).flatMap { sim.geometry.topPx(of: $0) != nil ? .before($0) : nil }
        case .after(let ref): return key(ref).flatMap { sim.geometry.topPx(of: $0) != nil ? .after($0) : nil }
        }
    }

    private func edit(_ ops: [RowOp], cause: TransactionCause = .history) -> PositionTransaction {
        server.record(ops); return PositionTransaction(ops: ops, cause: cause)
    }

    private func jump(_ target: JumpTarget, spec: JumpSpec) -> PositionTransaction {
        intent(.jump(Jump(target: target, placement: spec.placement, rect: spec.rect, animated: spec.animated,
                          highlight: spec.highlight.map { HighlightRequest(kind: $0) }, skipsWhenFullyVisible: spec.skipsWhenFullyVisible)))
    }

    private func transaction(for event: ScenarioEvent) -> PositionTransaction? {
        let scale = sim.lines.scale
        switch event {
        case .insert(let count, let height, let spec):
            guard let point = insertPoint(spec) else { return nil }
            let specs = (0..<count).map { i -> RowSpec in
                mintedKeys += 1
                return RowSpec(key: RowKey(mintedKeys), heightPx: scale.heightPx(height), order: HistoryOrder(major: 0, minor: Int32(i)))
            }
            return edit([.insert(specs, at: point)])
        case .incoming(let height): mintedKeys += 1; return server.incoming(key: mintedKeys, heightPt: height)
        case .delete(let refs): return edit([.delete(refs.compactMap(key))])
        case .grow(let ref, let by, let at, let byUser):
            guard let k = key(ref), let h = sim.geometry.row(of: k)?.heightPx else { return nil }
            return edit([.update(k, heightPx: h + scale.px(by), location: location(at), byUser: byUser)])
        case .setHeight(let ref, let pt, let at):
            return key(ref).map { edit([.update($0, heightPx: scale.heightPx(pt), location: location(at), byUser: false)]) }
        case .rename(let ref, let to): return key(ref).map { edit([.rename($0, to: RowKey(to))]) }
        case .regroup(let refs, let into, let height):
            let members = refs.compactMap(key)
            guard let first = members.first, let index = server.index(of: first) else { return nil }
            return edit([.regroup(members, into: RowSpec(key: RowKey(into), heightPx: scale.heightPx(height), order: server.history[index].order), location: .whole)])
        case .move(let ref, let spec):
            guard let k = key(ref), let point = insertPoint(spec) else { return nil }
            return edit([.move(k, to: point)])
        case .replaceWindow(let rows): return PositionTransaction(ops: [.replaceWindow(server.setLoaded(rows))], window: server.windowEdges, cause: .remainder)
        case .reflow(let selection, let factor):
            let keys: [RowKey] = { switch selection { case .all: return sim.keys; case .rows(let refs): return refs.compactMap(key) } }()
            return edit(keys.compactMap { k in sim.geometry.row(of: k).map { .update(k, heightPx: Px((Double($0.heightPx) * factor).rounded()), location: .reflow, byUser: false) } }, cause: .width)
        case .jump(let ref, let spec): return key(ref).map { jump(.loaded($0), spec: spec) }
        case .jumpUnloaded(let index, let spec): return jump(.unloaded(HistoryRef(raw: UInt64(max(0, index)))), spec: spec)
        case .goDown: return intent(.goDown)
        case .toNewest: return intent(.toNewest(ToNewest(animated: true, reason: .other)))
        case .toOldest: return intent(.toOldest(animated: true))
        case .reselect: return intent(.reselect)
        case .keepInPlace(let ref): return key(ref).map { intent(.keepInPlace($0)) }
        case .promptHold(let ref, let gap): return key(ref).map { intent(.promptHold($0, gapPx: scale.px(gap))) }
        case .insets(let top, let bottom, let curve):
            var lines = sim.lines
            if let top { lines.topPx = scale.px(top) }
            if let bottom { lines.bottomPx = scale.px(bottom) }
            return PositionTransaction(lines: lines, linesCurve: curve, cause: .insets)
        case .viewport(let height):
            var lines = sim.lines; let delta = scale.px(height) - lines.viewportPx
            lines.viewportPx += delta; lines.bottomPx += delta
            return PositionTransaction(lines: lines, cause: .insets)
        case .scale(let factor):
            let o = sim.lines, n = PixelScale(factor: factor)
            return PositionTransaction(lines: Lines(viewportPx: o.scale.rescale(o.viewportPx, to: n), topPx: o.scale.rescale(o.topPx, to: n),
                                                    bottomPx: o.scale.rescale(o.bottomPx, to: n), restGapPx: o.scale.rescale(o.restGapPx, to: n),
                                                    topClearancePx: o.scale.rescale(o.topClearancePx, to: n), scale: n), cause: .scale)
        case .reSetLocation: return lastLocationIntent.map { PositionTransaction(intents: [$0], cause: .history) }
        case .input, .hide, .show: return nil
        }
    }

    private func dispatch(_ event: ScenarioEvent) {
        switch event {
        case .input(let input): drain(); sim.input(input)
        case .hide: drain(); sim.setVisible(false); handle(.visibility(false))
        case .show: drain(); sim.setVisible(true); handle(.visibility(true))
        default: if let t = transaction(for: event) { queued.append(t); if !scenario.coalescesPerFrame { drain() } }
        }
    }

    private func drain() {
        guard !queued.isEmpty else { return }
        let parts = queued; queued.removeAll()
        inFlightPages = pageDirections(in: parts); defer { inFlightPages = [] }
        if scenario.coalescesPerFrame { apply(Self.merge(parts)) } else { for part in parts { apply(part) } }
    }

    private func pageDirections(in parts: [PositionTransaction]) -> [PageDirection] {
        parts.compactMap { $0.cause == .pageOlder ? .older : ($0.cause == .pageNewer ? .newer : nil) }
    }

    static func merge(_ parts: [PositionTransaction]) -> PositionTransaction {
        var merged = PositionTransaction(), allInstant = true, curve: TransactionAnimation?
        for part in parts {
            merged.ops += part.ops; merged.intents += part.intents; merged.resolutions += part.resolutions
            if let lines = part.lines { merged.lines = lines; merged.linesCurve = part.linesCurve }
            if let window = part.window { merged.window = window }
            if merged.cause == .history || merged.cause == .loading { merged.cause = part.cause }
            if part.animation != .instant { allInstant = false }
            if curve == nil, case .curve = part.animation { curve = part.animation }
        }
        merged.animation = allInstant && !parts.isEmpty ? .instant : (curve ?? .structural)
        return merged
    }

    private enum AnchorStep {
        case reshape(RowKey, LocationInverse), rename(RowKey, RowKey), regroup([(key: RowKey, heightPx: Px)], RowKey, LocationInverse)
    }

    private func anchorBeforeOps(of key: RowKey, pointPx: Px, in transaction: PositionTransaction?) -> (key: RowKey, pointPx: Px)? {
        let ops = transaction?.ops ?? []
        guard !ops.isEmpty else { return (key, pointPx) }
        var keys = sim.keys
        var heights = Dictionary(uniqueKeysWithValues: sim.geometry.rows.map { ($0.key, $0.heightPx) })
        var steps: [AnchorStep] = []
        for op in ops {
            switch op {
            case .insert(let specs, let point):
                keys.insert(contentsOf: specs.map(\.key), at: point.referenceIndex(in: keys.indices) { keys.firstIndex(of: $0) })
                for spec in specs { heights[spec.key] = spec.heightPx }
            case .delete(let removed): let gone = Set(removed); keys.removeAll { gone.contains($0) }
            case .update(let k, let heightPx, let location, _):
                guard keys.contains(k), let old = heights[k] else { continue }
                let stored = RowSpec.storableHeight(heightPx)
                steps.append(.reshape(k, LocationInverse(location: location, oldHeightPx: old, newHeightPx: stored)))
                heights[k] = stored
            case .rename(let k, let newKey):
                guard let i = keys.firstIndex(of: k), !keys.contains(newKey) else { continue }
                keys[i] = newKey; heights[newKey] = heights[k]; steps.append(.rename(k, newKey))
            case .regroup(let members, let spec, let location):
                let indices = members.compactMap { keys.firstIndex(of: $0) }.sorted()
                guard let first = indices.first else { continue }
                let run = indices.map { (key: keys[$0], heightPx: heights[keys[$0]] ?? 0) }
                steps.append(.regroup(run, spec.key, LocationInverse(location: location, oldHeightPx: run.reduce(0) { $0 + $1.heightPx }, newHeightPx: spec.heightPx)))
                for i in indices.reversed() { keys.remove(at: i) }
                keys.insert(spec.key, at: first); heights[spec.key] = spec.heightPx
            case .replaceWindow(let specs):
                let present = Set(keys)
                for spec in specs {
                    if present.contains(spec.key), let old = heights[spec.key], old != spec.heightPx {
                        steps.append(.reshape(spec.key, LocationInverse(location: .whole, oldHeightPx: old, newHeightPx: spec.heightPx)))
                    }
                    heights[spec.key] = spec.heightPx
                }
                keys = specs.map(\.key)
            case .move(let k, let point, _):
                guard let i = keys.firstIndex(of: k) else { continue }
                keys.remove(at: i)
                keys.insert(k, at: point.referenceIndex(in: keys.indices) { keys.firstIndex(of: $0) })
            case .setFlags: break
            }
        }
        var current = key, point = Double(pointPx)
        for step in steps.reversed() {
            switch step {
            case .reshape(let k, let inv) where k == current:
                if inv.collapses(point) { return nil }
                let old = inv.oldPoint(point)
                if abs(Double(inv.location.map(pointPx: Px(old.rounded()), oldHeightPx: inv.oldHeightPx, newHeightPx: inv.newHeightPx)) - point) > 1 { return nil }
                point = old
            case .rename(let from, let to) where to == current: current = from
            case .regroup(let members, let into, let inv) where into == current:
                guard let last = members.last else { break }
                let run = inv.oldPoint(point)
                var holder = (key: last.key, offset: Double(members.dropLast().reduce(Px(0)) { $0 + $1.heightPx })), offset = 0.0
                for member in members {
                    let h = Double(member.heightPx)
                    if run < offset + h { holder = (member.key, offset); break }
                    offset += h
                }
                current = holder.key; point = run - holder.offset
            default: break
            }
        }
        return (current, Px(point.rounded()))
    }

    private func apply(_ transaction: PositionTransaction) {
        let snapshot = sim.snapshot(at: sim.clock.now)
        commit(decider.apply(transaction, snapshot: snapshot), transaction: transaction, reference: referee?.apply(transaction, snapshot: snapshot))
    }

    private func handle(_ event: PositionEvent) {
        let snapshot = sim.snapshot(at: sim.clock.now)
        let reference = referee?.handle(event, snapshot: snapshot), decision = decider.handle(event, snapshot: snapshot)
        if case .frame = event, decision.offsetPx == sim.modelOffsetPx, decision.mode == sim.mode, decision.highlights.isEmpty, decision.ended.isEmpty,
           decision.timers.isEmpty, decision.requests.isEmpty, case .none = decision.navigation { return }
        commit(decision, transaction: nil, reference: reference)
    }

    private func commit(_ decision: Decision, transaction: PositionTransaction?, reference proposed: ReferenceDecision?) {
        let anchors: (before: (key: RowKey, pointPx: Px)?, after: (key: RowKey, pointPx: Px)?) = {
            if case .point(let a) = decision.anchor, let before = anchorBeforeOps(of: a.key, pointPx: a.pointPx, in: transaction) { return (before, (a.key, a.pointPx)) }
            return (nil, nil)
        }()
        let touched = Self.touchedKeys(transaction)
        let before = annotated(sim.sample(.beforeUpdate, frame: frame, anchor: anchors.before, including: touched))
        observe(before)
        sim.apply(decision, publish: transaction, frame: frame)
        let reference = proposed.map { referee?.refine($0, decision: decision, before: before, anchor: anchors.after, sim: sim) ?? $0 }
        for request in decision.requests { server.handle(request, frame: frame) }
        for end in decision.ended { result.navigationEnds.append((end, frame)) }
        for command in decision.highlights {
            if case .start(let s) = command { result.highlightStarts.append(HighlightStartRecord(id: s.id, key: s.key, frame: frame, startedAt: s.startedAt.seconds)) }
        }
        result.records.append(sim.lastRecord)
        result.decisions.append((decision, frame))
        oracle.observe(sim.lastRecord, reference: reference)
        anchor = anchors.after
        observe(annotated(sim.sample(.afterUpdate, frame: frame, anchor: anchors.after, including: touched)))
    }

    static func touchedKeys(_ transaction: PositionTransaction?) -> [RowKey] {
        var keys: [RowKey] = []
        for op in transaction?.ops ?? [] {
            switch op {
            case .insert(let specs, let p):
                keys += specs.map(\.key)
                if case .after(let k) = p { keys.append(k) } else if case .before(let k) = p { keys.append(k) }
            case .delete(let removed): keys += removed
            case .update(let k, _, _, _), .setFlags(let k, _): keys.append(k)
            case .rename(let k, let to): keys += [k, to]
            case .regroup(let members, let spec, _): keys += members + [spec.key]
            case .move(let k, let p, _):
                keys.append(k)
                if case .after(let n) = p { keys.append(n) } else if case .before(let n) = p { keys.append(n) }
            case .replaceWindow: break
            }
        }
        return keys
    }

    private func annotated(_ sample: FrameSample) -> FrameSample {
        var copy = sample; copy.pagesOutstanding = server.outstandingPages + inFlightPages + pageDirections(in: queued); return copy
    }

    private func observe(_ sample: FrameSample) { result.samples.append(sample); oracle.observe(sample) }
}
