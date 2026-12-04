import XCTest
import ChatHistoryPosition
@testable import ChatHistoryPositionLab

final class SimSelfTests: XCTestCase {
    private let rows = MotionCurve.rows
    private let exact = 1e-6

    private func key(_ row: Int) -> RowKey {
        RowKey(1_000 + Int64(row))
    }

    private func opened(_ world: World = .w300(), options: PositionSim.Options = PositionSim.Options(), offsetPx: Px) -> PositionSim {
        let sim = PositionSim(world: world, options: options)
        let transaction = PositionTransaction(ops: [.replaceWindow(world.loadedSpecs())], window: world.windowEdges, lines: world.lines, cause: .opening)
        sim.apply(Decision(sequence: 1, offsetPx: offsetPx), publish: transaction)
        return sim
    }

    private func readingOffset(_ sim: PositionSim, row: Int) -> Px {
        sim.modelTopPx(of: key(row))! - sim.lines.topPx
    }

    private func anchored(_ sim: PositionSim, row: Int, pointPx: Px, screenYPx: Px, sequence: UInt64, motion: Motion = .animated(.rows)) -> Decision {
        let top = sim.modelTopPx(of: key(row))!
        let anchor = ScreenAnchor(key: key(row), index: row, pointPx: pointPx, screenYPx: screenYPx)
        return Decision(sequence: sequence, offsetPx: top + pointPx - screenYPx, anchor: .point(anchor), motion: motion)
    }

    private func grow(_ sim: PositionSim, row: Int, byPx delta: Px, at location: ChangeLocation, anchorRow: Int, anchorPointPx: (Px) -> Px, screenYPx: Px, sequence: UInt64) {
        let height = sim.modelHeightPx(of: key(row))!
        let transaction = PositionTransaction(ops: [.update(key(row), heightPx: height + delta, location: location, byUser: false)])
        let point = anchorPointPx(delta)
        let anchorTopAfter = sim.modelTopPx(of: key(anchorRow))! + (row < anchorRow ? delta : 0)
        let anchor = ScreenAnchor(key: key(anchorRow), index: anchorRow, pointPx: point, screenYPx: screenYPx)
        sim.apply(Decision(sequence: sequence, offsetPx: anchorTopAfter + point - screenYPx, anchor: .point(anchor), motion: .animated(rows)), publish: transaction)
        XCTAssertFalse(sim.lastApplication.geometryMismatch, "decision \(sequence)")
    }

    func testFoldMatchesTheRendererRule() {
        let curve = MotionCurve.easeOut(duration: 0.2)
        func left(_ elapsed: Double) -> Double { 1 - PositionCurves.progress(curve, elapsed: elapsed) }

        var row = SimRowMotion()
        row.add(top: 100, height: 0, at: 0, curve: curve, foldLimit: 2)
        XCTAssertEqual(row.parts.count, 1)
        row.add(top: 0, height: 0, at: 0.05, curve: curve, foldLimit: 2)
        XCTAssertEqual(row.parts.count, 1, "a zero residual is never added and never folds")
        row.add(top: 40, height: -20, at: 0.05, curve: curve, foldLimit: 2)
        XCTAssertEqual(row.parts.count, 3, "one running part: the new residual superposes")
        let superposed = row.amounts(at: 0.1)
        XCTAssertEqual(superposed.top, 100 * left(0.1) + 40 * left(0.05), accuracy: exact)
        XCTAssertEqual(superposed.height, -20 * left(0.05), accuracy: exact)

        row.add(top: 10, height: 0, at: 0.1, curve: curve, foldLimit: 2)
        XCTAssertEqual(row.parts.count, 2, "two or more running parts fold into one position and one height residual")
        XCTAssertTrue(row.parts.allSatisfy { $0.begin == 0.1 && $0.curve == curve })
        let folded = row.amounts(at: 0.1)
        XCTAssertEqual(folded.top, superposed.top + 10, accuracy: exact)
        XCTAssertEqual(folded.height, superposed.height, accuracy: exact)
        let later = row.amounts(at: 0.2)
        XCTAssertEqual(later.top, (superposed.top + 10) * left(0.1), accuracy: exact)
        XCTAssertEqual(later.height, superposed.height * left(0.1), accuracy: exact)
        XCTAssertTrue(row.amounts(at: 0.3 + VirtualClock.frame).isZero)

        var content = SimContentMotion()
        content.addPinFollow(-50, at: 0, curve: curve, foldLimit: 2)
        content.addPinFollow(-30, at: 0.05, curve: curve, foldLimit: 2)
        XCTAssertEqual(content.residuals.count, 2)
        let before = content.amount(at: 0.1)
        content.addPinFollow(-20, at: 0.1, curve: curve, foldLimit: 2)
        XCTAssertEqual(content.residuals.count, 1, "two own pin-follow records fold")
        XCTAssertEqual(content.amount(at: 0.1), before - 20, accuracy: exact)

        var navigating = SimContentMotion()
        navigating.add(SimResidual(amount: 400, begin: 0, curve: .navigation, kind: .navigation))
        navigating.addPinFollow(-50, at: 0.01, curve: curve, foldLimit: 2)
        navigating.addPinFollow(-30, at: 0.02, curve: curve, foldLimit: 2)
        navigating.addPinFollow(-20, at: 0.03, curve: curve, foldLimit: 2)
        XCTAssertEqual(navigating.residuals.count, 4, "a navigation record blocks the fold")
    }

