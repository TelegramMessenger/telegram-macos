import Foundation
import ChatHistoryPosition

enum SimInput: Hashable { case wheel(lines: Int) }

final class PositionSim {
    private static let lazyMarginViewports = 0.125, ghostFade = 0.2, appearFade = 0.2
    private static let compensationCurve = MotionCurve.easeOut(duration: 0.2), resumeCurveMinimum = 0.15, wheelSettle = 0.1

    var onEvent: ((PositionEvent) -> Void)?
    let clock: VirtualClock
    private(set) var lines: Lines
    private(set) var frame = 0, isVisible = true, lastFarStart = false
    private(set) var lastRecord = TransactionRecord(frame: 0)
    private(set) var mode = ModeSummary.empty, window = WindowEdges.whole

    let geometry = SimGeometry()
    var modelOffsetPx: Px = 0, slackPx: Px = 0
    var content = SimContentMotion()
    var rowMotions: [RowKey: SimRowMotion] = [:]
    var morphs: [RowKey: InnerMorph] = [:]
    var appearing: [RowKey: Double] = [:]
    var ghosts: [(key: RowKey, layer: Int64, begin: Double, startOpacity: Double)] = []
    var layers: [RowKey: Int64] = [:]
    var navigation: (id: IntentId, end: Double)?
    var trail: (low: Double, high: Double, until: Double)?
    private var pendingWheelPx: [Px] = [], inputActiveUntil: Double?, nextLayer: Int64 = 1
    private var linesBeforeOps: Lines
    private var presentedBeforeOps: [RowKey: (top: Double, bottom: Double, opacity: Double)] = [:]
    private var geometryBeforeOps: SimGeometrySnapshot?
    private var renamedOrigins: [RowKey: RowKey] = [:], mergedSpans: [RowKey: (top: Px, height: Px)] = [:], mergedRanges: [RowKey: ClosedRange<Int>] = [:]
    private var drawnBeforeOps: Set<RowKey> = [], motionsBeforeOps: [RowKey: SimRowMotion] = [:], morphedKeys: Set<RowKey> = []

    init(world: World, clock: VirtualClock = VirtualClock()) {
        self.clock = clock; lines = world.lines; linesBeforeOps = world.lines
    }

    var now: Double { clock.now.seconds }
    var rowCount: Int { geometry.count }
    var keys: [RowKey] { geometry.keys }
    var isNavigating: Bool { navigation != nil }
    var presentedOffsetPx: Double { Double(modelOffsetPx) + content.amount(at: now) }
    var isInputActive: Bool { inputActiveUntil.map { now < $0 } ?? false || !pendingWheelPx.isEmpty }
    var runningMotions: Int { content.residuals.count + rowMotions.values.filter { !$0.isEmpty }.count + morphs.count + ghosts.count + appearing.count }

    var scrollRange: ClosedRange<Px> {
        let newest = geometry.totalPx + slackPx - lines.pinLinePx
        return min(-lines.topPx, newest)...newest
    }

    func pinOffset(_ pin: PinTarget) -> Px {
        let newest = scrollRange.upperBound
        guard let index = geometry.lastPinTargetIndex() else { return newest }
        let bottom = geometry.bottomPx(index)
        return index < geometry.count - 1 && bottom < lines.readablePx ? newest : min(bottom - lines.pinLinePx + pin.revealedTrailingPx, newest)
    }

    func clampToRange(_ offset: Px) -> Px { min(max(offset, scrollRange.lowerBound), scrollRange.upperBound) }

    func presentedContentSpan(of key: RowKey) -> (top: Double, bottom: Double)? {
        guard let index = geometry.index(of: key) else { return nil }
        let amounts = rowMotions[key]?.amounts(at: now) ?? RowResidualAmounts(top: 0, height: 0)
        let top = Double(geometry.topPx(index)) + amounts.top
        return (top, top + Double(geometry.row(index).heightPx) + amounts.height)
    }

    func presentedScreenY(of key: RowKey, point: Double) -> Double? {
        presentedContentSpan(of: key).map { $0.top + (morphs[key]?.presentedPoint(point, at: now) ?? point) - presentedOffsetPx }
    }

