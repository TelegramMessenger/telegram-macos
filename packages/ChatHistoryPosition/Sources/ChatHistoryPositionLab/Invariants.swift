import Foundation
import ChatHistoryPosition

public enum InvariantId: String, Codable {
    case instant = "INV-INSTANT"
    case anchor = "INV-ANCHOR"
    case side = "INV-SIDE"
    case pin = "INV-PIN"
    case gesture = "INV-GESTURE"
    case nav = "INV-NAV"
    case rest = "INV-REST"
    case motion = "INV-MOTION"
    case highlight = "INV-HL"
    case once = "INV-ONCE"
    case hold = "INV-HOLD"
    case commit = "INV-COMMIT"
    case cost = "INV-COST"
    case presence = "INV-PRESENCE"
    case reference = "REF-DIFF"
}

public struct Violation: Codable, Hashable, CustomStringConvertible {
    public var invariant: InvariantId
    public var frame: Int
    public var key: Int64?
    public var detail: String

    public init(invariant: InvariantId, frame: Int, key: Int64? = nil, detail: String) {
        self.invariant = invariant
        self.frame = frame
        self.key = key
        self.detail = detail
    }

    public var description: String {
        "\(invariant.rawValue) f\(frame)\(key.map { " key \($0)" } ?? ""): \(detail)"
    }
}

public struct OracleConfiguration {
    public var tolerancePt = 0.5 + 1e-6
    public var frame = 1.0 / 120
    public var highlightTolerance = 0.01
    public var opacityTolerance = 0.01
    public var ghostFade = 0.2
    public var curveSlopeBound = max(PositionCurves.easeOutMaxSlope, PositionCurves.navigationMaxSlope)
    public var coalescing = true

    public init() {}
}

public struct ResidualOrigin {
    public var instant: FrameSample
    public var duration: Double

    public init(instant: FrameSample, duration: Double) {
        self.instant = instant
        self.duration = duration
    }

    func residuals(of key: Int64) -> (top: Double, height: Double)? {
        guard let row = instant.row(key), row.realised else { return nil }
        return (row.presentedTopPt + instant.presentedOffsetPt - row.modelTopPt - instant.modelOffsetPt, row.presentedHeightPt - row.modelHeightPt)
    }
}

public enum Invariants {
    static let contentReplacingLocations: Set<String> = ["regroup"]

    public static func instant(before: FrameSample, after: FrameSample, record: TransactionRecord, reference: ReferenceDecision?,
                               tolerance: Double) -> [Violation]? {
        guard reference?.allowedDiscontinuity == nil, before.isVisible, after.isVisible else { return nil }
        let deleted = Set(record.deleted)
        let renamed = Set(record.renamed.map { $0.from })
        let replaced = Set(record.changes.filter { contentReplacingLocations.contains($0.location) }.map { $0.key })
        var absorbed: [Int64: [RowSample]] = [:]
        for rename in record.renamed {
            if let row = before.row(rename.from), row.realised { absorbed[rename.to, default: []].append(row) }
        }
        var evaluated = false
        var violations: [Violation] = []
        for row in before.rows where row.realised && !deleted.contains(row.key) && !renamed.contains(row.key) {
            guard let next = after.row(row.key), next.realised, before.isVisible(row) || after.isVisible(next) else { continue }
            evaluated = true
            let group = [row] + (absorbed[row.key] ?? [])
            let step = next.presentedTopPt - (group.map { $0.presentedTopPt }.min() ?? row.presentedTopPt)
            if abs(step) > tolerance {
                violations.append(Violation(invariant: .instant, frame: after.frame, key: row.key, detail: "presented top stepped \(step) pt at the update"))
                continue
            }
            guard !replaced.contains(row.key) else { continue }
            let contentTop = next.contentTopPt - row.contentTopPt
            let contentBottom = next.contentBottomPt - row.contentBottomPt
            if abs(contentTop) > tolerance || abs(contentBottom) > tolerance {
                violations.append(Violation(invariant: .instant, frame: after.frame, key: row.key,
                                            detail: "content rect stepped \(contentTop) / \(contentBottom) pt at the update"))
            }
        }
        guard before.rows.contains(where: { $0.realised && before.isVisible($0) }) else { return evaluated ? violations : nil }
        let inserted = Set(record.inserted)
        let survivors = Set(record.renamed.map { $0.to })
        for row in after.rows where row.realised && after.isVisible(row) && !inserted.contains(row.key) && !survivors.contains(row.key) {
            evaluated = true
            if before.row(row.key)?.realised != true {
                violations.append(Violation(invariant: .instant, frame: after.frame, key: row.key,
                                            detail: "popped into view at the update without having been drawn"))
            }
        }
        return evaluated ? violations : nil
    }