    func testUniformRestartKeepsRigidBlocksExact() {
        var options = PositionSim.Options()
        options.lazyMarginViewports = 3
        let sim = opened(options: options, offsetPx: 0)
        let anchorRow = 100
        let offset = readingOffset(sim, row: anchorRow)
        sim.apply(Decision(sequence: 2, offsetPx: offset), publish: PositionTransaction())
        let top = sim.lines.topPx
        XCTAssertEqual(sim.presentedScreenY(of: key(anchorRow), pointPx: 0)!, Double(top), accuracy: exact)

        let updates: [(frame: Int, row: Int, delta: Px, location: ChangeLocation)] = [
            (0, 104, 160, .end), (3, 97, 120, .end), (5, 102, -40, .whole), (9, 95, 200, .start), (10, 106, 80, .at(10)), (16, 103, 60, .end),
        ]
        let changed = Set(updates.map { $0.row })
        let watched = Array(88...112).filter { !changed.contains($0) && $0 != anchorRow }
        var segments: [Int: [Int]] = [:]
        for row in watched {
            let between = updates.filter { row < anchorRow ? ($0.row > row && $0.row < anchorRow) : ($0.row < row && $0.row > anchorRow) }
            let signature = between.map { $0.row }.sorted().reduce(row < anchorRow ? -1 : 1) { $0 &* 31 &+ $1 }
            segments[signature, default: []].append(row)
        }
        XCTAssertEqual(segments.values.filter { $0.count > 1 }.count, 3)

        var sequence: UInt64 = 3
        var lastUpdate: (time: Double, presented: [Int: Double], model: [Int: Double])?
        for frame in 0..<60 {
            for update in updates where update.frame == frame {
                let before = Dictionary(uniqueKeysWithValues: watched.map { ($0, sim.presentedScreenY(of: key($0), pointPx: 0)!) })
                grow(sim, row: update.row, byPx: update.delta, at: update.location, anchorRow: anchorRow, anchorPointPx: { _ in 0 }, screenYPx: top, sequence: sequence)
                sequence += 1
                for row in watched {
                    XCTAssertEqual(sim.presentedScreenY(of: key(row), pointPx: 0)!, before[row]!, accuracy: exact, "row \(row) stepped at the update of frame \(frame)")
                }
                let model = Dictionary(uniqueKeysWithValues: watched.map { ($0, sim.modelScreenY(of: key($0), pointPx: 0)!) })
                lastUpdate = (sim.clock.now.seconds, before, model)
            }
            sim.tick()
            XCTAssertEqual(sim.presentedScreenY(of: key(anchorRow), pointPx: 0)!, Double(top), accuracy: exact, "anchor moved at frame \(frame)")
            for (_, members) in segments where members.count > 1 {
                let reference = sim.presentedScreenY(of: key(members[0]), pointPx: 0)! - sim.modelScreenY(of: key(members[0]), pointPx: 0)!
                for row in members.dropFirst() {
                    let displacement = sim.presentedScreenY(of: key(row), pointPx: 0)! - sim.modelScreenY(of: key(row), pointPx: 0)!
                    XCTAssertEqual(displacement, reference, accuracy: exact, "rows \(members[0]) and \(row) are not one rigid block at frame \(frame)")
                }
            }
            if let last = lastUpdate {
                let remaining = 1 - PositionCurves.progress(rows, elapsed: sim.clock.now.seconds - last.time)
                for row in watched {
                    let expected = last.model[row]! + (last.presented[row]! - last.model[row]!) * remaining
                    XCTAssertEqual(sim.presentedScreenY(of: key(row), pointPx: 0)!, expected, accuracy: exact, "row \(row) left the uniform restart curve at frame \(frame)")
                }
            }
        }
        XCTAssertTrue(sim.isAtRest)
        for row in watched {
            XCTAssertEqual(sim.presentedScreenY(of: key(row), pointPx: 0)!, sim.modelScreenY(of: key(row), pointPx: 0)!, accuracy: exact)
        }
    }

