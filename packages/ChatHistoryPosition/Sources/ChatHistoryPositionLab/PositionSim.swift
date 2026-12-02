import Foundation
import ChatHistoryPosition

public enum SimInput: Hashable {
    case panBegan
    case pan(dyPoints: Double)
    case panEnded(velocity: Double)
    case wheel(lines: Int)
    case key(SimKey)
    case scrollerDrag(toOffsetPoints: Double, frames: Int)
    case selectionAutoscroll(dyPoints: Double, frames: Int)
}

public enum SimKey: Hashable {
    case pageDown
    case pageUp
    case home
    case end
    case space
    case shiftSpace
}

public struct SimApplication: Hashable {
    public var sequence: UInt64 = 0
    public var time: Double = 0
    public var changes: [ChangeRecord] = []
    public var deleted: [Int64] = []
    public var inserted: [Int64] = []
    public var renamed: [RenameRecord] = []
    public var animated = false
    public var motionDuration: Double = 0
    public var teleported = false
    public var farStart = false
    public var geometryMismatch = false
    public var solvedOffsetPx: Px = 0

    public init() {}
}

public struct PresentedSpan: Hashable {
    public var top: Double
    public var bottom: Double
}

struct SimNavigation: Hashable {
    var id: IntentId
    var targetPx: Px
    var end: Double
    var style: NavigationStyle
    var towardNewestEdge: Bool
}

struct SimGhost: Hashable {
    var key: RowKey
    var layer: Int64
    var contentTopPx: Double
    var heightPx: Double
    var begin: Double
    var startOpacity: Double
}

struct SimHighlight: Hashable {
    var id: IntentId
    var startedAt: Double
    var duration: Double
    var fadeFrom: Double?
    var fadeDuration: Double
}

public final class PositionSim: PositionSurface {
    public struct Options: Hashable {
        public var lazyMarginViewports = 0.125
        public var residualFoldLimit = 2
        public var restartOnUpdate = true
        public var carousel = false
        public var elastic = true
        public var coalescesPerFrame = true
        public var pageAnswerFrames = 3
        public var preloadAnswerFrames = 12
        public var ghostFade = 0.2
        public var appearFade = 0.2
        public var compensationCurve = MotionCurve.easeOut(duration: 0.2)
        public var resumeCurveMinimum = 0.15
        public var wheelSettle = 0.1

        public init() {}
    }

    public weak var eventSink: PositionEventSink?
    public let options: Options
    public let clock: VirtualClock
    public private(set) var lines: Lines
    public private(set) var frame = 0
    public private(set) var isVisible = true
    public private(set) var lastApplication = SimApplication()
    public private(set) var commitsThisFrame = 0
    public private(set) var mode = ModeSummary.empty
    public private(set) var window = WindowEdges.whole
    public private(set) var unsupportedInputs = 0

    let geometry = SimGeometry()
    var modelOffsetPx: Px = 0
    var slackPx: Px = 0
    var content = SimContentMotion()
    var rowMotions: [RowKey: SimRowMotion] = [:]
    var morphs: [RowKey: InnerMorph] = [:]
    var appearing: [RowKey: Double] = [:]
    var ghosts: [SimGhost] = []
    var layers: [RowKey: Int64] = [:]
    var everRealised: Set<RowKey> = []
    var recreated: Set<RowKey> = []
    var navigation: SimNavigation?
    var trail: (low: Double, high: Double, until: Double)?
    var highlights: [RowKey: SimHighlight] = [:]
    private var pendingWheelPx: [Px] = []
    private var inputActiveUntil: Double?
    private var appliedInputPx: Px?
    private var nextLayer: Int64 = 1
    private var linesBeforeOps: Lines
    private var presentedBeforeOps: [RowKey: (span: PresentedSpan, opacity: Double)] = [:]
    private var geometryBeforeOps: SimGeometrySnapshot?
    private var renamedOrigins: [RowKey: RowKey] = [:]
    private var mergedSpans: [RowKey: (top: Px, height: Px)] = [:]
    private var mergedRanges: [RowKey: ClosedRange<Int>] = [:]
    private var drawnBeforeOps: Set<RowKey> = []
    private var motionsBeforeOps: [RowKey: SimRowMotion] = [:]
    private var morphedKeys: Set<RowKey> = []
    private let inners: [RowKey: InnerLayout]

    public init(world: World, options: Options = Options(), clock: VirtualClock = VirtualClock()) {
        self.options = options
        self.clock = clock
        lines = world.lines
        linesBeforeOps = world.lines
        var inners: [RowKey: InnerLayout] = [:]
        for row in world.history {
            if let inner = row.inner { inners[RowKey(row.key)] = inner }
        }
        self.inners = inners
    }

    var now: Double { clock.now.seconds }

    public var realisedKeys: Set<RowKey> { Set(layers.keys) }
    public var rowCount: Int { geometry.count }
    public var documentPx: Px { geometry.totalPx }
    public var keys: [RowKey] { geometry.keys }
    public var modelOffset: Px { modelOffsetPx }
    public var isNavigating: Bool { navigation != nil }
    public var bottomSlackPx: Px { slackPx }

    public func modelTopPx(of key: RowKey) -> Px? { geometry.topPx(of: key) }
    public func modelHeightPx(of key: RowKey) -> Px? { geometry.row(of: key)?.heightPx }

    public var scrollRange: ClosedRange<Px> {
        let newest = geometry.totalPx + slackPx - lines.pinLinePx
        return min(-lines.topPx, newest)...newest
    }

    public var newestOffsetPx: Px { pinOffset(.tucked) }

    public var presentedOffsetPx: Double { Double(modelOffsetPx) + content.amount(at: now) }

    public var isAtRest: Bool { runningMotions == 0 && navigation == nil && !isInputActive }

    public var isInputActive: Bool { inputActiveUntil.map { now < $0 } ?? false || !pendingWheelPx.isEmpty }

    var runningMotions: Int {
        content.residuals.count + rowMotions.values.filter { !$0.isEmpty }.count + morphs.count + ghosts.count + appearing.count
    }

