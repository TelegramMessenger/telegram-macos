import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

enum LabOpening {
    case oldest
    case newest
    case row(Int, pointPt: Double, screenYPt: Double)
}

final class PointKeeper: PositionDecider {
    private(set) var geometry = ReferenceGeometry()
    private(set) var lines: Lines
    private(set) var offset: Px = 0
    private(set) var anchor: (key: RowKey, pointPx: Px, screenYPx: Px)?
    private(set) var pinned: Bool
    private var sequence: UInt64 = 0
    private var minted: UInt64 = 0
    private let opening: LabOpening

    init(lines: Lines, opening: LabOpening = .oldest) {
        self.lines = lines
        self.opening = opening
        if case .newest = opening { pinned = true } else { pinned = false }
    }

    func mintIntentId() -> IntentId {
        minted += 1
        return IntentId(raw: minted)
    }

    func mintLockId() -> LockId {
        minted += 1
        return LockId(raw: minted)
    }

    private var range: ClosedRange<Px> {
        let newest = geometry.totalPx - lines.pinLinePx
        return min(-lines.topPx, newest)...newest
    }

    private var pinOffset: Px {
        let newest = range.upperBound
        guard let pinRow = geometry.lastPinTarget(scanLimit: 64) else { return newest }
        if pinRow.index < geometry.count - 1 && pinRow.bottomPx < lines.readablePx { return newest }
        return min(pinRow.bottomPx - lines.pinLinePx, newest)
    }

