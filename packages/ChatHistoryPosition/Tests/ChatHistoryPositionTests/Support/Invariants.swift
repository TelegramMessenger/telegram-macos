import Foundation
import ChatHistoryPosition

enum InvariantId: String {
    case instant = "INV-INSTANT", anchor = "INV-ANCHOR", side = "INV-SIDE"
    case pin = "INV-PIN", rest = "INV-REST", presence = "INV-PRESENCE"
}

struct Violation: Hashable, CustomStringConvertible {
    var invariant: InvariantId
    var frame: Int
    var key: Int64?
    var detail: String
    var description: String { "\(invariant.rawValue) f\(frame)\(key.map { " key \($0)" } ?? ""): \(detail)" }
}

struct ResidualOrigin {
    var instant: FrameSample
    var duration: Double

    func residuals(of key: Int64) -> (top: Double, height: Double)? {
        guard let row = instant.row(key), row.realised else { return nil }
        return (row.presentedTopPt + instant.presentedOffsetPt - row.modelTopPt - instant.modelOffsetPt, row.presentedHeightPt - row.modelHeightPt)
    }
}

enum Invariants {
    static let tolerancePt = 0.5 + 1e-6, frame = 1.0 / 120, opacityTolerance = 0.01, ghostFade = 0.2
    static let curveSlopeBound = max(PositionCurves.easeOutMaxSlope, PositionCurves.navigationMaxSlope)

    static func instant(before: FrameSample, after: FrameSample, record: TransactionRecord, reference: ReferenceDecision?) -> [Violation]? {
        guard reference?.allowedDiscontinuity == nil, before.isVisible, after.isVisible else { return nil }
        let deleted = Set(record.deleted), renamed = Set(record.renamed.map(\.from))
        var absorbed: [Int64: [RowSample]] = [:]
        for rename in record.renamed { if let row = before.row(rename.from), row.realised { absorbed[rename.to, default: []].append(row) } }
        var evaluated = false, violations: [Violation] = []
        for row in before.rows where row.realised && !deleted.contains(row.key) && !renamed.contains(row.key) {
            guard let next = after.row(row.key), next.realised, before.isVisible(row) || after.isVisible(next) else { continue }
            evaluated = true
            let step = next.presentedTopPt - (([row] + (absorbed[row.key] ?? [])).map(\.presentedTopPt).min() ?? row.presentedTopPt)
            if abs(step) > tolerancePt { violations.append(Violation(invariant: .instant, frame: after.frame, key: row.key, detail: "presented top stepped \(step) pt")) }
        }
        guard before.rows.contains(where: { $0.realised && before.isVisible($0) }) else { return evaluated ? violations : nil }
        let inserted = Set(record.inserted), survivors = Set(record.renamed.map(\.to))
        for row in after.rows where row.realised && after.isVisible(row) && !inserted.contains(row.key) && !survivors.contains(row.key) {
            evaluated = true
            if before.row(row.key)?.realised != true { violations.append(Violation(invariant: .instant, frame: after.frame, key: row.key, detail: "popped into view undrawn")) }
        }
        return evaluated ? violations : nil
    }

    static func anchorAtInstant(before: FrameSample, after: FrameSample, reference: ReferenceDecision?, presentedMayStep: Bool = false) -> [Violation]? {
        guard reference?.exemptsAnchor != true, before.isVisible, after.isVisible,
              let a = before.anchor, let b = after.anchor,
              let modelBefore = a.modelYPt, let modelAfter = b.modelYPt,
              let presentedBefore = a.presentedYPt, let presentedAfter = b.presentedYPt else { return nil }
        var violations: [Violation] = []
        if abs(modelAfter - modelBefore) > tolerancePt {
            violations.append(Violation(invariant: .anchor, frame: after.frame, key: b.key, detail: "anchor model y moved \(modelAfter - modelBefore) pt"))
        }
        let residualDelta = (presentedAfter - modelAfter) - (presentedBefore - modelBefore)
        if !presentedMayStep && a.rowResidualPt != nil && b.rowResidualPt != nil && abs(residualDelta) > tolerancePt {
            violations.append(Violation(invariant: .anchor, frame: after.frame, key: b.key, detail: "added \(residualDelta) pt motion to anchor"))
        }
        return violations
    }

