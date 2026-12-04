import Foundation
import ChatHistoryPosition

public protocol PositionDecider: AnyObject {
    func mintIntentId() -> IntentId
    func mintLockId() -> LockId
    func apply(_ transaction: PositionTransaction, snapshot: Snapshot) -> Decision
    func handle(_ event: PositionEvent, snapshot: Snapshot) -> Decision
}

public protocol PositionReferee: AnyObject {
    func apply(_ transaction: PositionTransaction, snapshot: Snapshot) -> ReferenceDecision
    func handle(_ event: PositionEvent, snapshot: Snapshot) -> ReferenceDecision
    func refine(_ reference: ReferenceDecision, decision: Decision, before: FrameSample, anchor: (key: RowKey, pointPx: Px)?, sim: PositionSim) -> ReferenceDecision
}

extension PositionReferee {
    public func refine(_ reference: ReferenceDecision, decision: Decision, before: FrameSample, anchor: (key: RowKey, pointPx: Px)?,
                       sim: PositionSim) -> ReferenceDecision {
        reference
    }
}

public struct HighlightStartRecord: Hashable {
    public var id: IntentId
    public var key: RowKey
    public var frame: Int
    public var startedAt: Double
}

public struct RunResult {
    public var samples: [FrameSample] = []
    public var records: [TransactionRecord] = []
    public var decisions: [DecisionRecord] = []
    public var violations: [Violation] = []
    public var events: [EventRecord] = []
    public var navigationEnds: [(end: NavigationEnd, frame: Int)] = []
    public var highlightStarts: [HighlightStartRecord] = []
    public var intents: [(intent: Intent, frame: Int)] = []
    public var checksByInvariant: [InvariantId: Int] = [:]

    public var checks: Int { checksByInvariant.values.reduce(0, +) }

    public var frameSamples: [FrameSample] { samples.filter { $0.phase == .frame } }

    public var teleports: Int {
        zip(samples, samples.dropFirst()).filter { abs($1.presentedOffsetPt - $0.presentedOffsetPt) > $1.heightPt }.count
    }

    public var blankFrames: Int { frameSamples.filter { $0.blankPt > 0 }.count }
    public var worstBlankPt: Double { samples.map { $0.blankPt }.max() ?? 0 }

    public func sample(_ frame: Int) -> FrameSample? {
        samples.last { $0.frame == frame && $0.phase == .frame }
    }

    public func row(_ key: RowKey, at frame: Int) -> RowSample? {
        sample(frame)?.row(key.raw)
    }

    public func displacement(_ key: RowKey, frames: ClosedRange<Int>) -> Double? {
        guard let a = row(key, at: frames.lowerBound), let b = row(key, at: frames.upperBound) else { return nil }
        return b.presentedTopPt - a.presentedTopPt
    }

    public func mode(at frame: Int) -> ModeSummary? {
        sample(frame)?.mode
    }

    public func landingFrame(of jump: Int) -> Int? {
        let jumps = intents.filter { if case .jump = $0.intent.kind { return true } else { return false } }
        guard jump < jumps.count else { return nil }
        let id = jumps[jump].intent.id
        return navigationEnds.first { $0.end.id == id && $0.end.landed }?.frame
    }
}

public final class ScenarioRunner: PositionEventSink {
    public let scenario: Scenario
    public let sim: PositionSim
    public let server: HistoryServer
    public let oracle: HistoryPositionOracle
    private let decider: PositionDecider
    private let referee: PositionReferee?
    private var result = RunResult()
    private var frame = -1
    private var queued: [PositionTransaction] = []
    private var anchor: (key: RowKey, pointPx: Px, screenYPx: Px?)?
    private var lastLocationIntent: Intent?
    private var lastJumpTarget: RowKey?
    private var lastLock: LockId?
    private var mintedKeys: Int64 = 800_000
    private var inFlightPages: [PageDirection] = []

    public init(_ scenario: Scenario, decider: PositionDecider, referee: PositionReferee? = nil, oracle: HistoryPositionOracle = HistoryPositionOracle()) {
        self.scenario = scenario
        self.decider = decider
        self.referee = referee
        self.oracle = oracle
        sim = PositionSim(world: scenario.world, options: scenario.options, clock: VirtualClock(start: PositionTime(seconds: 1_000 - VirtualClock.frame)))
        server = HistoryServer(world: scenario.world, pageAnswerFrames: scenario.options.pageAnswerFrames, preloadAnswerFrames: scenario.options.preloadAnswerFrames)
        sim.eventSink = self
    }