    public static func anchorAtInstant(before: FrameSample, after: FrameSample, reference: ReferenceDecision?, tolerance: Double,
                                       presentedMayStep: Bool = false) -> [Violation]? {
        guard reference?.exemptsAnchor != true, before.isVisible, after.isVisible,
              let a = before.anchor, let b = after.anchor,
              let modelBefore = a.modelYPt, let modelAfter = b.modelYPt,
              let presentedBefore = a.presentedYPt, let presentedAfter = b.presentedYPt else { return nil }
        var violations: [Violation] = []
        if abs(modelAfter - modelBefore) > tolerance {
            violations.append(Violation(invariant: .anchor, frame: after.frame, key: b.key, detail: "model screen y of the anchor point moved \(modelAfter - modelBefore) pt at the update"))
        }
        let residualBefore = presentedBefore - modelBefore
        let residualAfter = presentedAfter - modelAfter
        let drawnInBoth = a.rowResidualPt != nil && b.rowResidualPt != nil
        if !presentedMayStep && drawnInBoth && abs(residualAfter - residualBefore) > tolerance {
            violations.append(Violation(invariant: .anchor, frame: after.frame, key: b.key, detail: "the update added \(residualAfter - residualBefore) pt of motion to the anchor point"))
        }
        return violations
    }

    public static func anchorIsStill(_ sample: FrameSample, tolerance: Double) -> Bool {
        guard let a = sample.anchor, let presented = a.presentedYPt, let model = a.modelYPt else { return false }
        return abs(presented - model) <= tolerance && (a.rowResidualPt ?? 0) == 0 && !a.morphing
    }

    public static func anchorPointIsStill(_ sample: FrameSample, since earlier: FrameSample?, tolerance: Double) -> Bool {
        if anchorIsStill(sample, tolerance: tolerance) { return true }
        guard let a = sample.anchor, let presented = a.presentedYPt, let model = a.modelYPt, abs(presented - model) <= tolerance,
              let earlier = earlier, earlier.time < sample.time, let b = earlier.anchor, b.key == a.key, abs(b.pointPt - a.pointPt) <= 1e-9,
              let previous = b.presentedYPt else { return false }
        return abs(previous - presented) <= 1e-6
    }

    public static func anchorHolds(instant: FrameSample, sample: FrameSample, tolerance: Double) -> [Violation]? {
        guard sample.isVisible, let fixed = instant.anchor, let current = sample.anchor, fixed.key == current.key,
              fixed.rowResidualPt != nil, current.rowResidualPt != nil,
              abs(fixed.pointPt - current.pointPt) <= 1e-9, let y0 = fixed.presentedYPt, let y = current.presentedYPt else { return nil }
        guard abs(y - y0) > tolerance else { return [] }
        return [Violation(invariant: .anchor, frame: sample.frame, key: current.key, detail: "anchor point presented y moved \(y - y0) pt during the update's motion")]
    }

    struct SideClass {
        var signature: [Int64]
        var expectedDisplacement: Double
        var below: Bool
    }