    func snapshot(at time: PositionTime) -> Snapshot {
        Snapshot(time: time, frame: Int64(frame), modelOffsetPx: modelOffsetPx, presentedOffsetPx: Px(presentedOffsetPx.rounded()),
                 top: presentedTop(), input: isInputActive ? .tracking(.wheel) : .idle, overscrollPx: 0, isVisible: isVisible)
    }

    func presentedTop() -> PresentedPoint? {
        guard geometry.count > 0 else { return nil }
        let presented = presentedOffsetPx, line = Double(lines.topPx), epsilon = Double(lines.epsilonPx)
        let start = geometry.indexContaining(Px((presented + line).rounded(.down))) ?? (presented + line < 0 ? 0 : geometry.count - 1)
        for index in max(0, start - 3)...min(geometry.count - 1, start + 3) {
            let row = geometry.row(index)
            guard row.heightPx > 0, row.flags.isDisjoint(with: .readingExcluded),
                  let top = presentedScreenY(of: row.key, point: 0),
                  let bottom = presentedScreenY(of: row.key, point: Double(row.heightPx)), bottom > line + epsilon else { continue }
            return top >= line
                ? PresentedPoint(key: row.key, pointPx: 0, screenYPx: Px(top.rounded()))
                : PresentedPoint(key: row.key, pointPx: Px((line - top).rounded()), screenYPx: lines.topPx)
        }
        return nil
    }