    static func anchorIsStill(_ sample: FrameSample) -> Bool {
        guard let a = sample.anchor, let presented = a.presentedYPt, let model = a.modelYPt else { return false }
        return abs(presented - model) <= tolerancePt && (a.rowResidualPt ?? 0) == 0 && !a.morphing
    }

    static func anchorPointIsStill(_ sample: FrameSample, since earlier: FrameSample?) -> Bool {
        if anchorIsStill(sample) { return true }
        guard let a = sample.anchor, let presented = a.presentedYPt, let model = a.modelYPt, abs(presented - model) <= tolerancePt,
              let earlier, earlier.time < sample.time, let b = earlier.anchor, b.key == a.key, abs(b.pointPt - a.pointPt) <= 1e-9,
              let previous = b.presentedYPt else { return false }
        return abs(previous - presented) <= 1e-6
    }

    static func anchorHolds(instant: FrameSample, sample: FrameSample) -> [Violation]? {
        guard sample.isVisible, let fixed = instant.anchor, let current = sample.anchor, fixed.key == current.key,
              fixed.rowResidualPt != nil, current.rowResidualPt != nil,
              abs(fixed.pointPt - current.pointPt) <= 1e-9, let y0 = fixed.presentedYPt, let y = current.presentedYPt else { return nil }
        return abs(y - y0) > tolerancePt ? [Violation(invariant: .anchor, frame: sample.frame, key: current.key, detail: "anchor presented y moved \(y - y0) pt")] : []
    }

    struct SideClass { var signature: [Int64]; var expectedDisplacement: Double; var below: Bool }

    static func renames(_ record: TransactionRecord) -> [Int64: Int64] {
        Dictionary(record.renamed.map { ($0.from, $0.to) }, uniquingKeysWith: { _, later in later })
    }

    static func anchorRowShift(before: FrameSample, after: FrameSample, record: TransactionRecord) -> (above: Double, below: Double)? {
        guard let anchor = after.anchor, let row = after.row(anchor.key), let previous = before.anchor else { return nil }
        let renamedTo = renames(record), deleted = Set(record.deleted)
        let members = before.rows.filter { !deleted.contains($0.key) && canonical($0.key, aliases: renamedTo) == anchor.key }
        let memberKeys = Set(members.map(\.key))
        guard let held = members.first(where: { $0.key == previous.key }),
              record.changes.contains(where: { memberKeys.contains($0.key) || $0.key == anchor.key }) || members.count > 1,
              let unionTop = members.map(\.modelTopPt).min() else { return nil }
        let pointShift = anchor.pointPt - (held.modelTopPt - unionTop + previous.pointPt)
        return (pointShift, row.modelHeightPt - members.reduce(0) { $0 + $1.modelHeightPt } - pointShift)
    }