    static func renames(_ record: TransactionRecord) -> [Int64: Int64] {
        Dictionary(record.renamed.map { ($0.from, $0.to) }, uniquingKeysWith: { _, later in later })
    }

    static func anchorRowShift(before: FrameSample, after: FrameSample, record: TransactionRecord) -> (above: Double, below: Double)? {
        guard let anchor = after.anchor, let row = after.row(anchor.key), let previous = before.anchor else { return nil }
        let renamedTo = renames(record)
        let deleted = Set(record.deleted)
        let members = before.rows.filter { !deleted.contains($0.key) && canonical($0.key, aliases: renamedTo) == anchor.key }
        let memberKeys = Set(members.map { $0.key })
        guard let held = members.first(where: { $0.key == previous.key }),
              record.changes.contains(where: { memberKeys.contains($0.key) || $0.key == anchor.key }) || members.count > 1,
              let unionTop = members.map({ $0.modelTopPt }).min() else { return nil }
        let unionHeight = members.reduce(0) { $0 + $1.modelHeightPt }
        let pointShift = anchor.pointPt - (held.modelTopPt - unionTop + previous.pointPt)
        return (pointShift, row.modelHeightPt - unionHeight - pointShift)
    }

    static func sideClasses(before: FrameSample, after: FrameSample, record: TransactionRecord) -> [Int64: SideClass]? {
        guard let anchor = after.anchor, let anchorRow = after.row(anchor.key) else { return nil }
        let afterIndex = Dictionary(after.rows.map { ($0.key, $0.index) }, uniquingKeysWith: { a, _ in a })
        let beforeRows = before.rows.sorted { $0.index < $1.index }
        func boundary(ofDeleted key: Int64) -> Int? {
            guard let position = beforeRows.firstIndex(where: { $0.key == key }) else { return nil }
            for row in beforeRows[(position + 1)...] {
                if let index = afterIndex[row.key] { return index }
            }
            return (after.rows.map { $0.index }.max() ?? -1) + 1
        }
        let renamedTo = renames(record)
        var changes: [(key: Int64, position: Int, delta: Double, boundary: Bool)] = []
        for change in record.changes {
            let target = canonical(change.key, aliases: renamedTo)
            switch change.location {
            case "delete":
                if let b = boundary(ofDeleted: change.key) { changes.append((change.key, b, change.deltaPt, true)) }
            case "move":
                if let b = boundary(ofDeleted: change.key) { changes.append((target, b, -change.deltaPt, true)) }
                if let p = afterIndex[target] { changes.append((target, p, change.deltaPt, false)) }
            default:
                if let p = afterIndex[target] {
                    changes.append((target, p, change.deltaPt, false))
                } else if record.deleted.contains(change.key), let b = boundary(ofDeleted: change.key) {
                    changes.append((change.key, b, change.deltaPt, true))
                }
            }
        }
        let anchorShift = anchorRowShift(before: before, after: after, record: record)
        let excluded = Set(record.changes.map { $0.key } + record.renamed.flatMap { [$0.from, $0.to] } + record.inserted + record.deleted)
        let a = anchorRow.index
        var classes: [Int64: SideClass] = [:]
        for row in after.rows where row.key != anchor.key && !excluded.contains(row.key) {
            guard before.row(row.key) != nil else { continue }
            let r = row.index
            let below = r > a
            let between = changes.filter { change in
                if below { return change.boundary ? (change.position > a && change.position <= r) : (change.position > a && change.position < r) }
                return change.boundary ? (change.position > r && change.position <= a) : (change.position > r && change.position < a)
            }
            var sum = between.reduce(0) { $0 + $1.delta }
            var signature = between.map { $0.key }
            if let shift = anchorShift {
                let part = below ? shift.below : shift.above
                if abs(part) > 1e-9 {
                    sum += part
                    signature.append(anchor.key)
                }
            }
            classes[row.key] = SideClass(signature: signature.sorted(), expectedDisplacement: below ? sum : -sum, below: below)
        }
        return classes
    }

