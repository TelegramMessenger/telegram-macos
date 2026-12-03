import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class OracleSelfTests: XCTestCase {
    enum Step {
        case sample(FrameSample)
        case record(TransactionRecord, DecisionRecord, ReferenceDecision?)
    }

    struct Fault {
        var name: String
        var expected: Set<InvariantId>
        var detail: String
        var steps: (Bool) -> [Step]
    }

    static let top = 60.0
    static let bottom = 720.0
    static let pin = 700.0
    static let viewport = 800.0

    static func remaining(_ frame: Int) -> Double {
        1 - PositionCurves.easeOut(min(1, max(0, Double(frame)) / 24))
    }

    struct Look {
        var offset = -60.0
        var content = 0.0
        var offsetOnly = 0.0
        var residual: [Int64: Double] = [:]
        var heightResidual: [Int64: Double] = [:]
        var contentShift: [Int64: Double] = [:]
        var modelShift: [Int64: Double] = [:]
        var unrealised: Set<Int64> = []
        var opacity: [Int64: Double] = [:]
        var layers: [Int64: Int64] = [:]
        var departing: [DepartingSample] = []
        var motions = 1
        var mode = ModeSummary(kind: .reading)
        var anchor: (key: Int64, point: Double)?
        var anchorMorph = 0.0
        var window = WindowEdges.whole
        var pages: [PageDirection] = []
        var slack = 0.0
        var input: InputSample?
    }

    struct Doc {
        var keys: [Int64]
        var heights: [Double]
        var flags: [Int64: RowFlags] = [:]

        init(count: Int = 12, height: Double = 100) {
            keys = (1...Int64(count)).map { $0 }
            heights = [Double](repeating: height, count: count)
        }

        init(heights: [Double]) {
            keys = (1...Int64(heights.count)).map { $0 }
            self.heights = heights
        }

        func y(_ key: Int64) -> Double {
            heights[0..<(keys.firstIndex(of: key) ?? 0)].reduce(0, +)
        }

        var total: Double { heights.reduce(0, +) }

        func sample(_ frame: Int, _ phase: FrameSample.Phase = .frame, _ look: Look = Look()) -> FrameSample {
            let presentedOffset = look.offset + look.content
            var rows: [RowSample] = []
            for (i, key) in keys.enumerated() {
                let y = self.y(key) + (look.modelShift[key] ?? 0)
                let height = heights[i]
                if look.unrealised.contains(key) {
                    rows.append(RowSample(key: key, index: i, flags: flags[key] ?? [], layer: 0, modelTopPt: y - look.offset,
                                          presentedTopPt: y - presentedOffset, modelHeightPt: height, presentedHeightPt: height, realised: false,
                                          contentTopPt: y - presentedOffset + 3, contentBottomPt: y - presentedOffset + height, opacity: 0))
                    continue
                }
                let presentedTop = y + (look.residual[key] ?? 0) - presentedOffset
                let presentedHeight = height + (look.heightResidual[key] ?? 0)
                rows.append(RowSample(key: key, index: i, flags: flags[key] ?? [], layer: look.layers[key] ?? key, modelTopPt: y - look.offset,
                                      presentedTopPt: presentedTop, modelHeightPt: height, presentedHeightPt: presentedHeight,
                                      contentTopPt: presentedTop + 3 + (look.contentShift[key] ?? 0),
                                      contentBottomPt: presentedTop + presentedHeight + (look.contentShift[key] ?? 0),
                                      rowResidualPt: look.residual[key] ?? 0, opacity: look.opacity[key] ?? 1))
            }
            let anchorSample = look.anchor.map { a -> AnchorSample in
                let y = self.y(a.key) + (look.modelShift[a.key] ?? 0)
                return AnchorSample(key: a.key, pointPt: a.point, screenYPt: nil,
                                    presentedYPt: y + (look.residual[a.key] ?? 0) - presentedOffset + a.point + look.anchorMorph,
                                    modelYPt: y - look.offset + a.point, rowResidualPt: look.residual[a.key] ?? 0, morphing: look.anchorMorph != 0)
            }
            return FrameSample(frame: frame, time: 1_000 + Double(frame) / 120, phase: phase, topPt: OracleSelfTests.top,
                               bottomPt: OracleSelfTests.bottom, pinPt: OracleSelfTests.pin, heightPt: OracleSelfTests.viewport,
                               modelOffsetPt: look.offset, presentedOffsetPt: presentedOffset + look.offsetOnly, bottomSlackPt: look.slack,
                               rows: rows, departing: look.departing, mode: look.mode, anchor: anchorSample, input: look.input, motions: look.motions,
                               geometry: GeometrySample(scale: 2, offsetPx: Px((look.offset * 2).rounded()), documentPx: Px(total * 2),
                                                        bottomSlackPx: Px((look.slack * 2).rounded()), rowCount: keys.count,
                                                        firstKey: keys.first, lastKey: keys.last),
                               window: look.window, pagesOutstanding: look.pages)
        }

        func expected(offset: Double, slack: Double = 0) -> ExpectedGeometry {
            ExpectedGeometry(offsetPx: Px((offset * 2).rounded()), documentPx: Px(total * 2), bottomSlackPx: Px((slack * 2).rounded()),
                             rowCount: keys.count, firstKey: keys.first.map { RowKey($0) }, lastKey: keys.last.map { RowKey($0) },
                             anchorRowTopScreenPx: nil)
        }
    }

    static func reference(_ exemptions: Set<RecordFlag> = [], discontinuity: Discontinuity? = nil) -> ReferenceDecision {
        ReferenceDecision(offsetPx: -120, documentPx: 2_400, keys: [], mode: ModeSummary(kind: .reading), governing: "reading",
                          allowedDiscontinuity: discontinuity, exemptions: exemptions)
    }

    struct Transition {
        var before = Doc()
        var after = Doc()
        var beforeOffset = -60.0
        var afterOffset = -60.0
        var anchorBefore: (key: Int64, point: Double)? = (1, 0)
        var anchorAfter: (key: Int64, point: Double)? = (1, 0)
        var changes: [ChangeRecord] = []
        var deleted: [Int64] = []
        var inserted: [Int64] = []
        var renamed: [RenameRecord] = []
        var engineFlags: Set<RecordFlag> = []
        var reference: ReferenceDecision? = OracleSelfTests.reference()
        var oldSpans: [Int64: (y: Double, height: Double)] = [:]
        var settle = 24
        var beforeLook: (Int, inout Look) -> Void = { _, _ in }
        var afterLook: (Int, inout Look) -> Void = { _, _ in }
    }

    static func steps(_ t: Transition) -> [Step] {
        var steps: [Step] = []
        for (frame, phase) in [(-1, FrameSample.Phase.frame), (0, .beforeUpdate)] {
            var look = Look()
            look.offset = t.beforeOffset
            look.anchor = t.anchorBefore
            look.motions = 0
            t.beforeLook(frame, &look)
            steps.append(.sample(t.before.sample(frame, phase, look)))
        }
        let record = TransactionRecord(sequence: 2, frame: 0, time: 1_000, governing: "reading", changes: t.changes, deleted: t.deleted,
                                       inserted: t.inserted, renamed: t.renamed, flags: t.engineFlags, animated: true, motionDuration: 0.2)
        steps.append(.record(record, DecisionRecord(sequence: 2, frame: 0, offsetPx: Px((t.afterOffset * 2).rounded()), mode: ModeSummary(kind: .reading),
                                                    expected: t.after.expected(offset: t.afterOffset)), t.reference))
        for frame in 0...40 {
            let r = remaining(frame)
            var look = Look()
            look.offset = t.afterOffset
            look.anchor = t.anchorAfter
            look.motions = frame <= t.settle ? 1 : 0
            for (i, key) in t.after.keys.enumerated() {
                let old: (y: Double, height: Double)
                if let span = t.oldSpans[key] {
                    old = span
                } else if let j = t.before.keys.firstIndex(of: key) {
                    old = (t.before.y(key), t.before.heights[j])
                } else {
                    continue
                }
                let shift = old.y - t.after.y(key) + (t.afterOffset - t.beforeOffset)
                if shift != 0 { look.residual[key] = shift * r }
                let grow = old.height - t.after.heights[i]
                if grow != 0 { look.heightResidual[key] = grow * r }
            }
            if let a = t.anchorBefore, let b = t.anchorAfter, a.key == b.key, a.point != b.point {
                look.anchorMorph = (a.point - b.point) * r
            }
            t.afterLook(frame, &look)
            steps.append(.sample(t.after.sample(frame, frame == 0 ? .afterUpdate : .frame, look)))
        }
        return steps
    }

    struct Growth {
        var rowThreeRunning = false
        var instantJump = 0.0
        var anchorDrift = 0.0
        var nonRigid = false
        var vanishAtFrame: Int?
        var engineFlags: Set<RecordFlag> = []
        var referenceExemptions: Set<RecordFlag> = []
        var surfaceGrowth = 40.0
        var contentStep = 0.0
        var betweenDrift = 0.0
        var anchorKick = 0.0
        var opacityDropAtFrame: Int?
        var offsetError = 0.0
        var discontinuity: Discontinuity?
    }

    static func growthSteps(_ g: Growth) -> [Step] {
        var t = Transition()
        t.after.heights[4] = 100 + g.surfaceGrowth
        t.afterOffset = -60 + g.offsetError
        t.changes = [ChangeRecord(key: 5, deltaPt: 40, location: "end")]
        t.engineFlags = g.engineFlags
        t.reference = reference(g.referenceExemptions, discontinuity: g.discontinuity)
        func running(_ frame: Int) -> Double { g.rowThreeRunning ? 10 * remaining(frame + 12) : 0 }
        t.beforeLook = { frame, look in
            if g.rowThreeRunning {
                look.residual[3] = running(frame)
                look.motions = 1
            }
        }
        t.afterLook = { frame, look in
            let r = remaining(frame)
            if g.rowThreeRunning { look.residual[3, default: 0] += running(frame) }
            if g.nonRigid { look.residual[9] = -g.surfaceGrowth * max(0, 1 - Double(frame) / 24) }
            if g.instantJump != 0 { look.residual[3, default: 0] += frame == 0 ? g.instantJump : g.instantJump * r }
            if (3...10).contains(frame) {
                look.residual[1, default: 0] += g.anchorDrift
                look.residual[3, default: 0] += g.betweenDrift
            }
            if frame == g.vanishAtFrame { look.unrealised = [4] }
            if g.contentStep != 0 { look.contentShift[5] = g.contentStep }
            look.anchorMorph += g.anchorKick
            if let drop = g.opacityDropAtFrame, frame >= drop { look.opacity[2] = 0.5 }
        }
        return steps(t)
    }

    static func morphingAnchorSteps(frozenMorph: Bool) -> [Step] {
        var t = Transition()
        t.after.heights[4] = 140
        t.changes = [ChangeRecord(key: 5, deltaPt: 40, location: "end")]
        t.beforeLook = { _, look in
            look.residual[1] = 10
            look.anchorMorph = -10
            look.motions = 1
        }
        t.afterLook = { frame, look in
            let r = remaining(frame)
            look.residual[1] = 10 * r
            look.anchorMorph = frozenMorph ? -10 : -10 * r
        }
        return steps(t)
    }

    enum AnchorRowChange {
        case end
        case start
        case above
    }

    static func anchorRowSteps(_ change: AnchorRowChange, pushesTheWrongSide: Bool) -> [Step] {
        var t = Transition()
        t.anchorBefore = (3, 50)
        t.anchorAfter = (3, 50)
        switch change {
        case .end:
            t.after.heights[2] = 140
            t.changes = [ChangeRecord(key: 3, deltaPt: 40, location: "end")]
            t.afterOffset = pushesTheWrongSide ? -20 : -60
        case .start:
            t.after.heights[2] = 140
            t.anchorAfter = (3, 90)
            t.changes = [ChangeRecord(key: 3, deltaPt: 40, location: "start")]
            t.afterOffset = pushesTheWrongSide ? -60 : -20
        case .above:
            t.after.heights[1] = 140
            t.changes = [ChangeRecord(key: 2, deltaPt: 40, location: "end")]
            t.afterOffset = pushesTheWrongSide ? -60 : -20
        }
        return steps(t)
    }

    struct Regroup {
        var survivor: Int64 = 3
        var ghostOpacity: Double?
        var newLayer = false
        var uncovered = false
        var survivorHidden = false
        var survivorStep = 0.0
    }

    static func regroupSteps(_ g: Regroup) -> [Step] {
        var t = Transition()
        t.anchorBefore = nil
        t.anchorAfter = nil
        let absorbed: Int64 = g.survivor == 3 ? 4 : 3
        t.after.keys.remove(at: 3)
        t.after.keys[2] = g.survivor
        t.after.heights.remove(at: 3)
        t.after.heights[2] = 150
        t.oldSpans[g.survivor] = (200, 200)
        t.changes = [ChangeRecord(key: g.survivor, deltaPt: -50, location: "regroup")]
        t.renamed = [RenameRecord(from: absorbed, to: g.survivor)]
        t.afterLook = { frame, look in
            if let opacity = g.ghostOpacity {
                look.departing = [DepartingSample(key: absorbed, layer: absorbed, screenTopPt: 360, heightPt: 100, opacity: max(0, opacity - Double(frame) / 24))]
            }
            if g.newLayer { look.layers[g.survivor] = 99 }
            if g.uncovered { look.heightResidual[g.survivor] = nil }
            if g.survivorHidden && frame == 0 { look.unrealised = [g.survivor] }
            if g.survivorStep != 0 { look.residual[g.survivor, default: 0] += g.survivorStep * remaining(frame) }
        }
        return steps(t)
    }

    enum GhostFault {
        case none
        case missing
        case vanishes
    }

    static func deleteSteps(_ fault: GhostFault) -> [Step] {
        var t = Transition()
        t.after.keys.remove(at: 3)
        t.after.heights.remove(at: 3)
        t.deleted = [4]
        t.changes = [ChangeRecord(key: 4, deltaPt: -100, location: "delete")]
        t.afterLook = { frame, look in
            guard fault != .missing, !(fault == .vanishes && frame >= 6) else { return }
            look.departing = [DepartingSample(key: 4, layer: 4, screenTopPt: 360, heightPt: 100, opacity: max(0, 1 - Double(frame) / 24))]
        }
        return steps(t)
    }

    static func insertSteps(fadesIn: Bool) -> [Step] {
        var t = Transition()
        t.after.keys.append(13)
        t.after.heights.append(100)
        t.inserted = [13]
        t.changes = [ChangeRecord(key: 13, deltaPt: 100, location: "insert")]
        t.afterLook = { frame, look in
            if fadesIn { look.opacity[13] = min(1, 0.3 + Double(frame) / 24) }
        }
        return steps(t)
    }

    static func instantPlacementSteps(confirmed: Bool) -> [Step] {
        var t = Transition()
        t.after.keys = (101...112).map { $0 }
        t.inserted = Array(101...112)
        t.anchorBefore = nil
        t.anchorAfter = nil
        t.settle = -1
        t.reference = reference([.intentPlacement], discontinuity: confirmed ? .instantPlacement : nil)
        return steps(t)
    }

    static func inputSteps(dropsAVisibleRow: Bool) -> [Step] {
        let doc = Doc()
        var before = Look()
        before.motions = 0
        var after = Look()
        after.offset = 180
        after.motions = 0
        after.input = InputSample(kind: .wheel, appliedDeltaPt: 240)
        after.unrealised = dropsAVisibleRow ? [1, 2, 4] : [1, 2]
        var settled = after
        settled.input = nil
        settled.unrealised = [1, 2]
        return [.sample(doc.sample(-1, .frame, before)), .sample(doc.sample(0, .frame, after)), .sample(doc.sample(1, .frame, settled)),
                .sample(doc.sample(2, .frame, settled))]
    }

    static func pinnedSteps(overshoot: Bool, movesAway: Bool = false) -> [Step] {
        let doc = Doc()
        let pinned = ModeSummary(kind: .pinned, pin: .tucked)
        let model = doc.total - pin
        var steps: [Step] = []
        steps.append(.record(TransactionRecord(sequence: 1, frame: -1, time: 1_000 - 1.0 / 120),
                             DecisionRecord(sequence: 1, frame: -1, offsetPx: Px(model * 2), mode: pinned, expected: doc.expected(offset: model)), reference()))
        for frame in 0...40 {
            var e = 10 * remaining(frame)
            if overshoot && (6...18).contains(frame) { e = -3 }
            if movesAway && (12...16).contains(frame) { e += 2 * Double(frame - 11) }
            var look = Look()
            look.offset = model
            look.content = -e
            look.motions = frame <= 24 ? 1 : 0
            look.mode = pinned
            steps.append(.sample(doc.sample(frame, .frame, look)))
        }
        return steps
    }

    static func midMotionDropSteps(drops: Bool) -> [Step] {
        var t = Transition()
        t.after.heights[4] = 300
        t.changes = [ChangeRecord(key: 5, deltaPt: 200, location: "end")]
        t.afterLook = { frame, look in
            if drops && (3...5).contains(frame) { look.unrealised = [6] }
        }
        return steps(t)
    }

    static func shrinkingRowDropSteps(drops: Bool) -> [Step] {
        var t = Transition()
        t.before = Doc(heights: [100, 200] + [Double](repeating: 100, count: 10))
        t.after = Doc(heights: [100, 20] + [Double](repeating: 100, count: 10))
        t.beforeOffset = 100
        t.afterOffset = 100
        t.changes = [ChangeRecord(key: 2, deltaPt: -180, location: "end")]
        t.afterLook = { frame, look in
            if drops && (1...3).contains(frame) { look.unrealised = [2] }
        }
        return steps(t)
    }

    enum EnteringFault {
        case none
        case popsToItsModel
        case staysWhereItEntered
    }

    static func enteringRowSteps(_ fault: EnteringFault) -> [Step] {
        var t = Transition()
        t.after.heights[4] = 140
        t.changes = [ChangeRecord(key: 5, deltaPt: 40, location: "end")]
        t.beforeLook = { _, look in look.unrealised = [10, 11, 12] }
        t.afterLook = { frame, look in
            switch fault {
            case .none: break
            case .popsToItsModel: look.residual[10] = nil
            case .staysWhereItEntered: if frame < 24 { look.residual[10] = -40 }
            }
        }
        return steps(t)
    }

    static func poppingRowSteps(drawnBefore: Bool, steps fault: Bool) -> [Step] {
        var t = Transition()
        t.before.heights[4] = 400
        t.anchorBefore = nil
        t.anchorAfter = nil
        t.changes = [ChangeRecord(key: 5, deltaPt: -300, location: "end")]
        t.beforeLook = { _, look in look.unrealised = Set(Int64(drawnBefore ? 8 : 7)...12) }
        t.afterLook = { frame, look in
            if fault { look.residual[7] = nil }
        }
        return steps(t)
    }

    static func renamedAnchorSteps(modelError: Double) -> [Step] {
        var t = Transition()
        t.after.keys[0] = 101
        t.afterOffset = -60 + modelError
        t.anchorAfter = (101, 0)
        t.renamed = [RenameRecord(from: 1, to: 101)]
        t.oldSpans[101] = (0, 100)
        t.afterLook = { _, look in look.layers[101] = 1 }
        return steps(t)
    }

    enum FastResidual {
        case top
        case height
    }

    static func fastResidualDropSteps(_ kind: FastResidual) -> (steps: [Step], dropped: Int64) {
        var t = Transition()
        switch kind {
        case .top:
            t.after.heights[5] = 3_100
            t.beforeOffset = 400
            t.afterOffset = 3_400
            t.anchorBefore = (12, 0)
            t.anchorAfter = (12, 0)
            t.changes = [ChangeRecord(key: 6, deltaPt: 3_000, location: "end")]
        case .height:
            t.before = Doc(heights: [100, 3_600] + [Double](repeating: 100, count: 50))
            t.after = Doc(heights: [100, 100] + [Double](repeating: 100, count: 50))
            t.beforeOffset = 3_600
            t.afterOffset = 3_600
            t.changes = [ChangeRecord(key: 2, deltaPt: -3_500, location: "end")]
        }
        let dropped: Int64 = kind == .top ? 5 : 2
        t.afterLook = { frame, look in
            if frame >= 1 { look.unrealised = [dropped] }
        }
        return (steps(t), dropped)
    }

    static func anchorPassingItsModelSteps() -> [Step] {
        var t = Transition()
        t.after.heights[4] = 140
        t.changes = [ChangeRecord(key: 5, deltaPt: 40, location: "end")]
        let morph = -10 * remaining(12)
        t.beforeLook = { frame, look in
            look.residual[1] = 10 * remaining(frame + 12)
            look.anchorMorph = morph
            look.motions = 1
        }
        t.afterLook = { frame, look in
            look.residual[1] = 10 * remaining(frame + 12)
            look.anchorMorph = morph
        }
        return steps(t)
    }

    static func reusedKeySteps(reinserted: Bool) -> [Step] {
        var steps = regroupSteps(Regroup())
        var doc = Doc()
        doc.keys.remove(at: 3)
        doc.heights.remove(at: 3)
        doc.heights[2] = 150
        doc.keys.append(4)
        doc.heights.append(100)
        let record = TransactionRecord(sequence: 3, frame: 41, time: 1_000 + 41.0 / 120, inserted: reinserted ? [4] : [],
                                       animated: true, motionDuration: 0.2)
        steps.append(.record(record, DecisionRecord(sequence: 3, frame: 41, offsetPx: -120, expected: doc.expected(offset: -60)), reference()))
        for frame in 41...45 {
            var look = Look()
            look.motions = 0
            steps.append(.sample(doc.sample(frame, frame == 41 ? .afterUpdate : .frame, look)))
        }
        return steps
    }

    static func renameUnderInstantPlacementSteps(newLayer: Bool) -> [Step] {
        var t = Transition()
        t.after.keys[2] = 103
        t.afterOffset = -10
        t.anchorBefore = nil
        t.anchorAfter = nil
        t.settle = -1
        t.renamed = [RenameRecord(from: 3, to: 103)]
        t.reference = reference([.intentPlacement], discontinuity: .instantPlacement)
        t.afterLook = { _, look in
            look.residual = [:]
            look.heightResidual = [:]
            look.layers[103] = newLayer ? 99 : 3
        }
        return steps(t)
    }

    static func movingAnchorSteps() -> [Step] {
        var t = Transition()
        t.after.heights[4] = 140
        t.changes = [ChangeRecord(key: 5, deltaPt: 40, location: "end")]
        let carried = 30 * remaining(12)
        t.beforeLook = { frame, look in
            look.content = 30 * remaining(frame + 12)
            look.motions = 1
        }
        t.afterLook = { frame, look in
            look.content = carried * remaining(frame)
        }
        return steps(t)
    }

    static func restSteps(_ doc: Doc, _ look: Look, expectedOffset: Double? = nil) -> [Step] {
        var look = look
        look.motions = 0
        let offset = expectedOffset ?? look.offset
        var steps: [Step] = [.record(TransactionRecord(sequence: 1, frame: -1, time: 1_000 - 1.0 / 120),
                                     DecisionRecord(sequence: 1, frame: -1, offsetPx: Px((offset * 2).rounded()), mode: look.mode,
                                                    expected: doc.expected(offset: offset, slack: look.slack)), reference())]
        for frame in 0...4 {
            steps.append(.sample(doc.sample(frame, .frame, look)))
        }
        return steps
    }

    static func resting(_ change: (inout Look) -> Void, expectedOffset: Double? = nil, doc: Doc = Doc()) -> [Step] {
        var look = Look()
        change(&look)
        return restSteps(doc, look, expectedOffset: expectedOffset)
    }

    static func pinnedRest(_ doc: Doc, offset: Double, expectedOffset: Double? = nil) -> [Step] {
        resting({ look in
            look.offset = offset
            look.mode = ModeSummary(kind: .pinned, pin: .tucked)
        }, expectedOffset: expectedOffset, doc: doc)
    }

    static let shortWithAd: Doc = {
        var doc = Doc(heights: [200, 200, 200, 300])
        doc.flags[4] = [.sponsored]
        return doc
    }()

    static let pinRowBetweenReadableAndBottom: Doc = {
        var doc = Doc(heights: [200, 200, 280, 300])
        doc.flags[4] = [.sponsored]
        return doc
    }()

    static let longWithAd: Doc = {
        var doc = Doc(heights: [Double](repeating: 100, count: 12) + [300])
        doc.flags[13] = [.sponsored]
        return doc
    }()

    static let faults: [Fault] = [
        Fault(name: "a 1 pt step of a visible row at the update", expected: [.instant], detail: "presented top stepped") { fault in
            growthSteps(Growth(rowThreeRunning: true, instantJump: fault ? 1 : 0))
        },
        Fault(name: "a content rect that steps at an .end change", expected: [.instant], detail: "content rect stepped") { fault in
            growthSteps(Growth(contentStep: fault ? 2 : 0))
        },
        Fault(name: "an anchor drift after the update", expected: [.anchor], detail: "during the update's motion") { fault in
            growthSteps(Growth(anchorDrift: fault ? 1 : 0))
        },
        Fault(name: "the update adds motion to the anchor point", expected: [.anchor], detail: "of motion to the anchor point") { fault in
            growthSteps(Growth(anchorKick: fault ? 1 : 0))
        },
        Fault(name: "the point of a morphing anchor row drifts after an update elsewhere", expected: [.anchor],
              detail: "during the update's motion") { fault in
            morphingAnchorSteps(frozenMorph: fault)
        },
        Fault(name: "the model moves the anchor point", expected: [.anchor, .side], detail: "model screen y of the anchor point moved") { fault in
            growthSteps(Growth(offsetError: fault ? 5 : 0))
        },
        Fault(name: "an engine record that claims edgeClamped while the reference does not", expected: [.anchor],
              detail: "during the update's motion") { fault in
            growthSteps(Growth(anchorDrift: fault ? 1 : 0, engineFlags: [.edgeClamped]))
        },
        Fault(name: "a block beyond the change that is not rigid", expected: [.side], detail: "not rigid") { fault in
            growthSteps(Growth(nonRigid: fault))
        },
        Fault(name: "rows beyond the change move 30 pt for a 40 pt change", expected: [.side], detail: "the changes between it and the anchor sum to") { fault in
            growthSteps(Growth(surfaceGrowth: fault ? 30 : 40))
        },
        Fault(name: "a row between the anchor and the change drifts", expected: [.side], detail: "a row between the anchor and the changes moved") { fault in
            growthSteps(Growth(betweenDrift: fault ? 1 : 0))
        },
        Fault(name: "rows below an anchor row that grows at its end stay", expected: [.anchor, .side],
              detail: "model screen y of the anchor point moved") { fault in
            anchorRowSteps(.end, pushesTheWrongSide: fault)
        },
        Fault(name: "rows below an anchor row that grows at its start are pushed", expected: [.anchor, .side],
              detail: "the changes between it and the anchor sum to") { fault in
            anchorRowSteps(.start, pushesTheWrongSide: fault)
        },
        Fault(name: "rows below a change above the anchor are pushed", expected: [.anchor, .side],
              detail: "the changes between it and the anchor sum to") { fault in
            anchorRowSteps(.above, pushesTheWrongSide: fault)
        },
        Fault(name: "a row that vanishes for one frame", expected: [.presence], detail: "a visible row that was not deleted is not drawn") { fault in
            growthSteps(Growth(vanishAtFrame: fault ? 5 : nil))
        },
        Fault(name: "a moving row whose model is outside the viewport vanishes mid-motion", expected: [.presence],
              detail: "a visible row that was not deleted is not drawn") { fault in
            midMotionDropSteps(drops: fault)
        },
        Fault(name: "a shrinking row seen only through its height residual vanishes mid-motion", expected: [.presence],
              detail: "a visible row that was not deleted is not drawn") { fault in
            shrinkingRowDropSteps(drops: fault)
        },
        Fault(name: "a row an update brings into its block enters at its model place", expected: [.side], detail: "enters its block") { fault in
            enteringRowSteps(fault ? .popsToItsModel : .none)
        },
        Fault(name: "a row an update brings into its block stays where it entered", expected: [.side], detail: "leaves row") { fault in
            enteringRowSteps(fault ? .staysWhereItEntered : .none)
        },
        Fault(name: "a row that was not drawn pops into view at the update", expected: [.instant], detail: "popped into view") { fault in
            poppingRowSteps(drawnBefore: false, steps: fault)
        },
        Fault(name: "a row drawn below the view steps into view at the update", expected: [.instant], detail: "presented top stepped") { fault in
            poppingRowSteps(drawnBefore: true, steps: fault)
        },
        Fault(name: "the model moves the point of a renamed anchor row", expected: [.anchor, .side],
              detail: "model screen y of the anchor point moved") { fault in
            renamedAnchorSteps(modelError: fault ? 5 : 0)
        },
        Fault(name: "a key absorbed by a regroup drawn again without being inserted", expected: [.presence], detail: "double draw") { fault in
            reusedKeySteps(reinserted: !fault)
        },
        Fault(name: "a row renamed under an instant placement takes a new layer", expected: [.presence], detail: "without keeping a layer") { fault in
            renameUnderInstantPlacementSteps(newLayer: fault)
        },
        Fault(name: "a row whose opacity drops without a deletion", expected: [.presence], detail: "opacity fell") { fault in
            growthSteps(Growth(opacityDropAtFrame: fault ? 5 : nil))
        },
        Fault(name: "two images of a regrouped row above 0.5 opacity", expected: [.presence], detail: "double draw") { fault in
            regroupSteps(Regroup(ghostOpacity: fault ? 0.9 : nil))
        },
        Fault(name: "a regroup whose survivor takes a new layer", expected: [.presence], detail: "without keeping a layer") { fault in
            regroupSteps(Regroup(newLayer: fault))
        },
        Fault(name: "a regroup whose survivor does not cover the old rect", expected: [.presence], detail: "does not cover the old rect") { fault in
            regroupSteps(Regroup(uncovered: fault))
        },
        Fault(name: "a regroup whose survivor is not drawn", expected: [.presence], detail: "which is not drawn") { fault in
            regroupSteps(Regroup(survivorHidden: fault))
        },
        Fault(name: "a regroup keyed by its lower member whose survivor steps", expected: [.instant, .presence], detail: "presented top stepped") { fault in
            regroupSteps(Regroup(survivor: 4, survivorStep: fault ? 2 : 0))
        },
        Fault(name: "a deleted visible row that leaves in one commit", expected: [.presence], detail: "left in one commit") { fault in
            deleteSteps(fault ? .missing : .none)
        },
        Fault(name: "a ghost that vanishes while fading", expected: [.presence], detail: "a fading row vanished") { fault in
            deleteSteps(fault ? .vanishes : .none)
        },
        Fault(name: "a row inserted outside the viewport that fades in", expected: [.presence], detail: "inserted outside the viewport") { fault in
            insertSteps(fadesIn: fault)
        },
        Fault(name: "an instant placement the reference does not confirm", expected: [.presence],
              detail: "a visible row that was not deleted is not drawn") { fault in
            instantPlacementSteps(confirmed: !fault)
        },
        Fault(name: "a wheel step that drops a row still in view", expected: [.presence], detail: "a visible row that was not deleted is not drawn") { fault in
            inputSteps(dropsAVisibleRow: fault)
        },
        Fault(name: "a pin overshoot", expected: [.pin], detail: "overshot") { fault in
            pinnedSteps(overshoot: fault)
        },
        Fault(name: "a pinned newest bottom that moves away from the pin line", expected: [.pin], detail: "moved away from the pin line") { fault in
            pinnedSteps(overshoot: false, movesAway: fault)
        },
        Fault(name: "a pinned newest row resting on BOT instead of PIN", expected: [.pin, .rest], detail: "pinned at rest") { fault in
            pinnedRest(Doc(), offset: fault ? 1_200 - bottom : 1_200 - pin, expectedOffset: 1_200 - pin)
        },
        Fault(name: "a short history tucking its trailing ad below PIN", expected: [.pin, .rest], detail: "pinned at rest") { fault in
            pinnedRest(shortWithAd, offset: fault ? 600 - pin : 900 - pin)
        },
        Fault(name: "a history whose pin row ends between R and BOT resting its trailing ad on PIN", expected: [.pin],
              detail: "pinned at rest") { fault in
            pinnedRest(pinRowBetweenReadableAndBottom, offset: fault ? 980 - pin : 680 - pin)
        },
        Fault(name: "a long history resting its trailing ad on PIN", expected: [.pin], detail: "pinned at rest") { fault in
            pinnedRest(longWithAd, offset: fault ? 1_500 - pin : 1_200 - pin)
        },
        Fault(name: "a gap between resting rows", expected: [.rest], detail: "rows do not touch") { fault in
            resting { look in
                for key in Int64(6)...12 { look.modelShift[key] = fault ? 1 : 0 }
            }
        },
        Fault(name: "a newest bottom resting above the pin line", expected: [.rest], detail: "above the pin line") { fault in
            resting { $0.offset = fault ? 550 : 450 }
        },
        Fault(name: "an older window edge visible with no page outstanding", expected: [.rest], detail: "older window edge") { fault in
            resting { look in
                look.offset = -100
                look.window = WindowEdges(containsOldest: false, containsNewest: true)
                look.pages = fault ? [] : [.older]
            }
        },
        Fault(name: "a newer window edge visible with no page outstanding", expected: [.rest], detail: "newer window edge") { fault in
            resting { look in
                look.offset = 550
                look.window = WindowEdges(containsOldest: true, containsNewest: false)
                look.pages = fault ? [] : [.newer]
            }
        },
        Fault(name: "the oldest top resting below TOP", expected: [.rest], detail: "oldest top rests") { fault in
            resting { $0.offset = fault ? -100 : -60 }
        },
        Fault(name: "an unrealised row inside [TOP, BOT] at rest", expected: [.rest], detail: "uncovered from") { fault in
            resting { $0.unrealised = fault ? [4] : [] }
        },
        Fault(name: "rows that stop above BOT at rest", expected: [.rest], detail: "uncovered below") { fault in
            resting { $0.unrealised = fault ? Set(Int64(7)...12) : [] }
        },
        Fault(name: "a row presented away from its model at rest", expected: [.rest], detail: "differs from the model (") { fault in
            resting { $0.heightResidual[12] = fault ? 5 : nil }
        },
        Fault(name: "a presented offset away from the model at rest", expected: [.rest], detail: "presented offset") { fault in
            resting { $0.offsetOnly = fault ? 3 : 0 }
        },
        Fault(name: "a surface geometry that differs from the decision's", expected: [.rest], detail: "expected geometry") { fault in
            resting({ _ in }, expectedOffset: fault ? -50 : -60)
        },
    ]

    private func run(_ steps: [Step]) -> HistoryPositionOracle {
        let oracle = HistoryPositionOracle()
        for step in steps {
            switch step {
            case .sample(let sample):
                oracle.observe(sample)
            case .record(let record, let decision, let reference):
                oracle.observe(record, decision: decision, reference: reference)
            }
        }
        _ = oracle.finish()
        return oracle
    }

    func testEachInvariantCatchesItsInjectedFault() {
        for fault in OracleSelfTests.faults {
            let violations = run(fault.steps(true)).violations
            XCTAssertEqual(Set(violations.map { $0.invariant }), fault.expected, "\(fault.name): \(violations.prefix(4))")
            XCTAssertTrue(violations.contains { $0.description.contains(fault.detail) }, "\(fault.name) does not report '\(fault.detail)': \(violations.prefix(4))")
        }
    }

    func testCleanTwinsPass() {
        for fault in OracleSelfTests.faults {
            let oracle = run(fault.steps(false))
            XCTAssertEqual(oracle.violations, [], "\(fault.name)")
            for invariant in fault.expected {
                XCTAssertGreaterThan(oracle.checksByInvariant[invariant, default: 0], 0, "\(fault.name): the clean twin never evaluates \(invariant.rawValue)")
            }
        }
    }

    func testAnchorRowChangesSplitBySideOfTheAnchorPoint() {
        for change in [AnchorRowChange.end, .start, .above] {
            let oracle = run(OracleSelfTests.anchorRowSteps(change, pushesTheWrongSide: false))
            XCTAssertEqual(oracle.violations, [], "\(change)")
            XCTAssertGreaterThan(oracle.checksByInvariant[.side, default: 0], 2, "\(change)")
        }
    }

    func testARowThatAFastResidualCarriesOutOfTheWindowMayBeDropped() {
        for kind in [FastResidual.top, .height] {
            let (steps, dropped) = OracleSelfTests.fastResidualDropSteps(kind)
            let oracle = run(steps)
            XCTAssertEqual(oracle.violations, [], "\(kind)")
            XCTAssertGreaterThan(oracle.checksByInvariant[.presence, default: 0], 0, "\(kind)")
            let drawn = steps.compactMap { step -> RowSample? in
                if case .sample(let sample) = step, sample.frame == 0, sample.phase == .afterUpdate { return sample.row(dropped) }
                return nil
            }.first
            XCTAssertTrue(drawn.map { $0.realised && $0.presentedBottomPt > OracleSelfTests.top } ?? false, "\(kind): the row is not visible when it starts moving")
        }
    }

    func testAnAnchorPointPassingThroughItsModelPlaceIsNotTakenForStill() {
        let oracle = run(OracleSelfTests.anchorPassingItsModelSteps())
        XCTAssertEqual(oracle.violations, [])
        XCTAssertGreaterThan(oracle.checksByInvariant[.anchor, default: 0], 0)
    }

    func testRowsBetweenAMovingAnchorAndTheChangeMoveWithIt() {
        let oracle = run(OracleSelfTests.movingAnchorSteps())
        XCTAssertEqual(oracle.violations, [])
        XCTAssertGreaterThan(oracle.checksByInvariant[.side, default: 0], 2)
    }

    func testTheReferenceExemptionIsTheOnlyOneHonoured() {
        let exempt = run(OracleSelfTests.growthSteps(Growth(anchorDrift: 1, referenceExemptions: [.edgeClamped]))).violations
        XCTAssertFalse(exempt.contains { $0.invariant == .anchor }, "\(exempt.prefix(3))")
        let engineOnly = run(OracleSelfTests.growthSteps(Growth(anchorDrift: 1, engineFlags: [.edgeClamped, .handover, .navigating]))).violations
        XCTAssertTrue(engineOnly.contains { $0.invariant == .anchor })
    }

    func testAnAllowedDiscontinuityRelaxesOnlyThePresentedAnchorRule() {
        let modelMove = run(OracleSelfTests.growthSteps(Growth(offsetError: 3, discontinuity: .reflow))).violations
        XCTAssertTrue(modelMove.contains { $0.invariant == .anchor && $0.detail.contains("model screen y") }, "\(modelMove)")
        let presentedKick = run(OracleSelfTests.growthSteps(Growth(anchorKick: 1, discontinuity: .reflow))).violations
        XCTAssertFalse(presentedKick.contains { $0.invariant == .anchor && $0.detail.contains("added") }, "\(presentedKick)")
        let continuousKick = run(OracleSelfTests.growthSteps(Growth(anchorKick: 1))).violations
        XCTAssertTrue(continuousKick.contains { $0.invariant == .anchor }, "\(continuousKick)")
    }

    func testTeleportCommitMayDropRowsWithoutGhosts() {
        let before = Doc()
        var after = Doc()
        after.keys = (101...112).map { $0 }
        func steps(_ discontinuity: Discontinuity?) -> [Step] {
            var steps: [Step] = [.sample(before.sample(0, .beforeUpdate))]
            steps.append(.record(TransactionRecord(sequence: 2, frame: 0, time: 1_000, deleted: Array(1...12), inserted: Array(101...112)),
                                 DecisionRecord(sequence: 2, frame: 0, offsetPx: -120, expected: after.expected(offset: -60)),
                                 OracleSelfTests.reference(discontinuity: discontinuity)))
            steps.append(.sample(after.sample(0, .afterUpdate)))
            return steps
        }
        for discontinuity in [Discontinuity.teleportStart, .carouselStart, .instantPlacement, .openingFrameZero, .reducedMotion, .reflow, .viewportHeight, .scale] {
            XCTAssertEqual(run(steps(discontinuity)).violations, [], "\(discontinuity)")
        }
        XCTAssertEqual(Set(run(steps(nil)).violations.map { $0.invariant }), [.presence])
        XCTAssertEqual(Set(run(steps(.hidden)).violations.map { $0.invariant }), [], "nothing is judged while hidden")
    }

    func testChecksCountOnlyEvaluatedInvariants() {
        let oracle = HistoryPositionOracle()
        for frame in 0..<100 {
            oracle.observe(FrameSample(frame: frame, time: 1_000 + Double(frame) / 120, phase: .frame, topPt: 60, bottomPt: 720, pinPt: 700, heightPt: 800,
                                       modelOffsetPt: 0, presentedOffsetPt: 0, rows: [],
                                       geometry: GeometrySample(scale: 2, offsetPx: 0, documentPx: 0, rowCount: 0, firstKey: nil, lastKey: nil)))
        }
        XCTAssertEqual(oracle.checksByInvariant[.instant, default: 0], 0)
        XCTAssertEqual(oracle.checksByInvariant[.presence, default: 0], 0)
        XCTAssertEqual(oracle.checksByInvariant[.pin, default: 0], 0)
        let growth = run(OracleSelfTests.growthSteps(Growth()))
        for invariant in [InvariantId.instant, .anchor, .side, .presence, .rest] {
            XCTAssertGreaterThan(growth.checksByInvariant[invariant, default: 0], 0, invariant.rawValue)
        }
        XCTAssertEqual(growth.checks, growth.checksByInvariant.values.reduce(0, +))
    }
}