    func pinOffset(_ pin: PinTarget) -> Px {
        let newest = scrollRange.upperBound
        guard let index = geometry.lastPinTargetIndex() else { return newest }
        let bottom = geometry.bottomPx(index)
        if index < geometry.count - 1 && bottom < lines.readablePx { return newest }
        return min(bottom - lines.pinLinePx + pin.revealedTrailingPx, newest)
    }

    public func clampToRange(_ offset: Px) -> Px {
        let range = scrollRange
        return min(max(offset, range.lowerBound), range.upperBound)
    }

    func inner(for key: RowKey, heightPx: Px) -> SimInner {
        SimInner.make(inners[key], heightPx: heightPx, scale: lines.scale)
    }

    public func presentedContentSpan(of key: RowKey) -> PresentedSpan? {
        guard let index = geometry.index(of: key) else { return nil }
        let row = geometry.row(index)
        let top = Double(geometry.topPx(index)) + (rowMotions[key]?.amounts(at: now).top ?? 0)
        let height = Double(row.heightPx) + (rowMotions[key]?.amounts(at: now).height ?? 0)
        return PresentedSpan(top: top, bottom: top + height)
    }

    public func presentedScreenY(of key: RowKey, pointPx: Px) -> Double? {
        presentedScreenY(of: key, point: Double(pointPx))
    }

    func presentedScreenY(of key: RowKey, point: Double) -> Double? {
        guard let span = presentedContentSpan(of: key) else { return nil }
        let local = morphs[key]?.presentedPoint(point, at: now) ?? point
        return span.top + local - presentedOffsetPx
    }

    public func modelScreenY(of key: RowKey, pointPx: Px) -> Double? {
        geometry.topPx(of: key).map { Double($0 + pointPx - modelOffsetPx) }
    }

    func contentLocal(of row: SimRow) -> (top: Double, bottom: Double) {
        let top = Double(row.inner.headerPx)
        return (top, top + Double(row.inner.contentPx(height: row.heightPx)))
    }

    func presentedContentLocal(of row: SimRow) -> (top: Double, bottom: Double) {
        let model = contentLocal(of: row)
        guard layers[row.key] != nil, let morph = morphs[row.key] else { return model }
        return morph.presentedContent(top: model.top, bottom: model.bottom, at: now)
    }

    public func presentedContentRect(of key: RowKey) -> PresentedSpan? {
        guard let row = geometry.row(of: key), let span = presentedContentSpan(of: key) else { return nil }
        let local = presentedContentLocal(of: row)
        return PresentedSpan(top: span.top + local.top - presentedOffsetPx, bottom: span.top + local.bottom - presentedOffsetPx)
    }

    public func presentedRect(of key: RowKey) -> PresentedRowRect? {
        guard let span = presentedContentSpan(of: key) else { return nil }
        let top = span.top - presentedOffsetPx
        return PresentedRowRect(key: key, screenTopPx: Px(top.rounded()), heightPx: Px((span.bottom - span.top).rounded()))
    }

    public func snapshot(at time: PositionTime) -> Snapshot {
        Snapshot(time: time, frame: Int64(frame), modelOffsetPx: modelOffsetPx, presentedOffsetPx: Px(presentedOffsetPx.rounded()),
                 top: presentedTop(), input: isInputActive ? .tracking(.wheel) : .idle, overscrollPx: 0, isVisible: isVisible)
    }

    func presentedTop() -> PresentedPoint? {
        guard geometry.count > 0 else { return nil }
        let presented = presentedOffsetPx
        let line = Double(lines.topPx)
        let epsilon = Double(lines.epsilonPx)
        let start = geometry.indexContaining(Px((presented + line).rounded(.down))) ?? (presented + line < 0 ? 0 : geometry.count - 1)
        let low = max(0, start - 3)
        let high = min(geometry.count - 1, start + 3)
        for index in low...high {
            let row = geometry.row(index)
            guard row.heightPx > 0, row.flags.isDisjoint(with: .readingExcluded),
                  let top = presentedScreenY(of: row.key, point: 0),
                  let bottom = presentedScreenY(of: row.key, point: Double(row.heightPx)), bottom > line + epsilon else { continue }
            if top >= line {
                return PresentedPoint(key: row.key, pointPx: 0, screenYPx: Px(top.rounded()))
            }
            return PresentedPoint(key: row.key, pointPx: Px((line - top).rounded()), screenYPx: lines.topPx)
        }
        return nil
    }