    func apply(_ decision: Decision, publish transaction: PositionTransaction?, frame recordFrame: Int) {
        let t = now
        var record = TransactionRecord(frame: recordFrame, animated: false, motionDuration: 0)
        var farStart = false
        linesBeforeOps = lines
        if let newLines = transaction?.lines {
            if newLines.scale != lines.scale { rescale(to: newLines.scale); linesBeforeOps = newLines }
            lines = newLines
        }
        if let edges = transaction?.window { window = edges }
        slackPx = decision.bottomSlackPx; mode = decision.mode
        let animated: MotionCurve? = { guard isVisible, case .animated(let curve) = decision.motion else { return nil }; return curve }()
        record.animated = animated != nil; record.motionDuration = animated?.duration ?? 0
        let ops = transaction?.ops ?? []
        let retargetsNavigation: Bool = { if case .retarget = decision.navigation { return true } else { return false } }()
        let resumeAfterOps = !retargetsNavigation && !ops.isEmpty && navigation != nil
        if (retargetsNavigation || resumeAfterOps) && (content.hasNavigation || !content.isEmpty) { freezePresentation(at: t) }
        let oldOffset = modelOffsetPx, presentedBefore = presentedOffsetPx
        var old: [RowKey: (top: Px, height: Px)] = [:]
        presentedBeforeOps.removeAll(keepingCapacity: true); renamedOrigins.removeAll(keepingCapacity: true)
        mergedSpans.removeAll(keepingCapacity: true); mergedRanges.removeAll(keepingCapacity: true); morphedKeys.removeAll(keepingCapacity: true)
        geometryBeforeOps = !ops.isEmpty && (animated != nil || !rowMotions.isEmpty) ? geometry.snapshot() : nil
        drawnBeforeOps = geometryBeforeOps == nil ? [] : Set(layers.keys)
        motionsBeforeOps = geometryBeforeOps == nil ? [:] : rowMotions
        for key in layers.keys {
            guard let index = geometry.index(of: key) else { continue }
            old[key] = (geometry.topPx(index), geometry.row(index).heightPx)
            if !ops.isEmpty, let span = presentedContentSpan(of: key) { presentedBeforeOps[key] = (span.top, span.bottom, opacity(of: key)) }
        }
        if animated != nil, !ops.isEmpty {
            let viewport = Double(lines.viewportPx)
            for index in geometry.indices(overlapping: min(Double(modelOffsetPx), presentedBefore) - viewport,
                                          max(Double(modelOffsetPx), presentedBefore) + 2 * viewport) {
                let row = geometry.row(index)
                if old[row.key] == nil { old[row.key] = (geometry.topPx(index), row.heightPx) }
            }
            for key in rowMotions.keys where old[key] == nil {
                if let index = geometry.index(of: key) { old[key] = (geometry.topPx(index), geometry.row(index).heightPx) }
            }
        }
        var inserted: [RowKey] = []
        for op in ops { apply(op, animated: animated, old: &old, inserted: &inserted, record: &record) }
        presentedBeforeOps.removeAll(keepingCapacity: true)
        let starting: Bool = { if case .start = decision.navigation { return true } else { return false } }()
        switch decision.anchor {
        case .point(let anchor): modelOffsetPx = clampToRange(geometry.topPx(of: anchor.key).map { $0 + anchor.pointPx - anchor.screenYPx } ?? decision.offsetPx)
        case .edge(let pin): modelOffsetPx = clampToRange(pinOffset(pin))
        case .none: modelOffsetPx = clampToRange(starting ? oldOffset : decision.offsetPx)
        }
        let edge: Bool = { if case .edge = decision.anchor { return true } else { return false } }()
        let animatesOnEdge = edge && !old.isEmpty
        if let curve = animated { restartMorphs(at: t, curve: curve) }
        if let snapshot = geometryBeforeOps {
            admitEnteringRows(into: &old, snapshot: snapshot, inserted: Set(inserted),
                              presentedAfter: animated != nil && animatesOnEdge ? presentedBefore : presentedOffsetPx, touchingOnly: animated == nil)
        }
        if let curve = animated { addResiduals(old: old, oldOffset: oldOffset, edge: animatesOnEdge, curve: curve, at: t) }
        geometryBeforeOps = nil; drawnBeforeOps.removeAll(keepingCapacity: true); motionsBeforeOps.removeAll(keepingCapacity: true)
        switch decision.navigation {
        case .start(let start): startNavigation(start, at: t, farStart: &farStart)
        case .retarget(let retarget): resume(toward: retarget.targetOffsetPx, minimumRemaining: retarget.minimumRemaining, at: t)
        case .cancel(let id): if navigation?.id == id { navigation = nil; trail = nil }
        case .none: if resumeAfterOps { resume(toward: decision.offsetPx, minimumRemaining: Self.resumeCurveMinimum, at: t) }
        }
        if animated != nil {
            let viewport = Double(lines.viewportPx), presentedOffset = presentedOffsetPx
            for key in inserted {
                if let span = presentedContentSpan(of: key), span.top - presentedOffset < viewport, span.bottom - presentedOffset > 0 { appearing[key] = t }
            }
        }
        for kind in decision.cancelledTimers { clock.cancel(kind) }
        for request in decision.timers { clock.schedule(request) { [weak self] in self?.onEvent?(.timer($0)) } }
        realise()
        lastRecord = record; lastFarStart = farStart
    }