    static func sideClasses(before: FrameSample, after: FrameSample, record: TransactionRecord) -> [Int64: SideClass]? {
        guard let anchor = after.anchor, let anchorRow = after.row(anchor.key) else { return nil }
        let afterIndex = Dictionary(after.rows.map { ($0.key, $0.index) }, uniquingKeysWith: { a, _ in a })
        let beforeRows = before.rows.sorted { $0.index < $1.index }
        func boundary(ofDeleted key: Int64) -> Int? {
            guard let position = beforeRows.firstIndex(where: { $0.key == key }) else { return nil }
            for row in beforeRows[(position + 1)...] { if let index = afterIndex[row.key] { return index } }
            return (after.rows.map(\.index).max() ?? -1) + 1
        }
        let renamedTo = renames(record)
        var changes: [(key: Int64, position: Int, delta: Double, boundary: Bool)] = []
        for change in record.changes {
            let target = canonical(change.key, aliases: renamedTo)
            switch change.location {
            case "delete": if let b = boundary(ofDeleted: change.key) { changes.append((change.key, b, change.deltaPt, true)) }
            case "move":
                if let b = boundary(ofDeleted: change.key) { changes.append((target, b, -change.deltaPt, true)) }
                if let p = afterIndex[target] { changes.append((target, p, change.deltaPt, false)) }
            default:
                if let p = afterIndex[target] { changes.append((target, p, change.deltaPt, false)) }
                else if record.deleted.contains(change.key), let b = boundary(ofDeleted: change.key) { changes.append((change.key, b, change.deltaPt, true)) }
            }
        }
        let anchorShift = anchorRowShift(before: before, after: after, record: record)
        let excluded = Set(record.changes.map(\.key) + record.renamed.flatMap { [$0.from, $0.to] } + record.inserted + record.deleted)
        let a = anchorRow.index
        var classes: [Int64: SideClass] = [:]
        for row in after.rows where row.key != anchor.key && !excluded.contains(row.key) && before.row(row.key) != nil {
            let r = row.index, below = r > a, lower = min(a, r), upper = max(a, r)
            let between = changes.filter { $0.position > lower && ($0.position < upper || ($0.boundary && $0.position == upper)) }
            var sum = between.reduce(0) { $0 + $1.delta }, signature = between.map(\.key)
            if let shift = anchorShift {
                let part = below ? shift.below : shift.above
                if abs(part) > 1e-9 { sum += part; signature.append(anchor.key) }
            }
            classes[row.key] = SideClass(signature: signature.sorted(), expectedDisplacement: below ? sum : -sum, below: below)
        }
        return classes
    }

    static func sideAtInstant(before: FrameSample, after: FrameSample, record: TransactionRecord, reference: ReferenceDecision?) -> [Violation]? {
        guard reference?.exemptsAnchor != true, before.isVisible, after.isVisible,
              let classes = sideClasses(before: before, after: after, record: record), !classes.isEmpty else { return nil }
        var violations: [Violation] = []
        for (key, side) in classes.sorted(by: { $0.key < $1.key }) {
            guard let old = before.row(key), let new = after.row(key) else { continue }
            let moved = new.modelTopPt - old.modelTopPt
            if abs(moved - side.expectedDisplacement) > tolerancePt {
                violations.append(Violation(invariant: .side, frame: after.frame, key: key, detail: "model moved \(moved) pt vs \(side.expectedDisplacement) pt"))
            }
        }
        for entry in enteringSeams(before: before, after: after, sample: after, classes: classes) where abs(entry.seam) > tolerancePt {
            violations.append(Violation(invariant: .side, frame: after.frame, key: entry.entering, detail: "enters block \(entry.seam) pt from \(entry.other)"))
        }
        return violations
    }

    static func enteringSeams(before: FrameSample, after: FrameSample, sample: FrameSample, classes: [Int64: SideClass]) -> [(entering: Int64, other: Int64, seam: Double)] {
        let drawn = after.rows.filter(\.realised).sorted { $0.index < $1.index }
        var byEntering: [Int64: [(other: Int64, seam: Double)]] = [:], order: [Int64] = []
        for (above, below) in zip(drawn, drawn.dropFirst()) where below.index == above.index + 1 {
            guard let a = classes[above.key], let b = classes[below.key], a.below == b.below, a.signature == b.signature,
                  let entering = [above, below].first(where: { before.row($0.key)?.realised != true }) else { continue }
            let other = entering.key == above.key ? below.key : above.key
            if let r = before.row(other), abs(r.presentedTopPt - r.modelTopPt) > tolerancePt || abs(r.presentedHeightPt - r.modelHeightPt) > tolerancePt { continue }
            guard let upper = sample.row(above.key), let lower = sample.row(below.key), upper.realised, lower.realised else { continue }
            if let virtual = before.row(entering.key), let placed = after.row(entering.key),
               abs(virtual.presentedTopPt - virtual.modelTopPt) > tolerancePt, !(abs(placed.presentedTopPt - virtual.presentedTopPt) > tolerancePt) { continue }
            if byEntering[entering.key] == nil { order.append(entering.key) }
            byEntering[entering.key, default: []].append((other, lower.presentedTopPt - upper.presentedBottomPt))
        }
        var result: [(entering: Int64, other: Int64, seam: Double)] = []
        for key in order {
            let seams = byEntering[key] ?? []
            if seams.count == 2, let row = sample.row(key) {
                let sorted = seams.compactMap { sample.row($0.other) }.sorted { $0.index < $1.index }
                let touch = sorted.count == 2 && abs((sorted[1].presentedTopPt - sorted[0].presentedBottomPt) - row.presentedHeightPt) <= tolerancePt
                if !touch, let best = seams.min(by: { abs($0.seam) < abs($1.seam) }) { result.append((key, best.other, best.seam)); continue }
            }
            result.append(contentsOf: seams.map { (key, $0.other, $0.seam) })
        }
        return result
    }