    public static func sideAtInstant(before: FrameSample, after: FrameSample, record: TransactionRecord, reference: ReferenceDecision?,
                                     tolerance: Double) -> [Violation]? {
        guard reference?.exemptsAnchor != true, before.isVisible, after.isVisible,
              let classes = sideClasses(before: before, after: after, record: record), !classes.isEmpty else { return nil }
        var violations: [Violation] = []
        for (key, side) in classes.sorted(by: { $0.key < $1.key }) {
            guard let old = before.row(key), let new = after.row(key) else { continue }
            let moved = new.modelTopPt - old.modelTopPt
            if abs(moved - side.expectedDisplacement) > tolerance {
                violations.append(Violation(invariant: .side, frame: after.frame, key: key,
                                            detail: "model moved \(moved) pt, the changes between it and the anchor sum to \(side.expectedDisplacement) pt"))
            }
        }
        for entry in enteringSeams(before: before, after: after, sample: after, classes: classes, tolerance: tolerance) where abs(entry.seam) > tolerance {
            violations.append(Violation(invariant: .side, frame: after.frame, key: entry.entering,
                                        detail: "enters its block \(entry.seam) pt away from row \(entry.other)"))
        }
        return violations
    }

    static func enteringPairs(before: FrameSample, after: FrameSample, classes: [Int64: SideClass]) -> [(upper: Int64, lower: Int64, entering: Int64)] {
        let drawn = after.rows.filter { $0.realised }.sorted { $0.index < $1.index }
        var pairs: [(upper: Int64, lower: Int64, entering: Int64)] = []
        for (upper, lower) in zip(drawn, drawn.dropFirst()) where lower.index == upper.index + 1 {
            guard let a = classes[upper.key], let b = classes[lower.key], a.below == b.below, a.signature == b.signature,
                  let entering = [upper, lower].first(where: { before.row($0.key)?.realised != true }) else { continue }
            pairs.append((upper.key, lower.key, entering.key))
        }
        return pairs
    }

    static func enteringSeams(before: FrameSample, after: FrameSample, sample: FrameSample, classes: [Int64: SideClass], tolerance: Double)
        -> [(entering: Int64, other: Int64, seam: Double)] {
        func movingBefore(_ key: Int64) -> Bool {
            guard let row = before.row(key) else { return false }
            return abs(row.presentedTopPt - row.modelTopPt) > tolerance || abs(row.presentedHeightPt - row.modelHeightPt) > tolerance
        }
        let pairs = enteringPairs(before: before, after: after, classes: classes).filter { pair in
            let other = pair.entering == pair.upper ? pair.lower : pair.upper
            if movingBefore(other) { return false }
            guard let virtual = before.row(pair.entering), let placed = after.row(pair.entering),
                  abs(virtual.presentedTopPt - virtual.modelTopPt) > tolerance else { return true }
            return abs(placed.presentedTopPt - virtual.presentedTopPt) > tolerance
        }
        var byEntering: [Int64: [(other: Int64, seam: Double)]] = [:]
        var order: [Int64] = []
        for pair in pairs {
            guard let upper = sample.row(pair.upper), let lower = sample.row(pair.lower), upper.realised, lower.realised else { continue }
            let other = pair.entering == pair.upper ? pair.lower : pair.upper
            if byEntering[pair.entering] == nil { order.append(pair.entering) }
            byEntering[pair.entering, default: []].append((other, lower.presentedTopPt - upper.presentedBottomPt))
        }
        var result: [(entering: Int64, other: Int64, seam: Double)] = []
        for key in order {
            let seams = byEntering[key] ?? []
            if seams.count == 2, let row = sample.row(key) {
                let neighbours = seams.compactMap { sample.row($0.other) }
                let sorted = neighbours.sorted { $0.index < $1.index }
                let neighboursTouch = sorted.count == 2 && abs((sorted[1].presentedTopPt - sorted[0].presentedBottomPt) - row.presentedHeightPt) <= tolerance
                if !neighboursTouch {
                    let best = seams.min { abs($0.seam) < abs($1.seam) }!
                    result.append((key, best.other, best.seam))
                    continue
                }
            }
            for seam in seams {
                result.append((key, seam.other, seam.seam))
            }
        }
        return result
    }

