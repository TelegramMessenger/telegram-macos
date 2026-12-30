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
    private var result = RunResult(), frame = -1, queued: [FixtureTransaction] = []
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
            apply(FixtureTransaction(ops: [.replaceWindow(world.loadedSpecs())], window: world.windowEdges, lines: world.lines, intents: [intent], cause: .opening))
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

    private func intent(_ kind: IntentKind) -> FixtureTransaction {
        let made = Intent(id: decider.mintIntentId(), kind: kind)
        remember(made)
        return FixtureTransaction(intents: [made], cause: .history)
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

    private func edit(_ ops: [RowOp], cause: TransactionCause = .history) -> FixtureTransaction {
        server.record(ops); return FixtureTransaction(ops: ops, cause: cause)
    }

    private func jump(_ target: JumpTarget, spec: JumpSpec) -> FixtureTransaction {
        intent(.jump(Jump(target: target, placement: spec.placement, rect: spec.rect, animated: spec.animated,
                          highlight: spec.highlight.map { HighlightRequest(kind: $0) }, skipsWhenFullyVisible: spec.skipsWhenFullyVisible)))
    }

    private func transaction(for event: ScenarioEvent) -> FixtureTransaction? {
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
        case .rename(let ref, let to):
            guard let k = key(ref) else { return nil }
            server.rename(k, to: RowKey(to))
            guard let i = sim.geometry.index(of: k) else { return FixtureTransaction() }
            var row = sim.geometry.row(i)
            row.key = RowKey(to)
            return FixtureTransaction(ops: [.delete([k]), .insert([row], at: .index(i))])
        case .move(let ref, let spec):
            guard let k = key(ref), let point = insertPoint(spec) else { return nil }
            return edit([.move(k, to: point)])
        case .replaceWindow(let rows): return FixtureTransaction(ops: [.replaceWindow(server.setLoaded(rows))], window: server.windowEdges, cause: .remainder)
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
        case .insets(let top, let bottom, _):
            var lines = sim.lines
            if let top { lines.topPx = scale.px(top) }
            if let bottom { lines.bottomPx = scale.px(bottom) }
            return FixtureTransaction(lines: lines, cause: .insets)
        case .viewport(let height):
            var lines = sim.lines; let delta = scale.px(height) - lines.viewportPx
            lines.viewportPx += delta; lines.bottomPx += delta
            return FixtureTransaction(lines: lines, cause: .insets)
        case .scale(let factor):
            let o = sim.lines, n = PixelScale(factor: factor)
            return FixtureTransaction(lines: Lines(viewportPx: o.scale.rescale(o.viewportPx, to: n), topPx: o.scale.rescale(o.topPx, to: n),
                                                    bottomPx: o.scale.rescale(o.bottomPx, to: n), restGapPx: o.scale.rescale(o.restGapPx, to: n),
                                                    topClearancePx: o.scale.rescale(o.topClearancePx, to: n), scale: n), cause: .scale)
        case .reSetLocation: return lastLocationIntent.map { FixtureTransaction(intents: [$0], cause: .history) }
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

    private func pageDirections(in parts: [FixtureTransaction]) -> [PageDirection] {
        parts.compactMap { $0.cause == .pageOlder ? .older : ($0.cause == .pageNewer ? .newer : nil) }
    }

    static func merge(_ parts: [FixtureTransaction]) -> FixtureTransaction {
        var merged = FixtureTransaction(animated: false)
        for part in parts {
            merged.ops += part.ops; merged.intents += part.intents; merged.resolutions += part.resolutions
            if let lines = part.lines { merged.lines = lines }
            if part.allowArrivals { merged.allowArrivals = true }
            if let window = part.window { merged.window = window }
            if merged.cause == .history || merged.cause == .loading { merged.cause = part.cause }
            merged.animated = merged.animated || part.animated
        }
        return merged
    }

    private func anchorBeforeOps(of key: RowKey, pointPx: Px, in transaction: FixtureTransaction?) -> (key: RowKey, pointPx: Px)? {
        guard let transaction, !transaction.ops.isEmpty else { return (key, pointPx) }
        var height = sim.geometry.row(of: key)?.heightPx
        var steps: [LocationInverse] = []
        for op in transaction.ops {
            switch op {
            case .insert(let specs, _):
                if let spec = specs.first(where: { $0.key == key }) { height = spec.heightPx }
            case .delete(let removed):
                if removed.contains(key) { height = nil }
            case .update(let k, let heightPx, let location, _) where k == key:
                guard let old = height else { continue }
                let stored = RowSpec.storableHeight(heightPx)
                steps.append(LocationInverse(location: location, oldHeightPx: old, newHeightPx: stored))
                height = stored
            case .replaceWindow(let specs):
                let next = specs.first { $0.key == key }?.heightPx
                if let old = height, let next, old != next {
                    steps.append(LocationInverse(location: .whole, oldHeightPx: old, newHeightPx: next))
                }
                height = next
            default: break
            }
        }
        var point = Double(pointPx)
        for inv in steps.reversed() {
            if inv.collapses(point) { return nil }
            let old = inv.oldPoint(point)
            if abs(Double(inv.mappedPoint(Px(old.rounded()))) - point) > 1 { return nil }
            point = old
        }
        return (key, Px(point.rounded()))
    }

    private func apply(_ transaction: FixtureTransaction) {
        let snapshot = sim.snapshot(at: sim.clock.now)
        commit(decider.apply(transaction, snapshot: snapshot, sim: sim), transaction: transaction, reference: referee?.apply(transaction, snapshot: snapshot))
    }

    private func handle(_ event: PositionEvent) {
        let snapshot = sim.snapshot(at: sim.clock.now)
        let reference = referee?.handle(event, snapshot: snapshot), decision = decider.handle(event, snapshot: snapshot)
        if case .frame = event, decision.offsetPx == sim.modelOffsetPx, decision.mode == sim.mode, decision.highlights.isEmpty, decision.ended.isEmpty,
           decision.timers.isEmpty, decision.requests.isEmpty, case .none = decision.navigation { return }
        commit(decision, transaction: nil, reference: reference)
    }

    private func commit(_ decision: Decision, transaction: FixtureTransaction?, reference proposed: ReferenceDecision?) {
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

    static func touchedKeys(_ transaction: FixtureTransaction?) -> [RowKey] {
        var keys: [RowKey] = []
        for op in transaction?.ops ?? [] {
            switch op {
            case .insert(let specs, let p):
                keys += specs.map(\.key)
                if case .after(let k) = p { keys.append(k) } else if case .before(let k) = p { keys.append(k) }
            case .delete(let removed): keys += removed
            case .update(let k, _, _, _): keys.append(k)
            case .move(let k, let p):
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