    public func apply(_ decision: Decision, publish transaction: PositionTransaction?) {
        let t = now
        commitsThisFrame += 1
        var application = SimApplication()
        application.sequence = decision.sequence
        application.time = t
        linesBeforeOps = lines
        if let newLines = transaction?.lines {
            if newLines.scale != lines.scale {
                rescale(to: newLines.scale)
                linesBeforeOps = newLines
            }
            lines = newLines
        }
        if let edges = transaction?.window { window = edges }
        slackPx = decision.bottomSlackPx
        mode = decision.mode
        let animated: MotionCurve? = {
            guard isVisible, case .animated(let curve) = decision.motion else { return nil }
            return curve
        }()
        application.animated = animated != nil
        application.motionDuration = animated?.duration ?? 0
        let ops = transaction?.ops ?? []
        var resumeAfterOps = false
        if case .retarget = decision.navigation {
            suspend(at: t)
        } else if !ops.isEmpty, navigation != nil {
            suspend(at: t)
            resumeAfterOps = true
        }
        let oldOffset = modelOffsetPx
        let presentedBefore = presentedOffsetPx
        var old: [RowKey: (top: Px, height: Px)] = [:]
        presentedBeforeOps.removeAll(keepingCapacity: true)
        renamedOrigins.removeAll(keepingCapacity: true)
        mergedSpans.removeAll(keepingCapacity: true)
        mergedRanges.removeAll(keepingCapacity: true)
        morphedKeys.removeAll(keepingCapacity: true)
        let carriesMotion = animated != nil || !rowMotions.isEmpty
        geometryBeforeOps = !ops.isEmpty && carriesMotion ? geometry.snapshot() : nil
        drawnBeforeOps = geometryBeforeOps == nil ? [] : Set(layers.keys)
        motionsBeforeOps = geometryBeforeOps == nil ? [:] : rowMotions
        for key in layers.keys {
            guard let index = geometry.index(of: key) else { continue }
            old[key] = (geometry.topPx(index), geometry.row(index).heightPx)
            if !ops.isEmpty, let span = presentedContentSpan(of: key) { presentedBeforeOps[key] = (span, opacity(of: key)) }
        }
        if animated != nil, !ops.isEmpty {
            let viewport = Double(lines.viewportPx)
            let low = min(Double(modelOffsetPx), presentedBefore) - viewport
            let high = max(Double(modelOffsetPx), presentedBefore) + 2 * viewport
            for index in geometry.indices(overlapping: low, high) {
                let row = geometry.row(index)
                guard old[row.key] == nil else { continue }
                old[row.key] = (geometry.topPx(index), row.heightPx)
            }
            for key in rowMotions.keys where old[key] == nil {
                guard let index = geometry.index(of: key) else { continue }
                old[key] = (geometry.topPx(index), geometry.row(index).heightPx)
            }
        }
        var inserted: [RowKey] = []
        for op in ops {
            apply(op, animated: animated, old: &old, inserted: &inserted, application: &application)
        }
        presentedBeforeOps.removeAll(keepingCapacity: true)
        let starting: NavigationStart? = {
            if case .start(let start) = decision.navigation { return start }
            return nil
        }()
        let solved: Px
        switch decision.anchor {
        case .point(let anchor):
            if let top = geometry.topPx(of: anchor.key) {
                solved = top + anchor.pointPx - anchor.screenYPx
            } else {
                solved = decision.offsetPx
                application.geometryMismatch = true
            }
        case .edge(let pin):
            solved = pinOffset(pin)
        case .none:
            solved = starting != nil ? oldOffset : decision.offsetPx
        }
        application.solvedOffsetPx = solved
        modelOffsetPx = clampToRange(solved)
        if starting == nil, !resumeAfterOps, !isRetarget(decision.navigation), modelOffsetPx != decision.offsetPx {
            application.geometryMismatch = true
        }
        if let curve = animated {
            let edge = isEdge(decision.anchor) && !old.isEmpty
            if options.restartOnUpdate { restartMorphs(at: t, curve: curve) }
            if let snapshot = geometryBeforeOps {
                let presentedAfter = edge ? presentedBefore : Double(modelOffsetPx) + content.amount(at: t)
                admitEnteringRows(into: &old, snapshot: snapshot, inserted: Set(inserted), presentedAfter: presentedAfter)
            }
            addResiduals(old: old, oldOffset: oldOffset, edge: edge, curve: curve, at: t)
        } else {
            if let snapshot = geometryBeforeOps {
                admitEnteringRows(into: &old, snapshot: snapshot, inserted: Set(inserted), presentedAfter: presentedOffsetPx, touchingOnly: true)
            }
            if !isEdge(decision.anchor) {
                shiftGhosts(by: Double(modelOffsetPx - oldOffset))
            }
        }
        geometryBeforeOps = nil
        drawnBeforeOps.removeAll(keepingCapacity: true)
        motionsBeforeOps.removeAll(keepingCapacity: true)
        switch decision.navigation {
        case .start(let start):
            startNavigation(start, at: t, application: &application)
            if modelOffsetPx != decision.offsetPx { application.geometryMismatch = true }
        case .retarget(let retarget):
            resume(toward: retarget.targetOffsetPx, minimumRemaining: retarget.minimumRemaining, at: t)
            if modelOffsetPx != decision.offsetPx { application.geometryMismatch = true }
        case .cancel(let id):
            if navigation?.id == id {
                navigation = nil
                trail = nil
            }
        case .none:
            if resumeAfterOps {
                resume(toward: decision.offsetPx, minimumRemaining: options.resumeCurveMinimum, at: t)
            }
        }
        if animated != nil {
            let viewport = Double(lines.viewportPx)
            let presentedOffset = presentedOffsetPx
            for key in inserted {
                guard let span = presentedContentSpan(of: key) else { continue }
                let y = span.top - presentedOffset
                if y < viewport && span.bottom - presentedOffset > 0 { appearing[key] = t }
            }
        }
        for command in decision.highlights {
            applyHighlight(command)
        }
        for kind in decision.cancelledTimers {
            clock.cancel(kind)
        }
        for request in decision.timers {
            clock.schedule(request) { [weak self] fired in
                guard let self = self else { return }
                self.eventSink?.surface(self, emitted: .timer(fired))
            }
        }
        realise()
        lastApplication = application
    }

    private func isEdge(_ anchor: DecisionAnchor) -> Bool {
        if case .edge = anchor { return true }
        return false
    }

    private func isRetarget(_ command: NavigationCommand) -> Bool {
        if case .retarget = command { return true }
        return false
    }