    private func apply(_ op: RowOp, animated: MotionCurve?, old: inout [RowKey: (top: Px, height: Px)], inserted: inout [RowKey],
                       record: inout TransactionRecord) {
        let scale = lines.scale
        switch op {
        case .insert(let specs, let point):
            geometry.insert(specs, at: point.referenceIndex(in: 0..<geometry.count, indexOf: geometry.index(of:)))
            for spec in specs {
                inserted.append(spec.key); record.inserted.append(spec.key.raw)
                record.changes.append(ChangeRecord(key: spec.key.raw, deltaPt: scale.points(spec.heightPx), location: "insert"))
            }
        case .delete(let keys):
            for key in keys { delete(key, animated: animated, old: &old, record: &record) }
        case .update(let key, let heightPx, let location, _):
            guard let index = geometry.index(of: key) else { return }
            var row = geometry.row(index)
            let oldHeight = row.heightPx
            row.heightPx = heightPx
            geometry.set(row, at: index)
            morph(key, from: oldHeight, to: row.heightPx, at: location, animated: animated)
            record.changes.append(ChangeRecord(key: key.raw, deltaPt: scale.points(row.heightPx - oldHeight), location: String(describing: location)))
        case .rename(let key, let newKey):
            guard let index = geometry.index(of: key), !geometry.contains(newKey) else { return }
            var row = geometry.row(index); row.key = newKey; geometry.set(row, at: index)
            transfer(from: key, to: newKey, old: &old)
            renamedOrigins[newKey] = renamedOrigins.removeValue(forKey: key) ?? key
            record.renamed.append(RenameRecord(from: key.raw, to: newKey.raw))
        case .regroup(let members, let spec, let location):
            let indices = members.compactMap { geometry.index(of: $0) }.sorted()
            guard let first = indices.first else { return }
            let ordered = indices.map { geometry.row($0).key }
            let spans = ordered.compactMap { mergedSpans[$0] ?? geometryBeforeOps?.frame(of: renamedOrigins[$0] ?? $0) }
            let origins = ordered.compactMap { mergedRanges[$0] ?? geometryBeforeOps?.positions[renamedOrigins[$0] ?? $0].map { $0...$0 } }
            let oldHeight = indices.reduce(Px(0)) { $0 + geometry.row($1).heightPx }
            let source = ((ordered.contains(spec.key) ? [spec.key] : []) + ordered).first { layers[$0] != nil }
            for index in indices.reversed() { geometry.remove(at: index) }
            geometry.insert([spec], at: first)
            if let source, source != spec.key { transfer(from: source, to: spec.key, old: &old) }
            for member in ordered where member != spec.key {
                layers[member] = nil; rowMotions[member] = nil; morphs[member] = nil; appearing[member] = nil; old[member] = nil
                record.renamed.append(RenameRecord(from: member.raw, to: spec.key.raw))
            }
            renamedOrigins[spec.key] = nil
            if let low = origins.map(\.lowerBound).min(), let high = origins.map(\.upperBound).max() { mergedRanges[spec.key] = low...high }
            if let top = spans.map(\.top).min(), let bottom = spans.map({ $0.top + $0.height }).max() {
                mergedSpans[spec.key] = (top, bottom - top)
                if source != nil { old[spec.key] = (top, bottom - top) }
            }
            if let curve = animated, layers[spec.key] != nil {
                var morph = InnerMorph()
                morph.add(LocationInverse(location: location, oldHeightPx: oldHeight, newHeightPx: spec.heightPx), at: now, curve: curve)
                morphs[spec.key] = morph
            } else { morphs[spec.key] = nil }
            morphedKeys.insert(spec.key)
            record.changes.append(ChangeRecord(key: spec.key.raw, deltaPt: scale.points(spec.heightPx - oldHeight), location: "regroup"))
        case .replaceWindow(let specs):
            let kept = Set(specs.map(\.key))
            for key in geometry.keys where !kept.contains(key) { delete(key, animated: animated, old: &old, record: &record) }
            let present = Set(geometry.keys)
            var resized: [(key: RowKey, from: Px, to: Px)] = []
            for spec in specs {
                if let previous = geometry.row(of: spec.key), previous.heightPx != spec.heightPx { resized.append((spec.key, previous.heightPx, spec.heightPx)) }
            }
            geometry.replaceAll(specs)
            for change in resized {
                morph(change.key, from: change.from, to: change.to, at: .whole, animated: animated)
                record.changes.append(ChangeRecord(key: change.key.raw, deltaPt: scale.points(change.to - change.from), location: "whole"))
            }
            for spec in specs where !present.contains(spec.key) { inserted.append(spec.key); record.inserted.append(spec.key.raw) }
        case .setFlags(let key, let flags):
            if let index = geometry.index(of: key) { var row = geometry.row(index); row.flags = flags; geometry.set(row, at: index) }
        case .move(let key, let point, let order):
            guard let index = geometry.index(of: key) else { return }
            var row = geometry.remove(at: index)
            if let order { row.order = order }
            geometry.insert([row], at: point.referenceIndex(in: 0..<geometry.count, indexOf: geometry.index(of:)))
            record.changes.append(ChangeRecord(key: key.raw, deltaPt: scale.points(row.heightPx), location: "move"))
        }
    }