    public func run() -> RunResult {
        start()
        for f in 0..<scenario.frames {
            frame = f
            sim.beginFrame(f)
            queued.append(contentsOf: server.deliverDue(frame: f))
            for event in scenario.events[f] ?? [] {
                dispatch(event)
            }
            drain()
            sim.stepInput()
            if sim.isInputActive {
                handle(.frame)
            }
            let sample = sim.endFrame(anchor: anchor)
            observe(annotated(sample))
        }
        result.violations = oracle.finish()
        result.events = oracle.events
        result.checksByInvariant = oracle.checksByInvariant
        return result
    }

    private func start() {
        let world = scenario.world
        func open(_ placement: OpeningPlacement, highlight: HighlightRequest? = nil) {
            let intent = Intent(id: decider.mintIntentId(), kind: .open(Opening(placement: placement, highlight: highlight)))
            remember(intent)
            apply(PositionTransaction(ops: [.replaceWindow(world.loadedSpecs())], window: world.windowEdges, lines: world.lines,
                                      intents: [intent], cause: .opening))
        }
        switch scenario.start {
        case .open(let spec):
            switch spec {
            case .newest: open(.newest)
            case .unread(let row): open(.unread(divider: historyKey(row)))
            case .saved(let row, let distance): open(.saved(historyKey(row), distancePx: world.scale.px(distance), order: world.history[row].order))
            case .focus(let row, let rect): open(.focus(historyKey(row), rect), highlight: HighlightRequest(kind: .message))
            case .anchorOnly(let row): open(.anchorOnly(historyKey(row)))
            case .oldest: open(.oldest)
            }
        case .reading(let row, let offset):
            open(.saved(historyKey(row), distancePx: world.scale.px(-offset), order: world.history[row].order))
            sim.input(.wheel(lines: 0))
            sim.stepInput()
        case .pinned:
            open(.newest)
        case .held(let row, let placement):
            open(.newest)
            dispatch(.jump(.key(world.history[row].key), JumpSpec(placement: placement, animated: false, highlight: nil)))
            drain()
        }
    }

    private func historyKey(_ index: Int) -> RowKey {
        RowKey(scenario.world.history[index].key)
    }

    private func key(_ ref: RowRef) -> RowKey? {
        switch ref {
        case .r(let index): return index < scenario.world.history.count ? historyKey(index) : nil
        case .key(let raw): return RowKey(raw)
        case .newest: return sim.keys.last
        case .oldest: return sim.keys.first
        case .anchor: return sim.mode.anchor?.key ?? anchor?.key
        case .target: return lastJumpTarget
        }
    }

    private func remember(_ intent: Intent) {
        result.intents.append((intent, frame))
        switch intent.kind {
        case .open, .jump: lastLocationIntent = intent
        default: break
        }
    }

    private func intent(_ kind: IntentKind) -> PositionTransaction {
        let made = Intent(id: decider.mintIntentId(), kind: kind)
        remember(made)
        return PositionTransaction(intents: [made], cause: .history)
    }

    private func location(_ spec: LocationSpec) -> ChangeLocation {
        switch spec {
        case .end: return .end
        case .start: return .start
        case .at(let y): return .at(sim.lines.scale.px(y))
        case .whole: return .whole
        case .reflow: return .reflow
        }
    }

    private func newKey() -> RowKey {
        mintedKeys += 1
        return RowKey(mintedKeys)
    }

    private func insertPoint(_ spec: InsertSpec) -> InsertPoint? {
        switch spec {
        case .before(let ref): return key(ref).flatMap { sim.modelTopPx(of: $0) != nil ? .before($0) : nil }
        case .after(let ref): return key(ref).flatMap { sim.modelTopPx(of: $0) != nil ? .after($0) : nil }
        case .oldestEnd: return .start
        case .newestEnd: return .end
        }
    }

    private func edit(_ ops: [RowOp]) -> PositionTransaction {
        server.record(ops)
        return PositionTransaction(ops: ops)
    }