    func testGrowthWithMorphKeepsTheAnchorPointExact() {
        for restart in [true, false] {
            var options = PositionSim.Options()
            options.restartOnUpdate = restart
            let sim = opened(options: options, offsetPx: 0)
            let anchorRow = 117
            let pointPx: Px = 300
            let screenY: Px = 500
            let start = sim.modelTopPx(of: key(anchorRow))! + pointPx - screenY
            sim.apply(Decision(sequence: 2, offsetPx: start), publish: PositionTransaction())
            let height = sim.modelHeightPx(of: key(anchorRow))!
            XCTAssertEqual(height, 600)
            var point = pointPx
            let probeAbovePx: Px = 50
            let probeBefore = sim.presentedScreenY(of: key(anchorRow), pointPx: probeAbovePx)!
            let contentBefore = sim.presentedContentRect(of: key(anchorRow))!

            let steps: [(frame: Int, delta: Px, location: ChangeLocation)] = [(0, 160, .at(200)), (6, 120, .start), (9, -80, .at(250)), (13, 40, .end)]
            var sequence: UInt64 = 3
            for frame in 0..<60 {
                for step in steps where step.frame == frame {
                    let current = point
                    grow(sim, row: anchorRow, byPx: step.delta, at: step.location, anchorRow: anchorRow, anchorPointPx: { delta in
                        switch step.location {
                        case .start: return current + delta
                        case .at(let y): return current >= y ? current + delta : current
                        default: return current
                        }
                    }, screenYPx: screenY, sequence: sequence)
                    sequence += 1
                    switch step.location {
                    case .start: point += step.delta
                    case .at(let y) where point >= y: point += step.delta
                    default: break
                    }
                }
                sim.tick()
                XCTAssertEqual(sim.presentedScreenY(of: key(anchorRow), pointPx: point)!, Double(screenY), accuracy: exact, "restart \(restart): the anchor point moved at frame \(frame)")
            }
            XCTAssertEqual(point, pointPx + 160 + 120 - 80)
            XCTAssertTrue(sim.isAtRest)
            let probeAfter = sim.presentedScreenY(of: key(anchorRow), pointPx: probeAbovePx + 120)!
            XCTAssertEqual(probeAfter, probeBefore - 160 + 80, accuracy: exact, "a point above both .at changes keeps its distance from the row top while the row grows above the anchor")
            let contentAfter = sim.presentedContentRect(of: key(anchorRow))!
            XCTAssertEqual(contentAfter.bottom - contentAfter.top, contentBefore.bottom - contentBefore.top + 160 - 80, accuracy: exact)
        }
    }

    func testContentEdgesMorphFromWhereTheyWerePresented() {
        let sim = opened(offsetPx: -World.w300().lines.topPx)
        let row = 2
        let anchorRow = 0
        let before = sim.presentedContentRect(of: key(row))!
        grow(sim, row: row, byPx: -40, at: .end, anchorRow: anchorRow, anchorPointPx: { _ in 0 }, screenYPx: sim.lines.topPx, sequence: 2)
        let instant = sim.presentedContentRect(of: key(row))!
        XCTAssertEqual(instant.top, before.top, accuracy: exact)
        XCTAssertEqual(instant.bottom, before.bottom, accuracy: exact, "an .end shrink that eats into the content keeps its bottom edge at the instant")
        grow(sim, row: row, byPx: 30, at: .start, anchorRow: anchorRow, anchorPointPx: { _ in 0 }, screenYPx: sim.lines.topPx, sequence: 3)
        XCTAssertEqual(sim.presentedContentRect(of: key(row))!.bottom, instant.bottom, accuracy: exact, "a second change restarts the edge from its presented place")
        var previous = sim.presentedContentRect(of: key(row))!.bottom
        for _ in 0..<30 {
            sim.tick()
            let bottom = sim.presentedContentRect(of: key(row))!.bottom
            XCTAssertLessThanOrEqual(abs(bottom - previous), 40 * PositionCurves.easeOutMaxSlope / 24 + exact)
            previous = bottom
        }
        XCTAssertEqual(previous, before.bottom - 40 + 30, accuracy: exact)
    }