    private func morph(_ key: RowKey, from oldHeight: Px, to newHeight: Px, at location: ChangeLocation, animated: MotionCurve?) {
        morphedKeys.insert(key)
        guard let curve = animated, layers[key] != nil else { morphs[key] = nil; return }
        var morph = morphs[key] ?? InnerMorph()
        morph.add(LocationInverse(location: location, oldHeightPx: oldHeight, newHeightPx: newHeight), at: now, curve: curve)
        morphs[key] = morph
    }

    private func blockMotion(of key: RowKey, snapshot: SimGeometrySnapshot, touchingOnly: Bool) -> SimRowMotion? {
        guard let range = mergedRanges[key] ?? geometryBeforeOps?.positions[renamedOrigins[key] ?? key].map({ $0...$0 }) else { return nil }
        let t = now, oldTop = Double(snapshot.tops[range.lowerBound])
        let oldBottom = Double(snapshot.tops[range.upperBound] + snapshot.rows[range.upperBound].heightPx)
        let previous = range.lowerBound - 1, next = range.upperBound + 1
        let previousDrawn = previous >= 0 && drawnBeforeOps.contains(snapshot.rows[previous].key)
        let nextDrawn = next < snapshot.rows.count && drawnBeforeOps.contains(snapshot.rows[next].key)
        if previousDrawn {
            let motion = motionsBeforeOps[snapshot.rows[previous].key], amounts = motion?.amounts(at: t) ?? RowResidualAmounts(top: 0, height: 0)
            if abs(Double(snapshot.tops[previous] + snapshot.rows[previous].heightPx) + amounts.top + amounts.height - oldTop) <= 1 { return motion?.followingEdge(bottom: true) }
        }
        if nextDrawn {
            let motion = motionsBeforeOps[snapshot.rows[next].key]
            if abs(Double(snapshot.tops[next]) + (motion?.amounts(at: t).top ?? 0) - oldBottom) <= 1 { return motion?.followingEdge(bottom: false) }
        }
        if touchingOnly {
            if previousDrawn && !nextDrawn { return motionsBeforeOps[snapshot.rows[previous].key]?.followingEdge(bottom: true) }
            if nextDrawn && !previousDrawn { return motionsBeforeOps[snapshot.rows[next].key]?.followingEdge(bottom: false) }
            return nil
        }
        var below = next, above = previous
        while below < snapshot.rows.count || above >= 0 {
            if below < snapshot.rows.count, drawnBeforeOps.contains(snapshot.rows[below].key) { return motionsBeforeOps[snapshot.rows[below].key]?.followingEdge(bottom: false) }
            if above >= 0, drawnBeforeOps.contains(snapshot.rows[above].key) { return motionsBeforeOps[snapshot.rows[above].key]?.followingEdge(bottom: true) }
            below += 1; above -= 1
        }
        return nil
    }

    private func restartMorphs(at t: Double, curve: MotionCurve) {
        for key in Array(morphs.keys) where !morphedKeys.contains(key) {
            guard var morph = morphs[key], !morph.isFinished(at: t), let row = geometry.row(of: key) else { continue }
            morph.add(.identity(heightPx: row.heightPx), at: t, curve: curve)
            morphs[key] = morph
        }
    }

    private func viewportWindows(presented: Double, includeTrail: Bool) -> [(Double, Double)] {
        let viewport = Double(lines.viewportPx), margin = (viewport * Self.lazyMarginViewports).rounded(.up)
        var windows = [(Double(modelOffsetPx) - margin, Double(modelOffsetPx) + viewport + margin)]
        if presented != Double(modelOffsetPx) { windows.append((presented - margin, presented + viewport + margin)) }
        if includeTrail, let current = trail, current.until > now { windows.append((current.low - margin, current.high + viewport + margin)) }
        return windows
    }