    static func sideHolds(before: FrameSample, after: FrameSample, sample: FrameSample, record: TransactionRecord,
                          reference: ReferenceDecision?, anchorStill: Bool) -> [Violation]? {
        guard reference?.exemptsAnchor != true, sample.isVisible, let classes = sideClasses(before: before, after: after, record: record) else { return nil }
        var evaluated = false, groups: [String: [(key: Int64, displacement: Double)]] = [:], violations: [Violation] = []
        for (key, side) in classes.sorted(by: { $0.key < $1.key }) {
            guard let old = before.row(key), old.realised, !old.isMoving, let instant = after.row(key), let current = sample.row(key), current.realised else { continue }
            let displacement = current.presentedTopPt - instant.presentedTopPt
            if side.signature.isEmpty {
                guard anchorStill else { continue }
                evaluated = true
                if abs(displacement) > tolerancePt { violations.append(Violation(invariant: .side, frame: sample.frame, key: key, detail: "row moved \(displacement) pt")) }
            } else { groups["\(side.below) \(side.signature)", default: []].append((key, displacement)) }
        }
        for (_, members) in groups.sorted(by: { $0.key < $1.key }) where members.count > 1 {
            evaluated = true
            let first = members[0]
            for m in members.dropFirst() where abs(m.displacement - first.displacement) > tolerancePt {
                violations.append(Violation(invariant: .side, frame: sample.frame, key: m.key, detail: "not rigid with \(first.key): \(m.displacement) vs \(first.displacement)"))
            }
        }
        for entry in enteringSeams(before: before, after: after, sample: sample, classes: classes) {
            evaluated = true
            if abs(entry.seam) > tolerancePt { violations.append(Violation(invariant: .side, frame: sample.frame, key: entry.entering, detail: "leaves \(entry.other) by \(entry.seam) pt")) }
        }
        return evaluated ? violations : nil
    }

    static func pinError(_ sample: FrameSample) -> Double? {
        guard sample.isVisible, sample.mode.kind == .pinned, sample.window.containsNewest, !sample.rows.isEmpty else { return nil }
        let ordered = sample.rows.sorted { $0.index < $1.index }
        guard let last = ordered.last, last.index == sample.rowCount - 1, let target = ordered.last(where: { !$0.flags.contains(.sponsored) }) else { return nil }
        let revealed = Double(sample.mode.pin?.revealedTrailingPx ?? 0) / Double(max(1, sample.scale))
        let newestError = last.presentedBottomPt + sample.bottomSlackPt - sample.pinPt
        let tucks = target.index == last.index || target.modelBottomPt + sample.modelOffsetPt >= sample.bottomPt - sample.topPt
        return tucks ? min(target.presentedBottomPt - sample.pinPt + revealed, newestError) : newestError
    }

    static func pin(previous: FrameSample?, current: FrameSample) -> [Violation]? {
        guard let e = pinError(current) else { return nil }
        if current.isAtRest { return abs(e) > tolerancePt ? [Violation(invariant: .pin, frame: current.frame, detail: "pinned off by \(e) pt")] : [] }
        guard let previous, let before = pinError(previous), !current.hasInput else { return nil }
        if (before > tolerancePt && e < -tolerancePt) || (before < -tolerancePt && e > tolerancePt) {
            return [Violation(invariant: .pin, frame: current.frame, detail: "pin overshot: \(before) then \(e)")]
        }
        return abs(e) > abs(before) + tolerancePt ? [Violation(invariant: .pin, frame: current.frame, detail: "pin diverged: \(before) then \(e)")] : []
    }