    private func apply(_ op: RowOp, animated: MotionCurve?, old: inout [RowKey: (top: Px, height: Px)], inserted: inout [RowKey],
                       application: inout SimApplication) {
        let scale = lines.scale
        switch op {
        case .insert(let specs, let point):
            let index = insertionIndex(point)
            geometry.insert(specs.map { SimRow(key: $0.key, heightPx: $0.heightPx, flags: $0.flags, order: $0.order, inner: inner(for: $0.key, heightPx: $0.heightPx)) }, at: index)
            for spec in specs {
                inserted.append(spec.key)
                application.inserted.append(spec.key.raw)
                application.changes.append(ChangeRecord(key: spec.key.raw, deltaPt: scale.points(spec.heightPx), location: "insert"))
            }
        case .delete(let keys):
            for key in keys { delete(key, animated: animated, old: &old, application: &application) }
        case .deleteRun(let first, let count):
            guard let start = geometry.index(of: first) else { return }
            let keys = (start..<min(geometry.count, start + count)).map { geometry.row($0).key }
            for key in keys { delete(key, animated: animated, old: &old, application: &application) }
        case .update(let key, let heightPx, let location, _):
            guard let index = geometry.index(of: key) else { return }
            var row = geometry.row(index)
            let newHeight = RowSpec.storableHeight(heightPx)
            let oldHeight = row.heightPx
            let contentFrom = presentedContentLocal(of: row)
            row.inner = row.inner.changed(from: oldHeight, to: newHeight, at: location)
            row.heightPx = newHeight
            geometry.set(row, at: index)
            morph(key, from: oldHeight, to: newHeight, at: location, contentFrom: contentFrom, animated: animated)
            application.changes.append(ChangeRecord(key: key.raw, deltaPt: scale.points(newHeight - oldHeight), location: String(describing: location)))
        case .rename(let key, let newKey):
            guard let index = geometry.index(of: key), !geometry.contains(newKey) else { return }
            var row = geometry.row(index)
            row.key = newKey
            geometry.set(row, at: index)
            transfer(from: key, to: newKey, old: &old)
            renamedOrigins[newKey] = renamedOrigins.removeValue(forKey: key) ?? key
            application.renamed.append(RenameRecord(from: key.raw, to: newKey.raw))
        case .regroup(let members, let spec, let location):
            let indices = members.compactMap { geometry.index(of: $0) }.sorted()
            guard let first = indices.first else { return }
            let ordered = indices.map { geometry.row($0).key }
            let spans = ordered.compactMap { originalFrame(of: $0) }
            let origins = ordered.compactMap { member in mergedRanges[member] ?? originalPosition(of: member).map { $0...$0 } }
            let oldHeight = indices.reduce(Px(0)) { $0 + geometry.row($1).heightPx }
            let designated = ordered.contains(spec.key) ? [spec.key] : []
            let source = (designated + ordered).first { layers[$0] != nil }
            for index in indices.reversed() {
                geometry.remove(at: index)
            }
            geometry.insert([SimRow(key: spec.key, heightPx: spec.heightPx, flags: spec.flags, order: spec.order, inner: inner(for: spec.key, heightPx: spec.heightPx))], at: first)
            if let source = source, source != spec.key {
                transfer(from: source, to: spec.key, old: &old)
            }
            for member in ordered where member != spec.key {
                dropPresentation(member)
                old[member] = nil
                application.renamed.append(RenameRecord(from: member.raw, to: spec.key.raw))
            }
            renamedOrigins[spec.key] = nil
            if let low = origins.map({ $0.lowerBound }).min(), let high = origins.map({ $0.upperBound }).max() {
                mergedRanges[spec.key] = low...high
            }
            if let top = spans.map({ $0.top }).min(), let bottom = spans.map({ $0.top + $0.height }).max() {
                mergedSpans[spec.key] = (top, bottom - top)
                if source != nil { old[spec.key] = (top, bottom - top) }
            }
            if let curve = animated, layers[spec.key] != nil, let merged = geometry.row(of: spec.key) {
                var morph = InnerMorph()
                morph.add(LocationInverse(location: location, oldHeightPx: oldHeight, newHeightPx: spec.heightPx), at: now, curve: curve,
                          contentFrom: contentLocal(of: merged))
                morphs[spec.key] = morph
            } else {
                morphs[spec.key] = nil
            }
            morphedKeys.insert(spec.key)
            application.changes.append(ChangeRecord(key: spec.key.raw, deltaPt: scale.points(spec.heightPx - oldHeight), location: "regroup"))
        case .replaceWindow(let specs):
            let kept = Set(specs.map { $0.key })
            for key in geometry.keys where !kept.contains(key) {
                delete(key, animated: animated, old: &old, application: &application)
            }
            let present = Set(geometry.keys)
            var resized: [(key: RowKey, from: Px, to: Px, contentFrom: (top: Double, bottom: Double))] = []
            geometry.replaceAll(specs.map { spec in
                guard let previous = geometry.row(of: spec.key) else {
                    return SimRow(key: spec.key, heightPx: spec.heightPx, flags: spec.flags, order: spec.order, inner: inner(for: spec.key, heightPx: spec.heightPx))
                }
                guard previous.heightPx != spec.heightPx else {
                    return SimRow(key: spec.key, heightPx: spec.heightPx, flags: spec.flags, order: spec.order, inner: previous.inner)
                }
                resized.append((spec.key, previous.heightPx, spec.heightPx, presentedContentLocal(of: previous)))
                return SimRow(key: spec.key, heightPx: spec.heightPx, flags: spec.flags, order: spec.order,
                              inner: previous.inner.changed(from: previous.heightPx, to: spec.heightPx, at: .whole))
            })
            for change in resized {
                morph(change.key, from: change.from, to: change.to, at: .whole, contentFrom: change.contentFrom, animated: animated)
                application.changes.append(ChangeRecord(key: change.key.raw, deltaPt: scale.points(change.to - change.from), location: String(describing: ChangeLocation.whole)))
            }
            for spec in specs where !present.contains(spec.key) {
                inserted.append(spec.key)
                application.inserted.append(spec.key.raw)
            }
        case .setFlags(let key, let flags):
            guard let index = geometry.index(of: key) else { return }
            var row = geometry.row(index)
            row.flags = flags
            geometry.set(row, at: index)
        case .move(let key, let point, let order):
            guard let index = geometry.index(of: key) else { return }
            var row = geometry.remove(at: index)
            if let order = order { row.order = order }
            geometry.insert([row], at: insertionIndex(point))
            application.changes.append(ChangeRecord(key: key.raw, deltaPt: scale.points(row.heightPx), location: "move"))
        }
    }