    private func admitEnteringRows(into old: inout [RowKey: (top: Px, height: Px)], snapshot: SimGeometrySnapshot, inserted: Set<RowKey>,
                                   presentedAfter: Double, touchingOnly: Bool) {
        for (low, high) in viewportWindows(presented: presentedAfter, includeTrail: false) {
            for index in geometry.indices(overlapping: low, high) {
                let key = geometry.row(index).key
                guard layers[key] == nil, old[key] == nil, !inserted.contains(key),
                      let frame = mergedSpans[key] ?? geometryBeforeOps?.frame(of: renamedOrigins[key] ?? key) else { continue }
                old[key] = frame
                if let motion = blockMotion(of: key, snapshot: snapshot, touchingOnly: touchingOnly), !motion.isEmpty { rowMotions[key] = motion }
            }
        }
    }

    private func delete(_ key: RowKey, animated: MotionCurve?, old: inout [RowKey: (top: Px, height: Px)], record: inout TransactionRecord) {
        guard let index = geometry.index(of: key) else { return }
        let row = geometry.row(index)
        if animated != nil, let layer = layers[key], let before = presentedBeforeOps[key],
           min(before.bottom - presentedOffsetPx, Double(linesBeforeOps.bottomPx)) - max(before.top - presentedOffsetPx, Double(linesBeforeOps.topPx)) > 0 {
            ghosts.append((key, layer, now, before.opacity))
        }
        geometry.remove(at: index)
        layers[key] = nil; rowMotions[key] = nil; morphs[key] = nil; appearing[key] = nil; old[key] = nil
        record.deleted.append(key.raw)
        record.changes.append(ChangeRecord(key: key.raw, deltaPt: -lines.scale.points(row.heightPx), location: "delete"))
    }

    private func transfer(from key: RowKey, to newKey: RowKey, old: inout [RowKey: (top: Px, height: Px)]) {
        layers[newKey] = layers.removeValue(forKey: key); rowMotions[newKey] = rowMotions.removeValue(forKey: key)
        morphs[newKey] = morphs.removeValue(forKey: key); appearing[newKey] = appearing.removeValue(forKey: key)
        old[newKey] = old.removeValue(forKey: key)
    }

    private func addResiduals(old: [RowKey: (top: Px, height: Px)], oldOffset: Px, edge: Bool, curve: MotionCurve, at t: Double) {
        let shift = Double(modelOffsetPx - oldOffset)
        for (key, before) in old {
            guard let index = geometry.index(of: key) else { continue }
            var motion = rowMotions[key] ?? SimRowMotion()
            motion.restart(adding: Double(before.top - geometry.topPx(index)) + (edge ? 0 : shift), height: Double(before.height - geometry.row(index).heightPx), at: t, curve: curve)
            rowMotions[key] = motion.isEmpty ? nil : motion
        }
        for key in Array(rowMotions.keys) where old[key] == nil {
            guard var motion = rowMotions[key] else { continue }
            motion.restart(adding: 0, height: 0, at: t, curve: curve)
            rowMotions[key] = motion.isEmpty ? nil : motion
        }
        content.restart(adding: edge ? Double(oldOffset - modelOffsetPx) : 0, at: t, curve: curve)
    }

    private func resume(toward target: Px, minimumRemaining: Double, at t: Double) {
        guard let running = navigation else { return }
        let remaining = max(running.end - t, minimumRemaining), clamped = clampToRange(target)
        content.add(.init(amount: Double(modelOffsetPx - clamped), begin: t, curve: .easeOut(duration: remaining), kind: .navigation))
        extendTrail(from: Double(modelOffsetPx), to: Double(clamped), until: t + remaining + 0.05)
        modelOffsetPx = clamped; navigation = (running.id, t + remaining)
    }

    private func startNavigation(_ start: NavigationStart, at t: Double, farStart: inout Bool) {
        let presented = presentedOffsetPx, viewport = Double(lines.viewportPx), target = clampToRange(start.targetOffsetPx), targetValue = Double(target)
        let from: Double
        if start.style == .carousel || abs(presented - targetValue) > viewport {
            clearMotion()
            let range = scrollRange
            from = min(max(presented < targetValue ? targetValue - viewport : targetValue + viewport, Double(range.lowerBound)), Double(range.upperBound))
            farStart = true
        } else { from = Double(modelOffsetPx) }
        content.add(.init(amount: from - targetValue, begin: t, curve: start.curve, kind: .navigation))
        trail = nil; extendTrail(from: from, to: targetValue, until: t + start.curve.duration + 0.05)
        modelOffsetPx = target; navigation = (start.id, t + start.curve.duration)
    }