    static func rest(sample: FrameSample) -> [Violation]? {
        guard sample.isVisible, sample.isAtRest else { return nil }
        var violations: [Violation] = []
        func fail(_ key: Int64?, _ detail: String) { violations.append(Violation(invariant: .rest, frame: sample.frame, key: key, detail: detail)) }
        if abs(sample.presentedOffsetPt - sample.modelOffsetPt) > tolerancePt { fail(nil, "presented offset differs from model at rest") }
        let ordered = sample.rows.filter(\.realised).sorted { $0.index < $1.index }
        for row in ordered where abs(row.presentedTopPt - row.modelTopPt) > tolerancePt || abs(row.presentedHeightPt - row.modelHeightPt) > tolerancePt {
            fail(row.key, "presented differs from model at rest")
        }
        for (a, b) in zip(ordered, ordered.dropFirst()) where b.index == a.index + 1 && abs(b.presentedTopPt - a.presentedBottomPt) > tolerancePt {
            fail(b.key, "rows do not touch: \(b.presentedTopPt - a.presentedBottomPt) pt after \(a.key)")
        }
        guard sample.rowCount > 0 else { return violations }
        let first = ordered.first { $0.index == 0 }, last = ordered.first { $0.index == sample.rowCount - 1 }
        var covered = sample.topPt
        for row in ordered where row.presentedBottomPt > covered && row.presentedTopPt < sample.bottomPt {
            if row.presentedTopPt > covered + tolerancePt && row.index != 0 { fail(row.key, "[TOP, BOT] uncovered from \(covered) to \(row.presentedTopPt)") }
            covered = max(covered, row.presentedBottomPt)
        }
        if covered < sample.bottomPt - tolerancePt && !(last.map { $0.presentedBottomPt <= covered + tolerancePt } ?? false) { fail(nil, "[TOP, BOT] uncovered below \(covered)") }
        if let first, first.presentedTopPt > sample.topPt + tolerancePt {
            if !sample.window.containsOldest { if !sample.pagesOutstanding.contains(.older) { fail(first.key, "older edge visible without page") } }
            else if !(last.map { abs($0.presentedBottomPt + sample.bottomSlackPt - sample.pinPt) <= tolerancePt } ?? false) { fail(first.key, "oldest top rests below TOP") }
        }
        if let last {
            let bottom = last.presentedBottomPt + sample.bottomSlackPt
            if !sample.window.containsNewest {
                if last.presentedBottomPt < sample.bottomPt - tolerancePt && !sample.pagesOutstanding.contains(.newer) { fail(last.key, "newer edge visible without page") }
            } else if bottom < sample.pinPt - tolerancePt { fail(last.key, "newest bottom rests above pin line") }
        }
        return violations
    }

    static func canonical(_ key: Int64, aliases: [Int64: Int64]) -> Int64 {
        var current = key, steps = 0
        while let next = aliases[current], next != current, steps < 64 { current = next; steps += 1 }
        return current
    }