    private func morph(_ key: RowKey, from oldHeight: Px, to newHeight: Px, at location: ChangeLocation, contentFrom: (top: Double, bottom: Double),
                       animated: MotionCurve?) {
        morphedKeys.insert(key)
        guard let curve = animated, layers[key] != nil else {
            morphs[key] = nil
            return
        }
        var morph = morphs[key] ?? InnerMorph()
        morph.add(LocationInverse(location: location, oldHeightPx: oldHeight, newHeightPx: newHeight), at: now, curve: curve, contentFrom: contentFrom)
        morphs[key] = morph
    }

    private func originalFrame(of key: RowKey) -> (top: Px, height: Px)? {
        if let span = mergedSpans[key] { return span }
        return geometryBeforeOps?.frame(of: renamedOrigins[key] ?? key)
    }

    private func originalPosition(of key: RowKey) -> Int? {
        geometryBeforeOps?.positions[renamedOrigins[key] ?? key]
    }

    private func blockMotion(of key: RowKey, snapshot: SimGeometrySnapshot, touchingOnly: Bool = false) -> SimRowMotion? {
        guard let range = mergedRanges[key] ?? originalPosition(of: key).map({ $0...$0 }) else { return nil }
        let t = now
        let oldTop = Double(snapshot.tops[range.lowerBound])
        let oldBottom = Double(snapshot.tops[range.upperBound] + snapshot.rows[range.upperBound].heightPx)
        let previous = range.lowerBound - 1
        if previous >= 0, drawnBeforeOps.contains(snapshot.rows[previous].key) {
            let motion = motionsBeforeOps[snapshot.rows[previous].key]
            let amounts = motion?.amounts(at: t) ?? RowResidualAmounts(top: 0, height: 0)
            let presentedBottom = Double(snapshot.tops[previous] + snapshot.rows[previous].heightPx) + amounts.top + amounts.height
            if abs(presentedBottom - oldTop) <= 1 { return motion?.followingEdge(bottom: true) }
        }
        let next = range.upperBound + 1
        if next < snapshot.rows.count, drawnBeforeOps.contains(snapshot.rows[next].key) {
            let motion = motionsBeforeOps[snapshot.rows[next].key]
            let presentedTop = Double(snapshot.tops[next]) + (motion?.amounts(at: t).top ?? 0)
            if abs(presentedTop - oldBottom) <= 1 { return motion?.followingEdge(bottom: false) }
        }
        if touchingOnly {
            let previousDrawn = previous >= 0 && drawnBeforeOps.contains(snapshot.rows[previous].key)
            let nextDrawn = next < snapshot.rows.count && drawnBeforeOps.contains(snapshot.rows[next].key)
            if previousDrawn && !nextDrawn { return motionsBeforeOps[snapshot.rows[previous].key]?.followingEdge(bottom: true) }
            if nextDrawn && !previousDrawn { return motionsBeforeOps[snapshot.rows[next].key]?.followingEdge(bottom: false) }
            return nil
        }
        var below = range.upperBound + 1
        var above = range.lowerBound - 1
        while below < snapshot.rows.count || above >= 0 {
            if below < snapshot.rows.count, drawnBeforeOps.contains(snapshot.rows[below].key) {
                return motionsBeforeOps[snapshot.rows[below].key]?.followingEdge(bottom: false)
            }
            if above >= 0, drawnBeforeOps.contains(snapshot.rows[above].key) {
                return motionsBeforeOps[snapshot.rows[above].key]?.followingEdge(bottom: true)
            }
            below += 1
            above -= 1
        }
        return nil
    }

    private func restartMorphs(at t: Double, curve: MotionCurve) {
        for key in Array(morphs.keys) where !morphedKeys.contains(key) {
            guard var morph = morphs[key], !morph.isFinished(at: t), let row = geometry.row(of: key) else { continue }
            let contentFrom = presentedContentLocal(of: row)
            morph.add(.identity(heightPx: row.heightPx), at: t, curve: curve, contentFrom: contentFrom)
            morphs[key] = morph
        }
    }

    private func admitEnteringRows(into old: inout [RowKey: (top: Px, height: Px)], snapshot: SimGeometrySnapshot, inserted: Set<RowKey>,
                                   presentedAfter: Double, touchingOnly: Bool = false) {
        let viewport = Double(lines.viewportPx)
        let margin = (viewport * options.lazyMarginViewports).rounded(.up)
        var windows = [(Double(modelOffsetPx) - margin, Double(modelOffsetPx) + viewport + margin)]
        if presentedAfter != Double(modelOffsetPx) {
            windows.append((presentedAfter - margin, presentedAfter + viewport + margin))
        }
        for (low, high) in windows {
            for index in geometry.indices(overlapping: low, high) {
                let key = geometry.row(index).key
                guard layers[key] == nil, old[key] == nil, !inserted.contains(key), let frame = originalFrame(of: key) else { continue }
                old[key] = frame
                if let motion = blockMotion(of: key, snapshot: snapshot, touchingOnly: touchingOnly), !motion.isEmpty { rowMotions[key] = motion }
            }
        }
    }

    private func insertionIndex(_ point: InsertPoint) -> Int {
        switch point {
        case .start: return 0
        case .end: return geometry.count
        case .index(let i): return min(max(i, 0), geometry.count)
        case .after(let key): return geometry.index(of: key).map { $0 + 1 } ?? geometry.count
        case .before(let key): return geometry.index(of: key) ?? 0
        }
    }

    private func delete(_ key: RowKey, animated: MotionCurve?, old: inout [RowKey: (top: Px, height: Px)], application: inout SimApplication) {
        guard let index = geometry.index(of: key) else { return }
        let row = geometry.row(index)
        if animated != nil, let layer = layers[key], let before = presentedBeforeOps[key] {
            let screenTop = before.span.top - presentedOffsetPx
            let screenBottom = before.span.bottom - presentedOffsetPx
            if min(screenBottom, Double(linesBeforeOps.bottomPx)) - max(screenTop, Double(linesBeforeOps.topPx)) > 0 {
                ghosts.append(SimGhost(key: key, layer: layer, contentTopPx: before.span.top, heightPx: before.span.bottom - before.span.top,
                                       begin: now, startOpacity: before.opacity))
            }
        }
        geometry.remove(at: index)
        dropPresentation(key)
        old[key] = nil
        application.deleted.append(key.raw)
        application.changes.append(ChangeRecord(key: key.raw, deltaPt: -lines.scale.points(row.heightPx), location: "delete"))
    }