    private func transaction(for event: ScenarioEvent) -> PositionTransaction? {
        let scale = sim.lines.scale
        switch event {
        case .insert(let count, let height, let spec):
            guard let point = insertPoint(spec) else { return nil }
            let specs = (0..<count).map { i in RowSpec(key: newKey(), heightPx: scale.heightPx(height), order: HistoryOrder(major: 0, minor: Int32(i))) }
            return edit([.insert(specs, at: point)])
        case .incoming(let height):
            mintedKeys += 1
            return server.incoming(key: mintedKeys, heightPt: height)
        case .delete(let refs):
            return edit([.delete(refs.compactMap { key($0) })])
        case .grow(let ref, let by, let at, let byUser):
            guard let k = key(ref), let height = sim.modelHeightPx(of: k) else { return nil }
            return edit([.update(k, heightPx: height + scale.px(by), location: location(at), byUser: byUser)])
        case .setHeight(let ref, let pt, let at):
            guard let k = key(ref) else { return nil }
            return edit([.update(k, heightPx: scale.heightPx(pt), location: location(at), byUser: false)])
        case .rename(let ref, let to):
            guard let k = key(ref) else { return nil }
            return edit([.rename(k, to: RowKey(to))])
        case .regroup(let refs, let into, let height):
            let members = refs.compactMap { key($0) }
            guard let first = members.first, let index = server.index(of: first) else { return nil }
            let spec = RowSpec(key: RowKey(into), heightPx: scale.heightPx(height), order: server.history[index].order)
            return edit([.regroup(members, into: spec, location: .whole)])
        case .move(let ref, let spec):
            guard let k = key(ref), let point = insertPoint(spec) else { return nil }
            return edit([.move(k, to: point)])
        case .replaceWindow(let rows):
            let specs = server.setLoaded(rows)
            return PositionTransaction(ops: [.replaceWindow(specs)], window: server.windowEdges, cause: .fillHole)
        case .reflow(let selection, let factor):
            let keys: [RowKey]
            switch selection {
            case .all: keys = sim.keys
            case .rows(let refs): keys = refs.compactMap { key($0) }
            }
            let ops: [RowOp] = keys.compactMap { k in
                sim.modelHeightPx(of: k).map { .update(k, heightPx: Px((Double($0) * factor).rounded()), location: .reflow, byUser: false) }
            }
            var reflowed = edit(ops)
            reflowed.cause = .width
            return reflowed
        case .jump(let ref, let spec):
            guard let k = key(ref) else { return nil }
            lastJumpTarget = k
            return intent(.jump(Jump(target: .loaded(k), placement: spec.placement, rect: spec.rect, animated: spec.animated,
                                     highlight: spec.highlight.map { HighlightRequest(kind: $0) }, source: spec.source, skipsWhenFullyVisible: spec.skipsWhenFullyVisible)))
        case .jumpUnloaded(let index, let spec):
            if index < scenario.world.history.count { lastJumpTarget = historyKey(index) }
            return intent(.jump(Jump(target: .unloaded(HistoryRef(raw: UInt64(max(0, index)))), placement: spec.placement, rect: spec.rect,
                                     animated: spec.animated, highlight: spec.highlight.map { HighlightRequest(kind: $0) }, source: spec.source,
                                     skipsWhenFullyVisible: spec.skipsWhenFullyVisible)))
        case .goDown:
            return intent(.goDown)
        case .toNewest:
            return intent(.toNewest(ToNewest(animated: true, reason: .other)))
        case .toOldest:
            return intent(.toOldest(animated: true))
        case .reselect:
            return intent(.reselect)
        case .keepInPlace(let ref):
            return key(ref).map { intent(.keepInPlace($0)) }
        case .reveal(let ref, let animated):
            return key(ref).map { intent(.reveal($0, animated: animated)) }
        case .promptHold(let ref, let gap):
            return key(ref).map { intent(.promptHold($0, gapPx: scale.px(gap))) }
        case .ownSend(let height):
            mintedKeys += 1
            let k = RowKey(mintedKeys)
            var sent = intent(.ownSend(k))
            sent.ops = server.incoming(key: k.raw, heightPt: height)?.ops ?? []
            sent.cause = .send
            return sent
        case .insets(let top, let bottom, let curve):
            var lines = sim.lines
            if let top = top { lines.topPx = scale.px(top) }
            if let bottom = bottom { lines.bottomPx = scale.px(bottom) }
            return PositionTransaction(lines: lines, linesCurve: curve, cause: .insets)
        case .viewport(let height):
            var lines = sim.lines
            let delta = scale.px(height) - lines.viewportPx
            lines.viewportPx += delta
            lines.bottomPx += delta
            return PositionTransaction(lines: lines, cause: .insets)
        case .scale(let factor):
            let old = sim.lines
            let new = PixelScale(factor: factor)
            let lines = Lines(viewportPx: old.scale.rescale(old.viewportPx, to: new), topPx: old.scale.rescale(old.topPx, to: new),
                              bottomPx: old.scale.rescale(old.bottomPx, to: new), restGapPx: old.scale.rescale(old.restGapPx, to: new),
                              topClearancePx: old.scale.rescale(old.topClearancePx, to: new), scale: new)
            return PositionTransaction(lines: lines, cause: .scale)
        case .reSetLocation:
            guard let again = lastLocationIntent else { return nil }
            return PositionTransaction(intents: [again], cause: .history)
        case .input, .lock, .unlock, .hide, .show, .separately:
            return nil
        }
    }