    func testRealisationCoversTheViewportAndMargins() {
        let world = World.w300()
        let sim = opened(world, offsetPx: 0)
        for row in [0, 40, 150, 299] {
            let offset = min(readingOffset(sim, row: row), sim.newestOffsetPx)
            sim.apply(Decision(sequence: UInt64(10 + row), offsetPx: offset), publish: PositionTransaction())
            sim.tick()
            let viewport = Double(sim.lines.viewportPx)
            let margin = (viewport * sim.options.lazyMarginViewports).rounded(.up)
            let low = Double(offset) - margin
            let high = Double(offset) + viewport + margin
            var expected = Set<RowKey>()
            for index in world.loaded {
                let k = RowKey(world.history[index].key)
                let topPx = Double(sim.modelTopPx(of: k)!)
                let bottomPx = topPx + Double(sim.modelHeightPx(of: k)!)
                if bottomPx > low && topPx < high { expected.insert(k) }
            }
            XCTAssertEqual(sim.realisedKeys, expected, "realised rows at reading row \(row)")
            let sample = sim.sample(.frame)
            XCTAssertEqual(sample.blankPt, 0, "blank at reading row \(row)")
            XCTAssertTrue(sample.rows.filter { $0.visiblePt(top: sample.topPt, bottom: sample.bottomPt) > 0 }.allSatisfy { $0.realised })
        }
    }

    func testRestartAlsoRestartsRunningMorphs() {
        for restart in [true, false] {
            var options = PositionSim.Options()
            options.restartOnUpdate = restart
            let sim = opened(options: options, offsetPx: 0)
            let anchorRow = 117
            let screenY: Px = 500
            var point: Px = 300
            sim.apply(Decision(sequence: 2, offsetPx: sim.modelTopPx(of: key(anchorRow))! + point - screenY), publish: PositionTransaction())
            for frame in 0..<60 {
                if frame == 0 {
                    grow(sim, row: anchorRow, byPx: 120, at: .start, anchorRow: anchorRow, anchorPointPx: { point + $0 }, screenYPx: screenY, sequence: 3)
                    point += 120
                }
                if frame == 6 {
                    grow(sim, row: 119, byPx: 80, at: .end, anchorRow: anchorRow, anchorPointPx: { _ in point }, screenYPx: screenY, sequence: 4)
                }
                sim.tick()
                XCTAssertEqual(sim.presentedScreenY(of: key(anchorRow), pointPx: point)!, Double(screenY), accuracy: exact,
                               "restart \(restart): the anchor point moved at frame \(frame)")
            }
            XCTAssertTrue(sim.isAtRest)
        }
    }

    func testRowsAnUpdateBringsIntoViewSlideWithTheirBlock() {
        let sim = opened(offsetPx: -World.w300().lines.topPx)
        let watched = Array(6...9)
        XCTAssertFalse(sim.realisedKeys.contains(key(8)), "row 8 starts outside the realised window")
        let before = Dictionary(uniqueKeysWithValues: watched.map { ($0, sim.presentedScreenY(of: key($0), pointPx: 0)!) })
        let decision = anchored(sim, row: 0, pointPx: 0, screenYPx: sim.lines.topPx, sequence: 2)
        sim.apply(decision, publish: PositionTransaction(ops: [.delete([key(5)])]))
        XCTAssertFalse(sim.lastApplication.geometryMismatch)
        for row in watched {
            XCTAssertEqual(sim.presentedScreenY(of: key(row), pointPx: 0)!, before[row]!, accuracy: exact, "row \(row) stepped at the update")
        }
        for frame in 0..<40 {
            let sample = sim.tick()
            XCTAssertEqual(sample.blankPt, 0, "blank at frame \(frame)")
            let lead = sim.presentedScreenY(of: key(6), pointPx: 0)! - before[6]!
            for row in watched.dropFirst() {
                XCTAssertEqual(sim.presentedScreenY(of: key(row), pointPx: 0)! - before[row]!, lead, accuracy: exact, "row \(row) left its block at frame \(frame)")
                if let drawn = sample.row(key(row).raw), sample.isVisible(drawn) {
                    XCTAssertTrue(drawn.realised, "row \(row) is visible but not drawn at frame \(frame)")
                }
            }
        }
        XCTAssertEqual(sim.presentedScreenY(of: key(6), pointPx: 0)! - before[6]!, -400, accuracy: exact)
    }