    private func transfer(from key: RowKey, to newKey: RowKey, old: inout [RowKey: (top: Px, height: Px)]) {
        layers[newKey] = layers.removeValue(forKey: key)
        rowMotions[newKey] = rowMotions.removeValue(forKey: key)
        morphs[newKey] = morphs.removeValue(forKey: key)
        appearing[newKey] = appearing.removeValue(forKey: key)
        if let highlight = highlights.removeValue(forKey: key) { highlights[newKey] = highlight }
        old[newKey] = old.removeValue(forKey: key)
        if everRealised.remove(key) != nil { everRealised.insert(newKey) }
    }

    private func dropPresentation(_ key: RowKey) {
        layers[key] = nil
        rowMotions[key] = nil
        morphs[key] = nil
        appearing[key] = nil
        recreated.remove(key)
    }

    private func addResiduals(old: [RowKey: (top: Px, height: Px)], oldOffset: Px, edge: Bool, curve: MotionCurve, at t: Double) {
        let shift = Double(modelOffsetPx - oldOffset)
        for (key, before) in old {
            guard let index = geometry.index(of: key) else { continue }
            let newTop = geometry.topPx(index)
            let newHeight = geometry.row(index).heightPx
            let top = edge ? Double(before.top - newTop) : Double(before.top - newTop) + shift
            let height = Double(before.height - newHeight)
            var motion = rowMotions[key] ?? SimRowMotion()
            if options.restartOnUpdate {
                motion.restart(adding: top, height: height, at: t, curve: curve)
            } else {
                motion.add(top: top, height: height, at: t, curve: curve, foldLimit: options.residualFoldLimit)
            }
            rowMotions[key] = motion.isEmpty ? nil : motion
        }
        if options.restartOnUpdate {
            for key in Array(rowMotions.keys) where old[key] == nil {
                guard var motion = rowMotions[key] else { continue }
                motion.restart(adding: 0, height: 0, at: t, curve: curve)
                rowMotions[key] = motion.isEmpty ? nil : motion
            }
        }
        if edge {
            let follow = Double(oldOffset - modelOffsetPx)
            if options.restartOnUpdate {
                content.restart(adding: follow, at: t, curve: curve)
            } else {
                content.addPinFollow(follow, at: t, curve: curve, foldLimit: options.residualFoldLimit)
            }
        } else {
            if options.restartOnUpdate {
                content.restart(adding: 0, at: t, curve: curve)
            }
            shiftGhosts(by: shift)
        }
    }

    private func shiftGhosts(by shift: Double) {
        guard shift != 0 else { return }
        for i in ghosts.indices {
            ghosts[i].contentTopPx += shift
        }
    }

    private func suspend(at t: Double) {
        guard content.hasNavigation || !content.isEmpty else { return }
        let exact = presentedOffsetPx
        let range = scrollRange
        let presented = min(max(exact, Double(range.lowerBound)), Double(range.upperBound))
        content.removeAll()
        let rounded = Px(presented.rounded())
        let compensation = exact - Double(rounded)
        modelOffsetPx = rounded
        content.add(SimResidual(amount: compensation, begin: t, curve: options.compensationCurve, kind: .compensation))
    }

    private func resume(toward target: Px, minimumRemaining: Double, at t: Double) {
        guard var running = navigation else { return }
        let remaining = max(running.end - t, minimumRemaining)
        let clamped = clampToRange(target)
        content.add(SimResidual(amount: Double(modelOffsetPx - clamped), begin: t, curve: .easeOut(duration: remaining), kind: .navigation))
        extendTrail(from: Double(modelOffsetPx), to: Double(clamped), until: t + remaining + 0.05)
        modelOffsetPx = clamped
        running.targetPx = clamped
        running.end = t + remaining
        navigation = running
    }

    private func startNavigation(_ start: NavigationStart, at t: Double, application: inout SimApplication) {
        let presented = presentedOffsetPx
        let viewport = Double(lines.viewportPx)
        let target = clampToRange(start.targetOffsetPx)
        let targetValue = Double(target)
        let forcedTeleport = start.style == .carousel && !options.carousel
        let far = forcedTeleport || abs(presented - targetValue) > viewport
        let from: Double
        if far {
            content.removeAll()
            rowMotions.removeAll()
            morphs.removeAll()
            let range = scrollRange
            let farFrom = presented < targetValue ? targetValue - viewport : targetValue + viewport
            from = min(max(farFrom, Double(range.lowerBound)), Double(range.upperBound))
            ghosts.removeAll()
            application.teleported = abs(from - presented) > viewport || forcedTeleport
            application.farStart = true
        } else {
            from = Double(modelOffsetPx)
        }
        content.add(SimResidual(amount: from - targetValue, begin: t, curve: start.curve, kind: .navigation))
        trail = nil
        extendTrail(from: from, to: targetValue, until: t + start.curve.duration + 0.05)
        modelOffsetPx = target
        navigation = SimNavigation(id: start.id, targetPx: target, end: t + start.curve.duration, style: start.style, towardNewestEdge: start.towardNewestEdge)
    }

    private func extendTrail(from: Double, to: Double, until: Double) {
        let low = min(from, to)
        let high = max(from, to)
        if let current = trail, current.until > now {
            trail = (min(current.low, low), max(current.high, high), max(current.until, until))
        } else {
            trail = (low, high, until)
        }
    }

    public func finishMotions() {
        guard let running = navigation, now >= running.end else { return }
        navigation = nil
        eventSink?.surface(self, emitted: .navigationMotionEnded(running.id))
    }