    private func dispatch(_ event: ScenarioEvent) {
        oracle.observe(event: EventRecord(frame: frame, kind: "scenario", detail: String(describing: event)))
        switch event {
        case .input(let input):
            drain()
            sim.input(input)
        case .lock(let ref, let point, let kind):
            guard let k = key(ref), let y = sim.presentedScreenY(of: k, pointPx: sim.lines.scale.px(point)) else { return }
            drain()
            let id = decider.mintLockId()
            lastLock = id
            handle(.lock(LockRequest(id: id, key: k, pointPx: sim.lines.scale.px(point), screenYPx: Px(y.rounded()), kind: kind)))
        case .unlock:
            guard let id = lastLock else { return }
            drain()
            handle(.unlock(id))
        case .hide:
            drain()
            sim.setVisible(false)
            handle(.visibility(false))
        case .show:
            drain()
            sim.setVisible(true)
            handle(.visibility(true))
        case .separately(let events):
            drain()
            for inner in events {
                if let t = transaction(for: inner) { apply(t) } else { dispatch(inner) }
            }
        default:
            if let t = transaction(for: event) {
                queued.append(t)
                if !scenario.options.coalescesPerFrame { drain() }
            }
        }
    }

    private func drain() {
        guard !queued.isEmpty else { return }
        let parts = queued
        queued.removeAll()
        inFlightPages = parts.compactMap { part -> PageDirection? in
            switch part.cause {
            case .pageOlder: return .older
            case .pageNewer: return .newer
            default: return nil
            }
        }
        defer { inFlightPages = [] }
        if scenario.options.coalescesPerFrame {
            apply(ScenarioRunner.merge(parts))
        } else {
            for part in parts { apply(part) }
        }
    }

    static func merge(_ parts: [PositionTransaction]) -> PositionTransaction {
        var merged = PositionTransaction()
        var allInstant = true
        var curve: TransactionAnimation?
        for part in parts {
            if part.reset != nil {
                merged = PositionTransaction(reset: part.reset)
                allInstant = true
                curve = nil
            }
            merged.ops += part.ops
            merged.intents += part.intents
            merged.resolutions += part.resolutions
            if let lines = part.lines {
                merged.lines = lines
                merged.linesCurve = part.linesCurve
            }
            if let window = part.window { merged.window = window }
            if merged.cause == .history || merged.cause == .loading { merged.cause = part.cause }
            if part.animation != .instant { allInstant = false }
            if curve == nil, case .curve = part.animation { curve = part.animation }
        }
        merged.animation = allInstant && !parts.isEmpty ? .instant : (curve ?? .structural)
        return merged
    }

    private func referenceAnchorRequests(_ reference: ReferenceDecision?, _ decision: Decision, _ transaction: PositionTransaction?) -> (before: (key: RowKey, pointPx: Px, screenYPx: Px?)?, after: (key: RowKey, pointPx: Px, screenYPx: Px?)?) {
        if let a = reference?.anchor {
            return ((a.keyBefore, a.pointBeforePx, a.screenYPx), (a.key, a.pointPx, a.screenYPx))
        }
        if case .point(let a) = decision.anchor, let before = anchorBeforeOps(of: a.key, pointPx: a.pointPx, in: transaction) {
            return ((before.key, before.pointPx, a.screenYPx), (a.key, a.pointPx, a.screenYPx))
        }
        return (nil, nil)
    }

    private enum AnchorStep {
        case reshape(RowKey, LocationInverse)
        case rename(from: RowKey, to: RowKey)
        case regroup(members: [(key: RowKey, heightPx: Px)], into: RowKey, inverse: LocationInverse)
    }

