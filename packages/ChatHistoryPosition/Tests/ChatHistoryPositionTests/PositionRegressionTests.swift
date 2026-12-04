import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class PositionRegressionTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }

    func testEverythingSeed26RowsAboveAMorphingPinRowFollowTheRunningPinFollow() {
        let run = EngineHarness.run(Scenario(name: "everything 26", start: .pinned, frames: 75)
            .at(31, .grow(.newest, byPt: 4, at: .end, byUser: false))
            .at(43, .insert(count: 1, heightPt: 210, at: .after(.r(228))))
            .at(47, .rename(.r(221), toKey: 700_001)))
        assertClean(run, "everything 26", evaluates: [.instant, .anchor, .side, .pin, .presence, .rest])
        XCTAssertEqual(run.result.row(key(299), at: 74)!.presentedBottomPt, 700, accuracy: 0.5)
        XCTAssertEqual(run.result.displacement(key(295), frames: 30...74) ?? .nan, -4, accuracy: 0.5)
    }

    func testReadingUpdatesSeed27AGrowthAndDeleteOfOneRowInOneTransactionCountOnce() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 27", start: .pinned, frames: 40)
            .at(2, .insert(count: 3, heightPt: 31, at: .after(.r(299))))
            .at(3, .grow(.r(299), byPt: 126, at: .whole, byUser: false), .delete([.r(299)])))
        assertClean(run, "readingUpdates 27", evaluates: [.instant, .anchor, .side, .pin, .presence, .rest])
        XCTAssertEqual(run.result.displacement(key(290), frames: 1...39) ?? .nan, 140 - 3 * 31, accuracy: 0.5)
    }

    func testPromptStreamSeed20AGlideFrozenByInputLeavesNoTrailThatDrawsRowsAwayFromTheirBlock() {
        let reply = RowKey(800_005)
        var scenario = Scenario(name: "promptStream 20", start: .pinned, frames: 160)
            .at(1, .incoming(heightPt: 104))
            .at(4, .incoming(heightPt: 41))
            .at(13, .incoming(heightPt: 160))
            .at(34, .insets(topPt: nil, bottomPt: 569, curve: .easeOut(duration: 0.35)))
            .at(42, .grow(.r(299), byPt: 56, at: .end, byUser: false))
        for (frame, growth) in [(64, 14.0), (65, 15.0), (66, 10.0), (67, 8.0), (69, 10.0), (70, 10.0), (71, 23.0), (72, 11.0)] {
            scenario = scenario.at(frame, .grow(.key(800_002), byPt: growth, at: .end, byUser: false))
        }
        scenario = scenario
            .at(73, .incoming(heightPt: 102), .promptHold(.key(800_001), gapPt: 0))
            .at(78, .incoming(heightPt: 53))
            .at(92, .grow(.r(298), byPt: 29, at: .whole, byUser: false))
            .at(108, .grow(.key(reply.raw), byPt: 10, at: .end, byUser: false))
            .at(110, .grow(.key(reply.raw), byPt: 9, at: .end, byUser: false))
            .at(112, .input(.wheel(lines: -3)))
            .at(129, .grow(.key(reply.raw), byPt: 22, at: .end, byUser: false))
            .at(131, .grow(.r(294), byPt: 59, at: .start, byUser: true))
        let run = EngineHarness.run(scenario)
        assertClean(run, "promptStream 20", evaluates: [.instant, .anchor, .side, .presence, .rest])
        XCTAssertEqual(run.result.mode(at: 159)?.kind, .reading)
    }

    private func world(top: Double? = nil, loaded: Range<Int>? = nil) -> World {
        var world = World.w300()
        if let top = top { world.viewport.topPt = top }
        if let loaded = loaded { world.loaded = loaded }
        return world
    }

    private let rest: [InvariantId] = [.presence, .rest]

    func testReadingUpdatesSeed33AnInstantReflowOverARunningMorphKeepsTheAnchorExactlyInTheModel() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 33", start: .held(row: 132, placement: .center), frames: 120)
            .at(80, .grow(.r(132), byPt: 76, at: .at(12), byUser: true))
            .at(86, .reflow(rows: .rows([.r(134), .r(132), .r(131), .r(130), .r(136), .r(135)]), factor: 0.94)))
        assertClean(run, "readingUpdates 33", evaluates: [.anchor, .presence, .rest])
    }

    func testReadingUpdatesSeed56DeletingAHoveredRowEndsItsSoftLockAndMovesNothing() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 56", start: .reading(row: 11, offsetPt: 35), frames: 80)
            .at(30, .lock(.r(9), pointPt: 6, .tooltip))
            .at(58, .delete([.r(9)])))
        assertClean(run, "readingUpdates 56", evaluates: [.instant, .anchor, .side, .presence, .rest])
        assertNoFailures(Expectations.still(run.result, rows: [key(11), key(12)], frames: 57...79), "readingUpdates 56")
        XCTAssertNil(run.result.mode(at: 79)?.softLock)
    }

    func testLockedPointInsideARemovedSpanIsNotJudgedAgainstAPointThatNoLongerExists() {
        let start = EngineHarness.run(Scenario(name: "readingUpdates 1039", start: .held(row: 141, placement: .center), frames: 50)
            .at(3, .lock(.r(138), pointPt: 15, .reactionPicker))
            .at(23, .grow(.r(138), byPt: -25, at: .start, byUser: true)))
        assertClean(start, "readingUpdates 1039", evaluates: rest)
        let top = EngineHarness.run(Scenario(name: "linesAndLayout 116", world: world(top: 218), start: .pinned, frames: 50)
            .at(22, .jump(.r(51), JumpSpec(placement: .top(gapPx: 0), animated: false, highlight: nil)))
            .at(30, .grow(.r(51), byPt: -1, at: .start, byUser: false)))
        assertClean(top, "linesAndLayout 116", evaluates: rest)
    }

    func testReadingUpdatesSeed1100RowsEnteringDuringAnInstantReflowTakeTheirBlocksMotion() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 1100", start: .reading(row: 239, offsetPt: 7), frames: 120)
            .at(6, .insert(count: 2, heightPt: 195, at: .after(.r(243))))
            .at(80, .grow(.r(241), byPt: -28, at: .whole, byUser: false))
            .at(90, .reflow(rows: .rows([.r(239), .r(235), .r(239), .r(236), .r(240), .r(242)]), factor: 0.94)))
        assertClean(run, "readingUpdates 1100", evaluates: [.side, .presence, .rest])
    }

    func testReadingUpdatesSeed1027ARowEnteringBesideAFadingInsertFollowsTheNeighbourItTouches() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 1027", world: world(top: 83), start: .held(row: 105, placement: .center), frames: 150)
            .at(111, .grow(.r(105), byPt: 107, at: .end, byUser: false))
            .at(117, .insert(count: 3, heightPt: 188, at: .before(.r(106))))
            .at(119, .delete([.r(105)])))
        assertClean(run, "readingUpdates 1027", evaluates: [.instant, .side, .presence, .rest])
    }

    func testReadingUpdatesSeed102ARowEnteringBetweenNeighboursThatDoNotTouchNeedsToTouchOnlyOne() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 102", start: .pinned, frames: 90)
            .at(11, .incoming(heightPt: 203))
            .at(19, .grow(.r(299), byPt: 46, at: .end, byUser: false))
            .at(31, .grow(.r(299), byPt: 34, at: .whole, byUser: false))
            .at(42, .incoming(heightPt: 154))
            .at(44, .grow(.r(299), byPt: 86, at: .at(4), byUser: false))
            .at(47, .insert(count: 2, heightPt: 219, at: .before(.r(299))))
            .at(53, .delete([.r(299)])))
        assertClean(run, "readingUpdates 102", evaluates: [.instant, .side, .pin, .presence, .rest])
    }

    func testNavigationStormSeed121KeepInPlaceDuringInputKeepsTheUsersScroll() {
        let run = EngineHarness.run(Scenario(name: "navigationStorm 121", start: .held(row: 264, placement: .center), frames: 180)
            .at(132, .input(.wheel(lines: -11)))
            .at(139, .input(.wheel(lines: -12)))
            .at(141, .keepInPlace(.r(67))))
        assertClean(run, "navigationStorm 121")
    }

    func testNavigationStormSeed89KeepInPlaceTwiceDuringAGlideLeavesTheGlideAlone() {
        let run = EngineHarness.run(Scenario(name: "navigationStorm 89", world: world(top: 142), start: .held(row: 160, placement: .center), frames: 200)
            .at(133, .jump(.r(131), JumpSpec(placement: .minimalVisible, highlight: nil, skipsWhenFullyVisible: false)))
            .at(134, .keepInPlace(.r(297)), .keepInPlace(.r(229))))
        assertClean(run, "navigationStorm 89")
        XCTAssertEqual(run.result.navigationEnds.map { $0.end.landed }, [true, true])
    }

    func testNavigationStormSeed102AFarStartAfterRowsInsertedAboveIsTheAllowedTeleport() {
        let run = EngineHarness.run(Scenario(name: "navigationStorm 102", world: world(top: 48), start: .held(row: 39, placement: .center), frames: 140)
            .at(67, .toOldest)
            .at(75, .toOldest, .insert(count: 3, heightPt: 121, at: .before(.r(0)))))
        assertClean(run, "navigationStorm 102")
        XCTAssertEqual(run.result.mode(at: 139)?.hold, .jump)
    }

    func testPromptStreamSeed64AnArrivalDuringInputWhileHiddenSettlesToThePinWhenInputEnds() {
        let run = EngineHarness.run(Scenario(name: "promptStream 64", start: .pinned, frames: 120)
            .at(24, .hide)
            .at(76, .input(.wheel(lines: 4)))
            .at(77, .incoming(heightPt: 23))
            .at(78, .show))
        assertClean(run, "promptStream 64", evaluates: [.pin, .presence, .rest])
        XCTAssertEqual(run.result.row(RowKey(800_001), at: 119)!.presentedBottomPt, 700, accuracy: 0.5)
    }

    func testEverythingSeed1015InsertsBesideAnUnloadedRowAreNotSentAndDuplicateKeysAreIgnored() {
        let run = EngineHarness.run(Scenario(name: "everything 1015", world: world(top: 118, loaded: 106..<217), start: .held(row: 161, placement: .center), frames: 240)
            .at(44, .jumpUnloaded(historyIndex: 89, JumpSpec()))
            .at(136, .insert(count: 3, heightPt: 69, at: .before(.r(147))))
            .at(179, .jump(.r(117), JumpSpec())))
        assertClean(run, "everything 1015")
        let world = World.w300()
        let engine = PositionEngine(lines: world.lines)
        let snapshot = Snapshot(time: PositionTime(seconds: 1000), frame: 0, modelOffsetPx: 0, presentedOffsetPx: 0, top: nil, input: .idle,
                                overscrollPx: 0, isVisible: true)
        let specs = world.loadedSpecs()
        _ = engine.apply(PositionTransaction(ops: [.replaceWindow(specs)], window: .whole, lines: world.lines,
                                             intents: [Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: .newest)))], cause: .opening),
                         snapshot: snapshot)
        _ = engine.apply(PositionTransaction(ops: [.insert([specs[10], specs[20]], at: .end)]), snapshot: snapshot)
        XCTAssertEqual(engine.rowCount, 300)
        XCTAssertEqual(engine.documentPx, specs.reduce(0) { $0 + $1.heightPx })
    }

    func testReadingUpdatesSeed1012AHardLockOnARowAboveTheViewIsJudgedOnlyInTheModel() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 1012", start: .pinned, frames: 60)
            .at(1, .insert(count: 3, heightPt: 131, at: .after(.r(299))))
            .at(17, .insert(count: 3, heightPt: 140, at: .after(.r(299))))
            .at(24, .keepInPlace(.r(299)))
            .at(31, .lock(.r(298), pointPt: 35, .menu))
            .at(32, .insert(count: 3, heightPt: 195, at: .before(.r(299)))))
        assertClean(run, "readingUpdates 1012", evaluates: [.anchor, .presence, .rest])
    }

    func testEverythingSeed102AHoverLockEndsWhenAGlideMovesTheViewAway() {
        let run = EngineHarness.run(Scenario(name: "everything 102", world: world(loaded: 148..<239), start: .pinned, frames: 120)
            .at(38, .lock(.r(148), pointPt: 29, .hoverPanel))
            .at(39, .jump(.r(214), JumpSpec()))
            .at(46, .toOldest))
        assertClean(run, "everything 102")
        XCTAssertNil(run.result.mode(at: 40)?.softLock)
    }

    func testReadingUpdatesSeed1072AShrinkPastTheEndOfAHeldRowClampsItsPointAndIsNotJudgedAgainstIt() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 1072", world: world(top: 71), start: .held(row: 230, placement: .center), frames: 60)
            .at(34, .grow(.r(230), byPt: -29, at: .at(32), byUser: false)))
        assertClean(run, "readingUpdates 1072", evaluates: rest)
    }

    func testReadingUpdatesSeed1081AnUndrawnRowAboveAHoveredDeletionKeepsItsOwnMotionWhenItIsDrawn() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 1081", start: .reading(row: 27, offsetPt: 43), frames: 190)
            .at(103, .grow(.r(27), byPt: 121, at: .start, byUser: false))
            .at(129, .lock(.r(25), pointPt: 6, .hoverPanel))
            .at(147, .delete([.r(27)]))
            .at(154, .grow(.r(26), byPt: 75, at: .end, byUser: true)))
        assertClean(run, "readingUpdates 1081", evaluates: [.instant, .side, .presence, .rest])
    }

    func testARowThatLeavesTheDrawnWindowMidMotionComesBackWithItsBlock() {
        let run = EngineHarness.run(Scenario(name: "re-entry", start: .reading(row: 262, offsetPt: 52), frames: 110)
            .at(72, .grow(.r(264), byPt: 41, at: .at(3), byUser: false))
            .at(83, .delete([.r(264)])))
        assertClean(run, "re-entry", evaluates: [.instant, .side, .presence, .rest])
    }

    func testARowEnteringAcrossAClosingDeletionGapIsJudgedByItsOwnMotion() {
        let run = EngineHarness.run(Scenario(name: "closing gap", world: world(top: 87), start: .pinned, frames: 80)
            .at(10, .delete([.r(294)]))
            .at(14, .grow(.r(299), byPt: -26, at: .end, byUser: false))
            .at(32, .grow(.r(295), byPt: 24, at: .whole, byUser: false))
            .at(36, .insert(count: 2, heightPt: 115, at: .after(.r(299))))
            .at(43, .delete([.r(299)])))
        assertClean(run, "closing gap", evaluates: [.instant, .side, .pin, .presence, .rest])
    }

    func testReadingUpdatesSeed58AnUpdateWithoutOpsRestartsEveryRunningMotionTogether() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 58", start: .held(row: 169, placement: .center), frames: 90)
            .at(16, .delete([.r(173)]))
            .at(36, .keepInPlace(.r(170)))
            .at(50, .delete([.r(175)])))
        assertClean(run, "readingUpdates 58", evaluates: [.instant, .side, .presence, .rest])
    }

    func testReadingUpdatesSeed1083RowsInsertedOffScreenBesideASlidingRowEnterWhereTheyAre() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 1083", world: world(top: 156), start: .pinned, frames: 120)
            .at(7, .incoming(heightPt: 155))
            .at(78, .delete([.r(299)]))
            .at(83, .insert(count: 3, heightPt: 54, at: .before(.r(293))))
            .at(91, .delete([.r(297)])))
        assertClean(run, "readingUpdates 1083", evaluates: [.instant, .side, .pin, .presence, .rest])
    }

    func testReadingUpdatesSeed1121ALockPointBeyondItsRowIsClampedIntoTheRow() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 1121", start: .held(row: 6, placement: .center), frames: 100)
            .at(63, .grow(.r(4), byPt: -30, at: .at(28), byUser: true))
            .at(67, .lock(.r(4), pointPt: 14, .expansion))
            .at(76, .reflow(rows: .rows([.r(6), .r(8), .r(4), .r(3), .r(4), .r(6)]), factor: 1.01)))
        assertClean(run, "readingUpdates 1121", evaluates: [.anchor, .presence, .rest])
        XCTAssertLessThanOrEqual(run.result.mode(at: 70)?.anchor?.pointPx ?? .max, run.engine.heightPx(of: key(4)) ?? 0)
    }

    func testPartialWindowSeed1020AFarStartAfterAWindowArrivalLeavesNoStaleRowMotion() {
        let run = EngineHarness.run(Scenario(name: "partialWindow 1020", world: world(loaded: 45..<141), start: .pinned, frames: 200)
            .at(15, .jump(.r(57), JumpSpec(placement: .minimalVisible)))
            .at(17, .grow(.r(138), byPt: 89, at: .at(18), byUser: false))
            .at(110, .jump(.r(109), JumpSpec(placement: .minimalVisible, highlight: nil)), .input(.wheel(lines: -5)))
            .at(119, .jumpUnloaded(historyIndex: 145, JumpSpec(highlight: nil)))
            .at(138, .jump(.r(55), JumpSpec())))
        assertClean(run, "partialWindow 1020")
    }

    func testPartialWindowSeed2039AWindowAnswerArrivingWithAJumpToAMissingRowStillStartsItsNavigation() {
        let run = EngineHarness.run(Scenario(name: "partialWindow 2039", world: world(top: 174, loaded: 83..<143), start: .held(row: 95, placement: .center), frames: 160)
            .at(39, .jumpUnloaded(historyIndex: 197, JumpSpec(highlight: nil)))
            .at(63, .jumpUnloaded(historyIndex: 244, JumpSpec()))
            .at(75, .jump(.r(132), JumpSpec())))
        assertClean(run, "partialWindow 2039")
        let ends = run.result.navigationEnds.map { $0.end }
        let awaited = run.result.intents.filter { if case .jump(let j) = $0.intent.kind, case .unloaded = j.target { return true } else { return false } }.map { $0.intent.id }
        XCTAssertEqual(ends.filter { $0.id == awaited[1] }.map { $0.landed }, [true])
        XCTAssertFalse(run.result.mode(at: 159)?.awaitingWindow ?? true)
    }

    func testEverythingSeed3100RowsReplacedByATeleportNeedNotStayDrawn() {
        let run = EngineHarness.run(Scenario(name: "everything 3100", start: .reading(row: 30, offsetPt: 38), frames: 160)
            .at(38, .jump(.r(52), JumpSpec()))
            .at(57, .lock(.r(284), pointPt: 9, .expansion))
            .at(97, .insert(count: 3, heightPt: 178, at: .before(.r(208))))
            .at(103, .jump(.r(71), JumpSpec(placement: .minimalVisible, skipsWhenFullyVisible: false))))
        assertClean(run, "everything 3100")
    }

    func testEverythingSeed3114AHardLockFreezesTheGlideItInterrupts() {
        let run = EngineHarness.run(Scenario(name: "everything 3114", world: world(top: 219), start: .pinned, frames: 230)
            .at(5, .input(.wheel(lines: -1)))
            .at(23, .incoming(heightPt: 91))
            .at(44, .incoming(heightPt: 95))
            .at(109, .insert(count: 3, heightPt: 27, at: .after(.r(299))), .incoming(heightPt: 74))
            .at(152, .promptHold(.key(800_005), gapPt: 0))
            .at(155, .incoming(heightPt: 55))
            .at(162, .lock(.r(299), pointPt: 5, .expansion))
            .at(179, .delete([.r(299)])))
        assertClean(run, "everything 3114", evaluates: [.instant, .pin, .presence, .rest])
        let lock = run.decisions.first { $0.frame == 162 }
        XCTAssertTrue(lock?.navigation.hasPrefix("retarget") ?? false, lock?.navigation ?? "no decision")
        assertNoFailures(Expectations.still(run.result, rows: [key(299)], frames: 163...178), "the locked row kept gliding")
    }

    func testPinnedArrivalsSeed4053ARowDeletedAsTheComposerGrowsOverItStillFadesOut() {
        let run = EngineHarness.run(Scenario(name: "pinnedArrivals 4053", world: world(top: 52), start: .pinned, frames: 70)
            .at(19, .input(.wheel(lines: 1)))
            .at(21, .grow(.r(298), byPt: 61, at: .whole, byUser: false))
            .at(33, .insets(topPt: 139, bottomPt: 589, curve: nil), .delete([.r(299)])))
        assertClean(run, "pinnedArrivals 4053")
        XCTAssertTrue(run.result.samples.contains { $0.frame == 33 && $0.departing.contains { $0.key == 1299 } })
    }

    func testReadingUpdatesSeed4031ARowStillMovingFarAboveTakesTheShiftOfALaterUpdate() {
        let run = EngineHarness.run(Scenario(name: "readingUpdates 4031", start: .pinned, frames: 160)
            .at(0, .grow(.r(299), byPt: 69, at: .whole, byUser: false))
            .at(6, .grow(.r(299), byPt: 108, at: .end, byUser: false))
            .at(24, .reflow(rows: .rows([.r(298), .r(296), .r(299), .r(297), .r(299), .r(298)]), factor: 1.23))
            .at(40, .delete([.r(297)]))
            .at(61, .insert(count: 2, heightPt: 80, at: .after(.r(299))))
            .at(62, .delete([.r(298)]))
            .at(101, .grow(.r(299), byPt: 159, at: .start, byUser: false))
            .at(111, .insert(count: 2, heightPt: 186, at: .before(.r(299))))
            .at(114, .grow(.r(299), byPt: 56, at: .at(11), byUser: false))
            .at(117, .grow(.r(299), byPt: 69, at: .start, byUser: true))
            .at(125, .delete([.r(299)])))
        assertClean(run, "readingUpdates 4031", evaluates: [.instant, .pin, .presence, .rest])
    }
}