    public static func sideHolds(before: FrameSample, after: FrameSample, sample: FrameSample, record: TransactionRecord,
                                 reference: ReferenceDecision?, anchorStill: Bool, tolerance: Double) -> [Violation]? {
        guard reference?.exemptsAnchor != true, sample.isVisible,
              let classes = sideClasses(before: before, after: after, record: record) else { return nil }
        var evaluated = false
        var groups: [String: [(key: Int64, displacement: Double)]] = [:]
        var violations: [Violation] = []
        for (key, side) in classes.sorted(by: { $0.key < $1.key }) {
            guard let old = before.row(key), old.realised, !old.isMoving, let instant = after.row(key), let current = sample.row(key), current.realised else { continue }
            let displacement = current.presentedTopPt - instant.presentedTopPt
            if side.signature.isEmpty {
                guard anchorStill else { continue }
                evaluated = true
                if abs(displacement) > tolerance {
                    violations.append(Violation(invariant: .side, frame: sample.frame, key: key, detail: "a row between the anchor and the changes moved \(displacement) pt"))
                }
                continue
            }
            groups["\(side.below) \(side.signature)", default: []].append((key, displacement))
        }
        for (_, members) in groups.sorted(by: { $0.key < $1.key }) where members.count > 1 {
            evaluated = true
            let first = members[0]
            for member in members.dropFirst() where abs(member.displacement - first.displacement) > tolerance {
                violations.append(Violation(invariant: .side, frame: sample.frame, key: member.key,
                                            detail: "not rigid with row \(first.key): \(member.displacement) against \(first.displacement) pt"))
            }
        }
        for entry in enteringSeams(before: before, after: after, sample: sample, classes: classes, tolerance: tolerance) {
            evaluated = true
            if abs(entry.seam) > tolerance {
                violations.append(Violation(invariant: .side, frame: sample.frame, key: entry.entering,
                                            detail: "leaves row \(entry.other) of its block by \(entry.seam) pt"))
            }
        }
        return evaluated ? violations : nil
    }

    static func pinError(_ sample: FrameSample) -> Double? {
        guard sample.isVisible, sample.mode.kind == .pinned, sample.window.containsNewest, !sample.rows.isEmpty else { return nil }
        let ordered = sample.rows.sorted { $0.index < $1.index }
        guard let last = ordered.last, last.index == sample.geometry.rowCount - 1,
              let target = ordered.last(where: { !$0.flags.contains(.sponsored) }) else { return nil }
        let revealed = Double(sample.mode.pin?.revealedTrailingPx ?? 0) / Double(max(1, sample.geometry.scale))
        let newestError = last.presentedBottomPt + sample.bottomSlackPt - sample.pinPt
        let tucks = target.index == last.index || target.modelBottomPt + sample.modelOffsetPt >= sample.bottomPt - sample.topPt
        return tucks ? min(target.presentedBottomPt - sample.pinPt + revealed, newestError) : newestError
    }

    public static func pin(previous: FrameSample?, current: FrameSample, tolerance: Double) -> [Violation]? {
        guard let e = pinError(current) else { return nil }
        if current.isAtRest {
            return abs(e) > tolerance ? [Violation(invariant: .pin, frame: current.frame, detail: "pinned at rest with the newest bottom \(e) pt off the pin line")] : []
        }
        guard let previous = previous, let before = pinError(previous), current.input == nil else { return nil }
        if (before > tolerance && e < -tolerance) || (before < -tolerance && e > tolerance) {
            return [Violation(invariant: .pin, frame: current.frame, detail: "the newest bottom overshot the pin line: \(before) then \(e) pt")]
        }
        if abs(e) > abs(before) + tolerance {
            return [Violation(invariant: .pin, frame: current.frame, detail: "the newest bottom moved away from the pin line: \(before) then \(e) pt")]
        }
        return []
    }