    private func extendTrail(from: Double, to: Double, until: Double) {
        let low = min(from, to), high = max(from, to)
        trail = trail.flatMap { $0.until > now ? (min($0.low, low), max($0.high, high), max($0.until, until)) : nil } ?? (low, high, until)
    }

    func input(_ input: SimInput) {
        switch input { case .wheel(let count): pendingWheelPx.append(lines.scale.px(PositionCurves.lineScrollPoints * Double(count))) }
    }

    func stepInput() {
        guard !pendingWheelPx.isEmpty else { return }
        let delta = pendingWheelPx.reduce(0, +)
        pendingWheelPx.removeAll()
        if !content.isEmpty { freezePresentation(at: now); navigation = nil; trail = nil }
        modelOffsetPx = clampToRange(modelOffsetPx + delta)
        inputActiveUntil = now + Self.wheelSettle
        realise()
        onEvent?(.inputStep(.wheel, settleAfter: Self.wheelSettle))
    }

    private func freezePresentation(at time: Double) {
        let exact = presentedOffsetPx, range = scrollRange
        content.removeAll()
        modelOffsetPx = Px(min(max(exact, Double(range.lowerBound)), Double(range.upperBound)).rounded())
        content.add(.init(amount: exact - Double(modelOffsetPx), begin: time, curve: Self.compensationCurve, kind: .compensation))
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        if !visible { clearMotion(); appearing.removeAll(); trail = nil }
    }

    private func rescale(to scale: PixelScale) {
        geometry.replaceAll(geometry.rows.map { var c = $0; c.heightPx = lines.scale.rescale($0.heightPx, to: scale); return c })
        modelOffsetPx = lines.scale.rescale(modelOffsetPx, to: scale); slackPx = lines.scale.rescale(slackPx, to: scale)
        clearMotion()
    }

    private func clearMotion() { content.removeAll(); rowMotions.removeAll(); morphs.removeAll(); ghosts.removeAll() }

    func realise() {
        let windows = viewportWindows(presented: presentedOffsetPx, includeTrail: true)
        var wanted = Set<Int>()
        for (low, high) in windows { wanted.formUnion(geometry.indices(overlapping: low, high)) }
        let t = now
        for (key, motion) in rowMotions {
            guard let index = geometry.index(of: key), !wanted.contains(index) else { continue }
            let amounts = motion.amounts(at: t), top = Double(geometry.topPx(index)) + amounts.top
            if windows.contains(where: { top + Double(geometry.row(index).heightPx) + amounts.height > $0.0 && top < $0.1 }) { wanted.insert(index) }
        }
        let wantedKeys = Set(wanted.map { geometry.row($0).key })
        for key in Array(layers.keys) where !wantedKeys.contains(key) { layers[key] = nil; appearing[key] = nil }
        for index in wanted.sorted() {
            let key = geometry.row(index).key
            if layers[key] == nil { layers[key] = nextLayer; nextLayer += 1 }
        }
    }

    func beginFrame(_ number: Int) {
        frame = number
        clock.advanceFrame()
        if let running = navigation, now >= running.end { navigation = nil; onEvent?(.navigationMotionEnded(running.id)) }
    }

    func endFrame(anchor: (key: RowKey, pointPx: Px)?) -> FrameSample {
        let t = now
        content.prune(at: t)
        for key in Array(rowMotions.keys) { rowMotions[key]?.prune(at: t); if rowMotions[key]?.isEmpty == true { rowMotions[key] = nil } }
        for key in Array(morphs.keys) where morphs[key]?.isFinished(at: t) == true { morphs[key] = nil }
        ghosts.removeAll { t - $0.begin >= Self.ghostFade }
        for (key, begin) in appearing where t - begin >= Self.appearFade { appearing[key] = nil }
        if let current = trail, current.until <= t { trail = nil }
        if let until = inputActiveUntil, t >= until { inputActiveUntil = nil }
        let sample = self.sample(.frame, anchor: anchor)
        realise()
        return sample
    }