    func testAGrowthPastTheRealisedWindowKeepsThePushedRowsDrawn() {
        for growth: Px in [512, 1_200] {
            let sim = opened(offsetPx: -World.w300().lines.topPx)
            let first = sim.sample(.frame)
            let visible = first.rows.filter { $0.realised && first.isVisible($0) && $0.index > 1 }.map { RowKey($0.key) }
            XCTAssertTrue(visible.contains(key(7)))
            let height = sim.modelHeightPx(of: key(1))!
            let decision = anchored(sim, row: 0, pointPx: 0, screenYPx: sim.lines.topPx, sequence: 2)
            sim.apply(decision, publish: PositionTransaction(ops: [.update(key(1), heightPx: height + growth, location: .end, byUser: false)]))
            let instant = sim.sample(.afterUpdate)
            for k in visible {
                let row = instant.row(k.raw)
                XCTAssertEqual(row?.realised, true, "growth \(growth): row \(k.raw) was dropped at the update")
                XCTAssertEqual(row?.presentedTopPt ?? .nan, first.row(k.raw)!.presentedTopPt, accuracy: exact)
            }
            for frame in 0..<40 {
                let sample = sim.tick()
                XCTAssertEqual(sample.blankPt, 0, "growth \(growth): blank at frame \(frame)")
                for row in sample.rows where sample.isVisible(row) {
                    XCTAssertTrue(row.realised, "growth \(growth): row \(row.key) is visible but not drawn at frame \(frame)")
                }
            }
        }
    }

    func testARegroupIntoAnUnrealisedSurvivorKeepsTheVisibleLayerInPlace() {
        let sim = opened(offsetPx: 0)
        let top = sim.lines.topPx
        let offset = sim.modelTopPx(of: key(7))! + 304
        sim.apply(Decision(sequence: 2, offsetPx: offset), publish: PositionTransaction())
        sim.tick()
        XCTAssertFalse(sim.realisedKeys.contains(key(6)))
        let layer = sim.layers[key(7)]
        XCTAssertNotNil(layer)
        let point: Px = 108 + 304 + top
        let merged = RowSpec(key: key(6), heightPx: 708, order: HistoryOrder(major: 1_700_000_360))
        let anchor = ScreenAnchor(key: key(6), index: 6, pointPx: point, screenYPx: top)
        sim.apply(Decision(sequence: 3, offsetPx: offset, anchor: .point(anchor), motion: .animated(rows)),
                  publish: PositionTransaction(ops: [.regroup([key(6), key(7)], into: merged, location: .whole)]))
        XCTAssertFalse(sim.lastApplication.geometryMismatch)
        XCTAssertEqual(sim.layers[key(6)], layer, "the merged row keeps the layer of the member that was drawn")
        XCTAssertNil(sim.layers[key(7)])
        for frame in 0..<30 {
            XCTAssertEqual(sim.presentedScreenY(of: key(6), pointPx: point)!, Double(top), accuracy: exact, "the content moved at frame \(frame)")
            sim.tick()
        }
    }

    func testAWindowReplaceThatResizesAKeptRowRecordsTheChange() {
        let world = World.w300()
        let sim = opened(world, offsetPx: -world.lines.topPx)
        var specs = world.loadedSpecs()
        specs[3].heightPx += 80
        let contentBefore = sim.presentedContentRect(of: key(3))!
        let decision = anchored(sim, row: 0, pointPx: 0, screenYPx: sim.lines.topPx, sequence: 2)
        sim.apply(decision, publish: PositionTransaction(ops: [.replaceWindow(specs)], window: world.windowEdges))
        XCTAssertEqual(sim.lastApplication.changes, [ChangeRecord(key: key(3).raw, deltaPt: 40, location: "whole")])
        XCTAssertEqual(sim.lastApplication.deleted, [])
        XCTAssertEqual(sim.lastApplication.inserted, [])
        let contentAfter = sim.presentedContentRect(of: key(3))!
        XCTAssertEqual(contentAfter.top, contentBefore.top, accuracy: exact)
        XCTAssertEqual(contentAfter.bottom, contentBefore.bottom, accuracy: exact, "the resized row's content morphs from where it was presented")
    }