    public static func rest(sample: FrameSample, expected: ExpectedGeometry?, tolerance: Double) -> [Violation]? {
        guard sample.isVisible, sample.isAtRest else { return nil }
        var violations: [Violation] = []
        func fail(_ key: Int64?, _ detail: String) {
            violations.append(Violation(invariant: .rest, frame: sample.frame, key: key, detail: detail))
        }
        if abs(sample.presentedOffsetPt - sample.modelOffsetPt) > tolerance {
            fail(nil, "presented offset \(sample.presentedOffsetPt) differs from the model \(sample.modelOffsetPt) at rest")
        }
        let ordered = sample.rows.filter { $0.realised }.sorted { $0.index < $1.index }
        for row in ordered where abs(row.presentedTopPt - row.modelTopPt) > tolerance || abs(row.presentedHeightPt - row.modelHeightPt) > tolerance {
            fail(row.key, "presented (\(row.presentedTopPt), \(row.presentedHeightPt)) differs from the model (\(row.modelTopPt), \(row.modelHeightPt)) at rest")
        }
        for (a, b) in zip(ordered, ordered.dropFirst()) where b.index == a.index + 1 && abs(b.presentedTopPt - a.presentedBottomPt) > tolerance {
            fail(b.key, "rows do not touch: \(b.presentedTopPt - a.presentedBottomPt) pt after row \(a.key)")
        }
        guard sample.geometry.rowCount > 0 else { return violations }
        let lastIndex = sample.geometry.rowCount - 1
        let first = ordered.first { $0.index == 0 }
        let last = ordered.first { $0.index == lastIndex }
        var covered = sample.topPt
        for row in ordered where row.presentedBottomPt > covered && row.presentedTopPt < sample.bottomPt {
            if row.presentedTopPt > covered + tolerance && !(row.index == 0) {
                fail(row.key, "[TOP, BOT] uncovered from \(covered) to \(row.presentedTopPt) pt")
            }
            covered = max(covered, row.presentedBottomPt)
        }
        if covered < sample.bottomPt - tolerance && !(last.map { $0.presentedBottomPt <= covered + tolerance } ?? false) {
            fail(nil, "[TOP, BOT] uncovered below \(covered) pt")
        }
        if let first = first, first.presentedTopPt > sample.topPt + tolerance {
            if !sample.window.containsOldest {
                if !sample.pagesOutstanding.contains(.older) { fail(first.key, "the older window edge is visible with no page outstanding") }
            } else {
                let short = last.map { abs($0.presentedBottomPt + sample.bottomSlackPt - sample.pinPt) <= tolerance } ?? false
                if !short { fail(first.key, "the oldest top rests \(first.presentedTopPt - sample.topPt) pt below TOP") }
            }
        }
        if let last = last {
            let bottom = last.presentedBottomPt + sample.bottomSlackPt
            if !sample.window.containsNewest {
                if last.presentedBottomPt < sample.bottomPt - tolerance && !sample.pagesOutstanding.contains(.newer) {
                    fail(last.key, "the newer window edge is visible with no page outstanding")
                }
            } else if bottom < sample.pinPt - tolerance {
                fail(last.key, "the newest bottom rests \(sample.pinPt - bottom) pt above the pin line")
            }
        }
        if let expected = expected {
            let geometry = sample.geometry
            if expected.offsetPx != geometry.offsetPx || expected.documentPx != geometry.documentPx || expected.rowCount != geometry.rowCount
                || expected.firstKey?.raw != geometry.firstKey || expected.lastKey?.raw != geometry.lastKey || expected.bottomSlackPx != geometry.bottomSlackPx {
                fail(nil, "expected geometry (offset \(expected.offsetPx), document \(expected.documentPx), rows \(expected.rowCount)) differs from the surface's (offset \(geometry.offsetPx), document \(geometry.documentPx), rows \(geometry.rowCount))")
            }
        }
        return violations
    }