    private func anchorBeforeOps(of key: RowKey, pointPx: Px, in transaction: PositionTransaction?) -> (key: RowKey, pointPx: Px)? {
        let ops = transaction?.ops ?? []
        guard !ops.isEmpty else { return (key, pointPx) }
        var keys = sim.keys
        var heights: [RowKey: Px] = [:]
        for k in keys {
            heights[k] = sim.modelHeightPx(of: k)
        }
        func index(_ point: InsertPoint) -> Int {
            switch point {
            case .start: return 0
            case .end: return keys.count
            case .index(let i): return min(max(i, 0), keys.count)
            case .after(let k): return keys.firstIndex(of: k).map { $0 + 1 } ?? keys.count
            case .before(let k): return keys.firstIndex(of: k) ?? 0
            }
        }
        var steps: [AnchorStep] = []
        for op in ops {
            switch op {
            case .insert(let specs, let point):
                keys.insert(contentsOf: specs.map { $0.key }, at: index(point))
                for spec in specs {
                    heights[spec.key] = spec.heightPx
                }
            case .delete(let removed):
                let gone = Set(removed)
                keys.removeAll { gone.contains($0) }
            case .deleteRun(let first, let count):
                guard let start = keys.firstIndex(of: first) else { continue }
                keys.removeSubrange(start..<min(keys.count, start + count))
            case .update(let k, let heightPx, let location, _):
                guard keys.contains(k), let old = heights[k] else { continue }
                let stored = RowSpec.storableHeight(heightPx)
                steps.append(.reshape(k, LocationInverse(location: location, oldHeightPx: old, newHeightPx: stored)))
                heights[k] = stored
            case .rename(let k, let newKey):
                guard let i = keys.firstIndex(of: k), !keys.contains(newKey) else { continue }
                keys[i] = newKey
                heights[newKey] = heights[k]
                steps.append(.rename(from: k, to: newKey))
            case .regroup(let members, let spec, let location):
                let indices = members.compactMap { keys.firstIndex(of: $0) }.sorted()
                guard let first = indices.first else { continue }
                let run = indices.map { (key: keys[$0], heightPx: heights[keys[$0]] ?? 0) }
                let runHeight = run.reduce(Px(0)) { $0 + $1.heightPx }
                steps.append(.regroup(members: run, into: spec.key,
                                      inverse: LocationInverse(location: location, oldHeightPx: runHeight, newHeightPx: spec.heightPx)))
                for i in indices.reversed() {
                    keys.remove(at: i)
                }
                keys.insert(spec.key, at: first)
                heights[spec.key] = spec.heightPx
            case .replaceWindow(let specs):
                let present = Set(keys)
                for spec in specs {
                    if present.contains(spec.key), let old = heights[spec.key], old != spec.heightPx {
                        steps.append(.reshape(spec.key, LocationInverse(location: .whole, oldHeightPx: old, newHeightPx: spec.heightPx)))
                    }
                    heights[spec.key] = spec.heightPx
                }
                keys = specs.map { $0.key }
            case .setFlags:
                break
            case .move(let k, let point, _):
                guard let i = keys.firstIndex(of: k) else { continue }
                keys.remove(at: i)
                keys.insert(k, at: index(point))
            }
        }
        var current = key
        var point = Double(pointPx)
        for step in steps.reversed() {
            switch step {
            case .reshape(let k, let inverse) where k == current:
                if inverse.collapses(point) { return nil }
                let old = inverse.oldPoint(point)
                let forward = inverse.location.map(pointPx: Px(old.rounded()), oldHeightPx: inverse.oldHeightPx, newHeightPx: inverse.newHeightPx)
                if abs(Double(forward) - point) > 1 { return nil }
                point = old
            case .rename(let from, let to) where to == current:
                current = from
            case .regroup(let members, let into, let inverse) where into == current:
                guard let last = members.last else { break }
                let run = inverse.oldPoint(point)
                var holder = (key: last.key, offset: Double(members.dropLast().reduce(Px(0)) { $0 + $1.heightPx }))
                var offset = 0.0
                for member in members {
                    let height = Double(member.heightPx)
                    if run < offset + height {
                        holder = (member.key, offset)
                        break
                    }
                    offset += height
                }
                current = holder.key
                point = run - holder.offset
            default:
                break
            }
        }
        return (current, Px(point.rounded()))
    }

    private func apply(_ transaction: PositionTransaction) {
        let snapshot = sim.snapshot(at: sim.clock.now)
        let reference = referee?.apply(transaction, snapshot: snapshot)
        let decision = decider.apply(transaction, snapshot: snapshot)
        commit(decision, transaction: transaction, reference: reference)
    }