    func testLayersAreNumberedInRowOrder() {
        let sim = opened(offsetPx: 0)
        let ordered = sim.realisedKeys.sorted { sim.modelTopPx(of: $0)! < sim.modelTopPx(of: $1)! }
        let layers = ordered.map { sim.layers[$0]! }
        XCTAssertEqual(layers, layers.sorted())
        XCTAssertEqual(layers.first, 1)
    }

    func testCarouselDecisionTeleportsOnceByDefault() {
        let world = World.w300()
        var partial = world
        partial.loaded = 0..<100
        let sim = opened(partial, offsetPx: 0)
        XCTAssertFalse(sim.options.carousel)
        let readingTop = readingOffset(sim, row: 40)
        sim.apply(Decision(sequence: 2, offsetPx: readingTop), publish: PositionTransaction())
        sim.tick()
        let oldKeys = sim.realisedKeys
        XCTAssertFalse(oldKeys.isEmpty)

        var ended: [IntentId] = []
        let sink = EventRecorder { event in
            if case .navigationMotionEnded(let id) = event { ended.append(id) }
        }
        sim.eventSink = sink
        let replacement = Array(world.history[200..<280]).map { world.rowSpec($0) }
        let target = RowKey(1_270)
        let replaced = PositionTransaction(ops: [.replaceWindow(replacement)], window: WindowEdges(containsOldest: false, containsNewest: false))
        let replacedTops = Dictionary(uniqueKeysWithValues: replacement.reduce(into: (Px(0), [(RowKey, Px)]())) { acc, spec in
            acc.1.append((spec.key, acc.0))
            acc.0 += spec.heightPx
        }.1)
        let targetOffset = replacedTops[target]! - sim.lines.topPx
        let id = IntentId(raw: 7)
        let start = NavigationStart(id: id, targetOffsetPx: targetOffset, style: .carousel, curve: .navigation, towardNewestEdge: false)
        var samples = [sim.sample(.frame)]
        sim.apply(Decision(sequence: 3, offsetPx: targetOffset, anchor: .none, motion: .animated(rows), navigation: .start(start)), publish: replaced)
        XCTAssertTrue(sim.lastApplication.teleported)
        XCTAssertFalse(sim.lastApplication.geometryMismatch)
        let afterCommit = sim.sample(.afterUpdate)
        XCTAssertTrue(afterCommit.departing.isEmpty, "the old rows leave at the teleport commit and draw no ghost")
        XCTAssertTrue(afterCommit.rows.allSatisfy { !oldKeys.contains(RowKey($0.key)) })
        samples.append(afterCommit)
        for _ in 0..<70 {
            samples.append(sim.tick())
        }
        let viewportPt = samples[0].heightPt
        var teleports = 0
        for (a, b) in zip(samples, samples.dropFirst()) where abs(b.presentedOffsetPt - a.presentedOffsetPt) > viewportPt {
            teleports += 1
        }
        XCTAssertEqual(teleports, 1)
        XCTAssertEqual(samples.map { $0.blankPt }.max(), 0)
        XCTAssertTrue(samples.dropFirst().allSatisfy { $0.departing.isEmpty })
        XCTAssertEqual(ended, [id])
        let last = samples.last!
        XCTAssertNil(last.navigation)
        XCTAssertEqual(last.presentedOffsetPt, sim.lines.scale.points(targetOffset), accuracy: exact)
        let landed = last.rows.first { $0.key == target.raw }!
        XCTAssertEqual(landed.presentedTopPt, last.topPt, accuracy: exact)
    }
}

private final class EventRecorder: PositionEventSink {
    let record: (PositionEvent) -> Void

    init(_ record: @escaping (PositionEvent) -> Void) {
        self.record = record
    }

    func surface(_ surface: PositionSurface, emitted event: PositionEvent) {
        record(event)
    }
}