    private func applyHighlight(_ command: HighlightCommand) {
        switch command {
        case .start(let start):
            highlights[start.key] = SimHighlight(id: start.id, startedAt: start.startedAt.seconds, duration: start.duration, fadeFrom: nil, fadeDuration: 0)
        case .moved(let from, let to, let id):
            if let record = highlights[from], record.id == id {
                highlights[from] = nil
                highlights[to] = record
            }
        case .fadeOut(let key, let id, let from, let duration):
            if var record = highlights[key], record.id == id {
                record.fadeFrom = from.seconds
                record.fadeDuration = duration
                highlights[key] = record
            }
        case .clear(let key, let id):
            if highlights[key]?.id == id { highlights[key] = nil }
        }
    }

    func highlightOpacity(_ record: SimHighlight, at t: Double) -> Double {
        if let from = record.fadeFrom {
            let start = PositionCurves.focusOpacity(at: from - record.startedAt, duration: record.duration)
            return PositionCurves.supersessionFade(from: start, elapsed: t - from, duration: record.fadeDuration)
        }
        return PositionCurves.focusOpacity(at: t - record.startedAt, duration: record.duration)
    }

    public func input(_ input: SimInput) {
        switch input {
        case .wheel(let count):
            pendingWheelPx.append(lines.scale.px(PositionCurves.lineScrollPoints * Double(count)))
        case .key, .scrollerDrag, .selectionAutoscroll, .pan, .panBegan, .panEnded:
            unsupportedInputs += 1
        }
    }

    public func stepInput() {
        appliedInputPx = nil
        guard !pendingWheelPx.isEmpty else { return }
        let delta = pendingWheelPx.reduce(0, +)
        pendingWheelPx.removeAll()
        freezeForInput()
        let before = modelOffsetPx
        modelOffsetPx = clampToRange(modelOffsetPx + delta)
        appliedInputPx = modelOffsetPx - before
        inputActiveUntil = now + options.wheelSettle
        realise()
        eventSink?.surface(self, emitted: .inputStep(.wheel, settleAfter: options.wheelSettle))
    }

    private func freezeForInput() {
        guard !content.isEmpty else { return }
        let exact = presentedOffsetPx
        let range = scrollRange
        let clamped = min(max(exact, Double(range.lowerBound)), Double(range.upperBound))
        content.removeAll()
        navigation = nil
        trail = nil
        let rounded = Px(clamped.rounded())
        modelOffsetPx = rounded
        content.add(SimResidual(amount: exact - Double(rounded), begin: now, curve: options.compensationCurve, kind: .compensation))
    }

    public func setVisible(_ visible: Bool) {
        isVisible = visible
        guard !visible else { return }
        content.removeAll()
        rowMotions.removeAll()
        morphs.removeAll()
        ghosts.removeAll()
        appearing.removeAll()
        trail = nil
    }

    private func rescale(to scale: PixelScale) {
        let rows = geometry.rows.map { row -> SimRow in
            var copy = row
            copy.heightPx = lines.scale.rescale(row.heightPx, to: scale)
            copy.inner = SimInner(headerPx: lines.scale.rescale(row.inner.headerPx, to: scale), appendixPx: lines.scale.rescale(row.inner.appendixPx, to: scale))
            return copy
        }
        geometry.replaceAll(rows)
        modelOffsetPx = lines.scale.rescale(modelOffsetPx, to: scale)
        slackPx = lines.scale.rescale(slackPx, to: scale)
        content.removeAll()
        rowMotions.removeAll()
        morphs.removeAll()
        ghosts.removeAll()
    }

    public func prune() {
        let t = now
        content.prune(at: t)
        for key in Array(rowMotions.keys) {
            rowMotions[key]?.prune(at: t)
            if rowMotions[key]?.isEmpty == true { rowMotions[key] = nil }
        }
        for key in Array(morphs.keys) where morphs[key]?.isFinished(at: t) == true {
            morphs[key] = nil
        }
        ghosts.removeAll { t - $0.begin >= options.ghostFade }
        for (key, begin) in appearing where t - begin >= options.appearFade {
            appearing[key] = nil
        }
        if let current = trail, current.until <= t { trail = nil }
        if let until = inputActiveUntil, t >= until { inputActiveUntil = nil }
    }

    public func realise() {
        let viewport = Double(lines.viewportPx)
        let margin = (viewport * options.lazyMarginViewports).rounded(.up)
        var windows: [(Double, Double)] = [(Double(modelOffsetPx) - margin, Double(modelOffsetPx) + viewport + margin)]
        let presented = presentedOffsetPx
        if presented != Double(modelOffsetPx) {
            windows.append((presented - margin, presented + viewport + margin))
        }
        if let current = trail, current.until > now {
            windows.append((current.low - margin, current.high + viewport + margin))
        }
        var wanted = Set<Int>()
        for (low, high) in windows {
            for index in geometry.indices(overlapping: low, high) {
                wanted.insert(index)
            }
        }
        let t = now
        for (key, motion) in rowMotions {
            guard let index = geometry.index(of: key), !wanted.contains(index) else { continue }
            let amounts = motion.amounts(at: t)
            let top = Double(geometry.topPx(index)) + amounts.top
            let bottom = top + Double(geometry.row(index).heightPx) + amounts.height
            if windows.contains(where: { bottom > $0.0 && top < $0.1 }) { wanted.insert(index) }
        }
        let wantedKeys = Set(wanted.map { geometry.row($0).key })
        for key in Array(layers.keys) where !wantedKeys.contains(key) {
            layers[key] = nil
            appearing[key] = nil
            recreated.remove(key)
        }
        for index in wanted.sorted() {
            let key = geometry.row(index).key
            guard layers[key] == nil else { continue }
            layers[key] = nextLayer
            nextLayer += 1
            if everRealised.contains(key) { recreated.insert(key) }
            everRealised.insert(key)
        }
    }

    public func idlePass() {
        realise()
    }

    public func beginFrame(_ number: Int? = nil) {
        frame = number ?? frame + 1
        commitsThisFrame = 0
        clock.advanceFrame()
        finishMotions()
    }