    func opacity(of key: RowKey) -> Double { appearing[key].map { min(1, max(0, (now - $0) / Self.appearFade)) } ?? 1 }

    func sample(_ phase: FrameSample.Phase, frame sampleFrame: Int? = nil, anchor: (key: RowKey, pointPx: Px)? = nil,
                including extraKeys: [RowKey] = []) -> FrameSample {
        let factor = Double(lines.scale.factor), t = now, presented = presentedOffsetPx, viewport = Double(lines.viewportPx)
        var rows: [RowSample] = [], blankPx = 0.0
        if isVisible {
            var indices = Set(geometry.indices(overlapping: presented - 0.5 * viewport, presented + 1.5 * viewport))
            indices.formUnion(layers.keys.lazy.compactMap(geometry.index(of:)))
            indices.formUnion(extraKeys.lazy.compactMap(geometry.index(of:)))
            if let key = anchor?.key, let index = geometry.index(of: key) { indices.insert(index) }
            for index in indices.sorted() {
                let row = geometry.row(index), realised = layers[row.key] != nil
                let motion = rowMotions[row.key]?.amounts(at: t) ?? RowResidualAmounts(top: 0, height: 0)
                let modelTop = Double(geometry.topPx(index)), height = Double(row.heightPx)
                rows.append(RowSample(key: row.key.raw, index: index, flags: row.flags, layer: layers[row.key] ?? 0,
                                      modelTopPt: (modelTop - Double(modelOffsetPx)) / factor, presentedTopPt: (modelTop + motion.top - presented) / factor,
                                      modelHeightPt: height / factor, presentedHeightPt: (height + motion.height) / factor, realised: realised,
                                      rowResidualPt: realised ? motion.top / factor : 0, morphing: realised && morphs[row.key] != nil,
                                      opacity: realised ? opacity(of: row.key) : 0))
            }
            let low = presented + Double(lines.topPx), high = presented + Double(lines.bottomPx)
            for index in geometry.indices(overlapping: low, high) where layers[geometry.row(index).key] == nil {
                blankPx += max(0, min(Double(geometry.bottomPx(index)), high) - max(Double(geometry.topPx(index)), low))
            }
        }
        let departing = isVisible ? ghosts.map { DepartingSample(key: $0.key.raw, layer: $0.layer, opacity: max(0, $0.startOpacity * (1 - (t - $0.begin) / Self.ghostFade))) } : []
        let anchorSample = anchor.map { req in
            let point = Double(req.pointPx)
            return AnchorSample(key: req.key.raw, pointPt: point / factor, presentedYPt: presentedScreenY(of: req.key, point: point).map { $0 / factor },
                                modelYPt: geometry.topPx(of: req.key).map { Double($0 + req.pointPx - modelOffsetPx) / factor },
                                rowResidualPt: layers[req.key] != nil ? (rowMotions[req.key]?.amounts(at: t).top ?? 0) / factor : nil,
                                morphing: morphs[req.key] != nil)
        }
        return FrameSample(frame: sampleFrame ?? frame, time: t, phase: phase, isVisible: isVisible, topPt: Double(lines.topPx) / factor,
                           bottomPt: Double(lines.bottomPx) / factor, pinPt: Double(lines.pinLinePx) / factor, heightPt: viewport / factor,
                           modelOffsetPt: Double(modelOffsetPx) / factor, presentedOffsetPt: presented / factor, bottomSlackPt: Double(slackPx) / factor,
                           rows: rows, departing: departing, mode: mode, anchor: anchorSample, hasInput: isInputActive || mode.tracking != nil,
                           isNavigating: navigation != nil, motions: runningMotions, blankPt: blankPx / factor,
                           scale: lines.scale.factor, rowCount: geometry.count, window: window)
    }
}