    private func handle(_ event: PositionEvent) {
        let snapshot = sim.snapshot(at: sim.clock.now)
        let reference = referee?.handle(event, snapshot: snapshot)
        let decision = decider.handle(event, snapshot: snapshot)
        if case .frame = event, decision.offsetPx == sim.modelOffset, decision.mode == sim.mode, decision.highlights.isEmpty, decision.ended.isEmpty,
           decision.timers.isEmpty, decision.requests.isEmpty, case .none = decision.navigation {
            return
        }
        commit(decision, transaction: nil, reference: reference)
    }

    private func commit(_ decision: Decision, transaction: PositionTransaction?, reference proposed: ReferenceDecision?) {
        let anchors = referenceAnchorRequests(proposed, decision, transaction)
        let touched = ScenarioRunner.touchedKeys(transaction)
        let before = annotated(sim.sample(.beforeUpdate, frame: frame, anchor: anchors.before, including: touched))
        observe(before)
        sim.apply(decision, publish: transaction)
        let reference = proposed.map { referee?.refine($0, decision: decision, before: before, anchor: anchors.after.map { ($0.key, $0.pointPx) }, sim: sim) ?? $0 }
        let applied = sim.lastApplication
        for request in decision.requests {
            server.handle(request, frame: frame)
        }
        for end in decision.ended {
            result.navigationEnds.append((end, frame))
        }
        for command in decision.highlights {
            if case .start(let start) = command {
                result.highlightStarts.append(HighlightStartRecord(id: start.id, key: start.key, frame: frame, startedAt: start.startedAt.seconds))
            }
        }
        var flags: Set<RecordFlag> = []
        if decision.mode.navigating != nil { flags.insert(.navigating) }
        if decision.mode.tracking != nil { flags.insert(.tracking) }
        let record = TransactionRecord(sequence: decision.sequence, frame: frame, time: applied.time, governing: "", changes: applied.changes,
                                       deleted: applied.deleted, inserted: applied.inserted, renamed: applied.renamed,
                                       allowedDiscontinuity: decision.instantReason.map(ScenarioRunner.discontinuity), flags: flags,
                                       animated: applied.animated, motionDuration: applied.motionDuration)
        let decisionRecord = DecisionRecord(decision, frame: frame)
        result.records.append(record)
        result.decisions.append(decisionRecord)
        oracle.observe(record, decision: decisionRecord, reference: reference)
        anchor = anchors.after
        observe(annotated(sim.sample(.afterUpdate, frame: frame, anchor: anchors.after, including: touched)))
    }

    static func touchedKeys(_ transaction: PositionTransaction?) -> [RowKey] {
        guard let ops = transaction?.ops, !ops.isEmpty else { return [] }
        var keys: [RowKey] = []
        for op in ops {
            switch op {
            case .insert(let specs, let point):
                keys.append(contentsOf: specs.map { $0.key })
                switch point {
                case .after(let k), .before(let k): keys.append(k)
                default: break
                }
            case .delete(let removed):
                keys.append(contentsOf: removed)
            case .deleteRun(let first, _):
                keys.append(first)
            case .update(let k, _, _, _), .setFlags(let k, _):
                keys.append(k)
            case .rename(let k, let to):
                keys.append(contentsOf: [k, to])
            case .regroup(let members, let spec, _):
                keys.append(contentsOf: members + [spec.key])
            case .move(let k, let point, _):
                keys.append(k)
                switch point {
                case .after(let n), .before(let n): keys.append(n)
                default: break
                }
            case .replaceWindow:
                break
            }
        }
        return keys
    }

    static func discontinuity(_ reason: InstantReason) -> Discontinuity {
        switch reason {
        case .openingFrameZero: return .openingFrameZero
        case .instantPlacement: return .instantPlacement
        case .reflow: return .reflow
        case .viewportHeight: return .viewportHeight
        case .scale: return .scale
        case .hidden: return .hidden
        case .reducedMotion: return .reducedMotion
        }
    }

    private func annotated(_ sample: FrameSample) -> FrameSample {
        var copy = sample
        copy.pagesOutstanding = server.outstandingPages + inFlightPages + queued.compactMap { part -> PageDirection? in
            switch part.cause {
            case .pageOlder: return .older
            case .pageNewer: return .newer
            default: return nil
            }
        }
        return copy
    }

    private func observe(_ sample: FrameSample) {
        result.samples.append(sample)
        oracle.observe(sample)
    }

    public func surface(_ surface: PositionSurface, emitted event: PositionEvent) {
        oracle.observe(event: EventRecord(frame: frame, kind: "surface", detail: String(describing: event)))
        handle(event)
    }
}