    public func endFrame(anchor: (key: RowKey, pointPx: Px, screenYPx: Px?)? = nil) -> FrameSample {
        prune()
        let sample = self.sample(.frame, anchor: anchor)
        idlePass()
        return sample
    }

    @discardableResult
    public func tick() -> FrameSample {
        beginFrame()
        stepInput()
        return endFrame()
    }

    func opacity(of key: RowKey) -> Double {
        guard let begin = appearing[key] else { return 1 }
        return min(1, max(0, (now - begin) / options.appearFade))
    }

    public var blankPx: Double {
        guard isVisible else { return 0 }
        let presented = presentedOffsetPx
        let low = presented + Double(lines.topPx)
        let high = presented + Double(lines.bottomPx)
        var blank = 0.0
        for index in geometry.indices(overlapping: low, high) where layers[geometry.row(index).key] == nil {
            let top = Double(geometry.topPx(index))
            let bottom = Double(geometry.bottomPx(index))
            blank += max(0, min(bottom, high) - max(top, low))
        }
        return blank
    }

    public func sample(_ phase: FrameSample.Phase, frame sampleFrame: Int? = nil, anchor: (key: RowKey, pointPx: Px, screenYPx: Px?)? = nil,
                       including extraKeys: [RowKey] = []) -> FrameSample {
        let scale = lines.scale
        let factor = Double(scale.factor)
        let t = now
        let presented = presentedOffsetPx
        let viewport = Double(lines.viewportPx)
        var rows: [RowSample] = []
        if isVisible {
            var indices = Set(geometry.indices(overlapping: presented - 0.5 * viewport, presented + 1.5 * viewport))
            for key in layers.keys {
                if let index = geometry.index(of: key) { indices.insert(index) }
            }
            for key in highlights.keys {
                if let index = geometry.index(of: key) { indices.insert(index) }
            }
            if let key = anchor?.key, let index = geometry.index(of: key) { indices.insert(index) }
            for key in extraKeys {
                if let index = geometry.index(of: key) { indices.insert(index) }
            }
            for index in indices.sorted() {
                let row = geometry.row(index)
                let realised = layers[row.key] != nil
                let motion = rowMotions[row.key]?.amounts(at: t) ?? RowResidualAmounts(top: 0, height: 0)
                let modelTop = Double(geometry.topPx(index))
                let height = Double(row.heightPx)
                let presentedTop = modelTop + motion.top - presented
                let morph = realised ? morphs[row.key] : nil
                let content = presentedContentLocal(of: row)
                rows.append(RowSample(key: row.key.raw, index: index, flags: row.flags, layer: layers[row.key] ?? 0,
                                      modelTopPt: (modelTop - Double(modelOffsetPx)) / factor, presentedTopPt: presentedTop / factor,
                                      modelHeightPt: height / factor, presentedHeightPt: (height + motion.height) / factor, realised: realised,
                                      contentTopPt: (presentedTop + content.top) / factor,
                                      contentBottomPt: (presentedTop + content.bottom) / factor,
                                      rowResidualPt: realised ? motion.top / factor : 0, morphing: morph != nil, opacity: realised ? opacity(of: row.key) : 0,
                                      recreated: recreated.contains(row.key)))
            }
        }
        let departing = isVisible ? ghosts.map { ghost in
            DepartingSample(key: ghost.key.raw, layer: ghost.layer, screenTopPt: (ghost.contentTopPx - presented) / factor, heightPt: ghost.heightPx / factor,
                            opacity: max(0, ghost.startOpacity * (1 - (t - ghost.begin) / options.ghostFade)))
        } : []
        let anchorSample = anchor.map { request -> AnchorSample in
            let point = Double(request.pointPx)
            let realised = layers[request.key] != nil
            return AnchorSample(key: request.key.raw, pointPt: point / factor, screenYPt: request.screenYPx.map { Double($0) / factor },
                                presentedYPt: presentedScreenY(of: request.key, point: point).map { $0 / factor },
                                modelYPt: modelScreenY(of: request.key, pointPx: request.pointPx).map { $0 / factor },
                                rowResidualPt: realised ? (rowMotions[request.key]?.amounts(at: t).top ?? 0) / factor : nil,
                                morphing: morphs[request.key] != nil)
        }
        let highlightSamples = highlights.compactMap { key, record -> HighlightSample? in
            guard isVisible, layers[key] != nil else { return nil }
            return HighlightSample(key: key.raw, id: record.id.raw, startedAt: record.startedAt, opacity: highlightOpacity(record, at: t), fading: record.fadeFrom != nil)
        }.sorted { $0.key < $1.key }
        return FrameSample(frame: sampleFrame ?? frame, time: t, phase: phase, isVisible: isVisible, topPt: Double(lines.topPx) / factor,
                           bottomPt: Double(lines.bottomPx) / factor, pinPt: Double(lines.pinLinePx) / factor, heightPt: viewport / factor,
                           modelOffsetPt: Double(modelOffsetPx) / factor, presentedOffsetPt: presented / factor, bottomSlackPt: Double(slackPx) / factor,
                           rows: rows, departing: departing, mode: mode, anchor: anchorSample,
                           input: appliedInputPx.map { InputSample(kind: .wheel, appliedDeltaPt: Double($0) / factor) }
                            ?? (isInputActive || mode.tracking != nil ? InputSample(kind: .wheel, appliedDeltaPt: 0) : nil),
                           navigation: navigation.map { NavigationSample(id: $0.id.raw, targetPt: Double($0.targetPx) / factor, style: String(describing: $0.style), endsAt: $0.end) },
                           highlights: highlightSamples, commits: commitsThisFrame, motions: runningMotions, blankPt: blankPx / factor,
                           geometry: GeometrySample(scale: scale.factor, offsetPx: modelOffsetPx, documentPx: geometry.totalPx, bottomSlackPx: slackPx,
                                                    rowCount: geometry.count, firstKey: geometry.rows.first?.key.raw, lastKey: geometry.rows.last?.key.raw),
                           window: window)
    }
}