    static func presence(before: FrameSample, after: FrameSample, record: TransactionRecord?, reference: ReferenceDecision?, origin: ResidualOrigin? = nil) -> [Violation]? {
        guard before.isVisible, after.isVisible, reference?.allowedDiscontinuity != .hidden else { return nil }
        let elapsed = max(0, after.time - before.time), drop = elapsed / ghostFade + opacityTolerance
        let discontinuity = reference?.allowedDiscontinuity, withoutGhost = discontinuity?.removesRowsWithoutGhost == true
        let teleported = discontinuity == .teleport, keepsEveryVisibleRow = record != nil && discontinuity == nil
        let deleted = Set(record?.deleted ?? [])
        let renamedTo = Dictionary((record?.renamed ?? []).map { ($0.from, $0.to) }, uniquingKeysWith: { a, _ in a })
        let pixel = 1 / Double(max(1, after.scale))
        var evaluated = false, violations: [Violation] = []
        func fail(_ key: Int64, _ detail: String) { violations.append(Violation(invariant: .presence, frame: after.frame, key: key, detail: detail)) }
        func mustBeDrawn(_ row: RowSample, as key: Int64) -> Bool {
            if keepsEveryVisibleRow { return true }
            let modelTop: Double, modelHeight: Double
            if let next = after.row(key) { modelTop = next.modelTopPt + after.modelOffsetPt - after.presentedOffsetPt; modelHeight = next.modelHeightPt }
            else if record == nil { modelTop = row.modelTopPt + before.modelOffsetPt - after.presentedOffsetPt; modelHeight = row.modelHeightPt }
            else { return false }
            let topRes = teleported ? 0 : row.presentedTopPt + before.presentedOffsetPt - row.modelTopPt - before.modelOffsetPt
            let hRes = teleported ? 0 : row.presentedHeightPt - row.modelHeightPt
            var topStepBound = topRes, hStepBound = hRes
            if let origin, origin.duration > 0, let start = origin.residuals(of: row.key) {
                let frac = curveSlopeBound * elapsed / origin.duration
                topStepBound = (topRes < 0 ? -1 : 1) * min(abs(topRes), abs(start.top) * frac)
                hStepBound = (hRes < 0 ? -1 : 1) * min(abs(hRes), abs(start.height) * frac)
            }
            for ts in [0, topStepBound] {
                for hs in [0, hStepBound] {
                    let top = modelTop + topRes - ts
                    if min(top + modelHeight + hRes - hs, after.bottomPt) - max(top, after.topPt) < pixel { return false }
                }
            }
            return true
        }
        for row in before.rows where row.realised && row.opacity > 0 && before.isVisible(row) {
            evaluated = true
            if let target = renamedTo[row.key] {
                guard let survivor = after.row(target), survivor.realised else {
                    if mustBeDrawn(row, as: target) { fail(row.key, "renamed into \(target), undrawn") }
                    continue
                }
                let layers = Set(before.rows.filter { $0.key == target || renamedTo[$0.key] == target }.map(\.layer))
                if !layers.contains(survivor.layer) { fail(row.key, "renamed into \(target) without keeping layer") }
                if discontinuity == nil && (survivor.presentedTopPt > row.presentedTopPt + tolerancePt || survivor.presentedBottomPt < row.presentedBottomPt - tolerancePt) {
                    fail(row.key, "renamed into \(target) without covering old rect")
                }
            } else if deleted.contains(row.key) {
                if !withoutGhost, !(after.departing.first(where: { $0.key == row.key }).map { $0.opacity >= row.opacity - drop } ?? false) { fail(row.key, "deleted row left without ghost") }
            } else if let next = after.row(row.key), next.realised {
                if next.opacity < row.opacity - drop { fail(row.key, "opacity fell without deletion") }
            } else if mustBeDrawn(row, as: row.key) { fail(row.key, "visible row not drawn") }
        }
        for ghost in before.departing where ghost.opacity > drop && !withoutGhost {
            evaluated = true
            if !(after.departing.first(where: { $0.key == ghost.key && $0.layer == ghost.layer }).map { $0.opacity >= ghost.opacity - drop } ?? false) { fail(ghost.key, "fading row vanished") }
        }
        for key in record?.inserted ?? [] {
            guard let row = after.row(key), row.realised else { continue }
            evaluated = true
            if !(row.presentedBottomPt > 0 && row.presentedTopPt < after.heightPt) && row.opacity < 1 - opacityTolerance { fail(key, "offscreen insert faded in") }
        }
        return evaluated ? violations : nil
    }

    static func doubleDraw(_ sample: FrameSample, aliases: [Int64: Int64]) -> [Violation]? {
        guard sample.isVisible else { return nil }
        let reps = sample.rows.filter { $0.realised && $0.opacity > 0.5 }.map(\.key) + sample.departing.filter { $0.opacity > 0.5 }.map(\.key)
        guard !reps.isEmpty else { return nil }
        var seen: [Int64: Int64] = [:], violations: [Violation] = []
        for key in reps {
            let id = canonical(key, aliases: aliases)
            if let other = seen[id] { violations.append(Violation(invariant: .presence, frame: sample.frame, key: key, detail: "double draw: \(key) and \(other)")) }
            else { seen[id] = key }
        }
        return violations
    }
}