    private func clamp(_ value: Px) -> Px {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private func expected() -> ExpectedGeometry {
        ExpectedGeometry(offsetPx: offset, documentPx: geometry.totalPx, bottomSlackPx: 0, rowCount: geometry.count,
                         firstKey: geometry.first()?.key, lastKey: geometry.last()?.key, anchorRowTopScreenPx: nil)
    }

    private func decision(_ anchor: DecisionAnchor, _ motion: Motion, reason: InstantReason? = nil) -> Decision {
        sequence += 1
        let mode = pinned ? ModeSummary(kind: .pinned, pin: .tucked) : ModeSummary(kind: .reading)
        return Decision(sequence: sequence, offsetPx: offset, anchor: anchor, motion: motion, mode: mode, expected: expected(), instantReason: reason)
    }

    private func screenAnchor() -> DecisionAnchor {
        guard let a = anchor, let index = geometry.index(of: a.key) else { return .none }
        return .point(ScreenAnchor(key: a.key, index: index, pointPx: a.pointPx, screenYPx: a.screenYPx))
    }

    private func index(_ point: InsertPoint) -> Int {
        switch point {
        case .start: return 0
        case .end: return geometry.count
        case .index(let i): return min(max(i, 0), geometry.count)
        case .after(let key): return geometry.index(of: key).map { $0 + 1 } ?? geometry.count
        case .before(let key): return geometry.index(of: key) ?? 0
        }
    }

    private func apply(_ op: RowOp) {
        switch op {
        case .replaceWindow(let rows):
            geometry.replaceAll(rows)
        case .insert(let rows, let point):
            _ = geometry.insert(rows, at: index(point))
        case .delete(let keys):
            for key in keys {
                if anchor?.key == key { anchor = nil }
                _ = geometry.remove(key)
            }
        case .deleteRun(let first, let count):
            guard let start = geometry.index(of: first) else { return }
            let keys = (start..<min(geometry.count, start + count)).compactMap { geometry.row(atIndex: $0)?.key }
            apply(.delete(keys))
        case .update(let key, let height, let location, _):
            if let a = anchor, a.key == key, let old = geometry.heightPx(of: key) {
                anchor = (key, location.map(pointPx: a.pointPx, oldHeightPx: old, newHeightPx: height), a.screenYPx)
            }
            geometry.setHeight(key, height)
        case .rename(let key, let newKey):
            if geometry.rename(key, to: newKey), let a = anchor, a.key == key {
                anchor = (newKey, a.pointPx, a.screenYPx)
            }
        case .regroup(let members, let spec, let location):
            let indices = members.compactMap { geometry.index(of: $0) }.sorted()
            guard let first = indices.first, let firstRow = geometry.row(atIndex: first) else { return }
            let runHeight = indices.reduce(Px(0)) { $0 + (geometry.row(atIndex: $1)?.heightPx ?? 0) }
            if let a = anchor, members.contains(a.key), let memberTop = geometry.topPx(of: a.key) {
                let point = location.mapIntoRegroup(memberOffsetPx: memberTop - firstRow.topPx, pointPx: a.pointPx, runHeightPx: runHeight,
                                                    newHeightPx: spec.heightPx)
                anchor = (spec.key, point, a.screenYPx)
            }
            for key in members { _ = geometry.remove(key) }
            _ = geometry.insert([spec], at: first)
        case .setFlags(let key, let flags):
            geometry.setFlags(key, flags)
        case .move(let key, let point, _):
            guard let row = geometry.remove(key) else { return }
            _ = geometry.insert([RowSpec(key: row.key, heightPx: row.heightPx, flags: row.flags, order: row.order)], at: index(point))
        }
    }

    private func open() -> Decision {
        switch opening {
        case .oldest:
            offset = clamp(-lines.topPx)
            if let first = geometry.first() { anchor = (first.key, 0, first.topPx - offset) }
            return decision(screenAnchor(), .instant, reason: .openingFrameZero)
        case .newest:
            offset = pinOffset
            return decision(.edge(.tucked), .instant, reason: .openingFrameZero)
        case .row(let index, let pointPt, let screenYPt):
            guard let row = geometry.row(atIndex: index) else { return decision(.none, .instant, reason: .openingFrameZero) }
            let point = lines.scale.px(pointPt)
            let screen = lines.scale.px(screenYPt)
            offset = clamp(row.topPx + point - screen)
            anchor = (row.key, point, row.topPx + point - offset)
            return decision(screenAnchor(), .instant, reason: .openingFrameZero)
        }
    }

    func apply(_ transaction: PositionTransaction, snapshot: Snapshot) -> Decision {
        if let newLines = transaction.lines { lines = newLines }
        let opening = geometry.count == 0
        for op in transaction.ops { apply(op) }
        if opening { return open() }
        for intent in transaction.intents {
            if case .jump(let jump) = intent.kind, case .loaded(let key) = jump.target, let top = geometry.topPx(of: key) {
                pinned = false
                offset = clamp(top - lines.topPx)
                anchor = (key, 0, top - offset)
                return decision(screenAnchor(), .instant, reason: .instantPlacement)
            }
        }
        if pinned {
            offset = pinOffset
            return decision(.edge(.tucked), .animated(.rows))
        }
        guard let a = anchor, let top = geometry.topPx(of: a.key) else { return decision(.none, .instant) }
        offset = clamp(top + a.pointPx - a.screenYPx)
        return decision(screenAnchor(), .animated(.rows))
    }

    func handle(_ event: PositionEvent, snapshot: Snapshot) -> Decision {
        offset = snapshot.modelOffsetPx
        if let top = snapshot.top, !pinned {
            anchor = (top.key, top.pointPx, top.screenYPx)
        }
        return decision(.none, .instant)
    }
}

final class DiscontinuityReferee: PositionReferee {
    private func reference(_ discontinuity: Discontinuity?, _ exemptions: Set<RecordFlag> = []) -> ReferenceDecision {
        ReferenceDecision(offsetPx: 0, documentPx: 0, keys: [], mode: ModeSummary(kind: .reading), governing: "test",
                          allowedDiscontinuity: discontinuity, exemptions: exemptions)
    }

    func apply(_ transaction: PositionTransaction, snapshot: Snapshot) -> ReferenceDecision {
        for intent in transaction.intents {
            switch intent.kind {
            case .jump(let jump) where !jump.animated: return reference(.instantPlacement, [.intentPlacement])
            case .open: return reference(.openingFrameZero, [.intentPlacement])
            default: break
            }
        }
        return reference(nil)
    }

    func handle(_ event: PositionEvent, snapshot: Snapshot) -> ReferenceDecision {
        reference(nil)
    }
}