    public static func canonical(_ key: Int64, aliases: [Int64: Int64]) -> Int64 {
        var current = key
        var steps = 0
        while let next = aliases[current], next != current, steps < 64 {
            current = next
            steps += 1
        }
        return current
    }

    public static func presence(before: FrameSample, after: FrameSample, record: TransactionRecord?, reference: ReferenceDecision?,
                                origin: ResidualOrigin? = nil, configuration: OracleConfiguration) -> [Violation]? {
        guard before.isVisible, after.isVisible, reference?.allowedDiscontinuity != .hidden else { return nil }
        let elapsed = max(0, after.time - before.time)
        let drop = elapsed / configuration.ghostFade + configuration.opacityTolerance
        let discontinuity = reference?.allowedDiscontinuity
        let withoutGhost = discontinuity?.removesRowsWithoutGhost == true
        let teleported = discontinuity == .teleportStart || discontinuity == .carouselStart
        let keepsEveryVisibleRow = record != nil && discontinuity == nil
        let deleted = Set(record?.deleted ?? [])
        let renamedTo = Dictionary((record?.renamed ?? []).map { ($0.from, $0.to) }, uniquingKeysWith: { a, _ in a })
        let pixel = 1 / Double(max(1, after.geometry.scale))
        var evaluated = false
        var violations: [Violation] = []
        func fail(_ key: Int64, _ detail: String) {
            violations.append(Violation(invariant: .presence, frame: after.frame, key: key, detail: detail))
        }
        func mayStillBeVisible(_ row: RowSample, as key: Int64) -> Bool {
            let modelTop: Double
            let modelHeight: Double
            if let next = after.row(key) {
                modelTop = next.modelTopPt + after.modelOffsetPt - after.presentedOffsetPt
                modelHeight = next.modelHeightPt
            } else if record == nil {
                modelTop = row.modelTopPt + before.modelOffsetPt - after.presentedOffsetPt
                modelHeight = row.modelHeightPt
            } else {
                return false
            }
            let topResidual = teleported ? 0 : row.presentedTopPt + before.presentedOffsetPt - row.modelTopPt - before.modelOffsetPt
            let heightResidual = teleported ? 0 : row.presentedHeightPt - row.modelHeightPt
            let steps = residualSteps(of: row.key, top: topResidual, height: heightResidual)
            for topStep in [0, steps.top] {
                for heightStep in [0, steps.height] {
                    let top = modelTop + topResidual - topStep
                    let bottom = top + modelHeight + heightResidual - heightStep
                    if min(bottom, after.bottomPt) - max(top, after.topPt) < pixel { return false }
                }
            }
            return true
        }
        func residualSteps(of key: Int64, top: Double, height: Double) -> (top: Double, height: Double) {
            guard let origin = origin, origin.duration > 0, let start = origin.residuals(of: key) else { return (top, height) }
            let fraction = configuration.curveSlopeBound * elapsed / origin.duration
            func step(_ now: Double, _ started: Double) -> Double {
                let bound = min(abs(now), abs(started) * fraction)
                return now < 0 ? -bound : bound
            }
            return (step(top, start.top), step(height, start.height))
        }
        func mustBeDrawn(_ row: RowSample, as key: Int64) -> Bool {
            keepsEveryVisibleRow || mayStillBeVisible(row, as: key)
        }
        for row in before.rows where row.realised && row.opacity > 0 && before.isVisible(row) {
            evaluated = true
            if let target = renamedTo[row.key] {
                guard let survivor = after.row(target), survivor.realised else {
                    if mustBeDrawn(row, as: target) { fail(row.key, "renamed into \(target), which is not drawn") }
                    continue
                }
                let layers = Set(before.rows.filter { $0.key == target || renamedTo[$0.key] == target }.map { $0.layer })
                if !layers.contains(survivor.layer) {
                    fail(row.key, "renamed into \(target) without keeping a layer of the old rows")
                }
                if discontinuity == nil && (survivor.presentedTopPt > row.presentedTopPt + configuration.tolerancePt
                    || survivor.presentedBottomPt < row.presentedBottomPt - configuration.tolerancePt) {
                    fail(row.key, "renamed into \(target), which does not cover the old rect in the same commit")
                }
                continue
            }
            if deleted.contains(row.key) {
                guard !withoutGhost else { continue }
                guard let ghost = after.departing.first(where: { $0.key == row.key }), ghost.opacity >= row.opacity - drop else {
                    fail(row.key, "a deleted visible row left in one commit")
                    continue
                }
                continue
            }
            guard let next = after.row(row.key), next.realised else {
                if mustBeDrawn(row, as: row.key) { fail(row.key, "a visible row that was not deleted is not drawn") }
                continue
            }
            if next.opacity < row.opacity - drop {
                fail(row.key, "opacity fell from \(row.opacity) to \(next.opacity) without a deletion")
            }
        }
        for ghost in before.departing where ghost.opacity > drop && !withoutGhost {
            evaluated = true
            guard let next = after.departing.first(where: { $0.key == ghost.key && $0.layer == ghost.layer }), next.opacity >= ghost.opacity - drop else {
                fail(ghost.key, "a fading row vanished at opacity \(ghost.opacity)")
                continue
            }
        }
        for key in record?.inserted ?? [] {
            guard let row = after.row(key), row.realised else { continue }
            evaluated = true
            let insideViewport = row.presentedBottomPt > 0 && row.presentedTopPt < after.heightPt
            if !insideViewport && row.opacity < 1 - configuration.opacityTolerance {
                fail(key, "a row inserted outside the viewport fades in (opacity \(row.opacity))")
            }
        }
        return evaluated ? violations : nil
    }

    public static func doubleDraw(_ sample: FrameSample, aliases: [Int64: Int64]) -> [Violation]? {
        guard sample.isVisible else { return nil }
        let representations = sample.rows.filter { $0.realised && $0.opacity > 0.5 }.map { $0.key } + sample.departing.filter { $0.opacity > 0.5 }.map { $0.key }
        guard !representations.isEmpty else { return nil }
        var seen: [Int64: Int64] = [:]
        var violations: [Violation] = []
        for key in representations {
            let identity = canonical(key, aliases: aliases)
            if let other = seen[identity] {
                violations.append(Violation(invariant: .presence, frame: sample.frame, key: key, detail: "double draw: \(key) and \(other) both above 0.5 opacity for one row"))
            } else {
                seen[identity] = key
            }
        }
        return violations
    }

    public static func gesture(previous: FrameSample, current: FrameSample) -> [Violation] { [] }
    public static func navigation(samples: [FrameSample], record: TransactionRecord) -> [Violation] { [] }
    public static func motion(previous: FrameSample, current: FrameSample) -> [Violation] { [] }
    public static func highlight(samples: [FrameSample]) -> [Violation] { [] }
    public static func once(decisions: [DecisionRecord]) -> [Violation] { [] }
    public static func hold(events: [EventRecord], decisions: [DecisionRecord]) -> [Violation] { [] }
    public static func commit(sample: FrameSample) -> [Violation] { [] }
    public static func cost(counters: PositionCounters) -> [Violation] { [] }
    public static func referenceDiff(decision: DecisionRecord, reference: ReferenceDecision) -> [Violation] { [] }
}
