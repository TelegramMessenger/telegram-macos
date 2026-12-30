import XCTest
@testable import ChatHistoryPosition

final class PositionRegressionTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let rest: [InvariantId] = [.presence, .rest]
    private let fullPin: [InvariantId] = [.instant, .anchor, .side, .pin, .presence, .rest]
    private let fullRead: [InvariantId] = [.instant, .anchor, .side, .presence, .rest]
    private let sidePin: [InvariantId] = [.instant, .side, .pin, .presence, .rest]
    private let sideRead: [InvariantId] = [.instant, .side, .presence, .rest]

    private func makeRows(keysFrom first: Int64, count: Int, height: Px) -> [RowSpec] {
        (0..<count).map { RowSpec(key: RowKey(first + Int64($0)), heightPx: height, order: HistoryOrder(major: first + Int64($0))) }
    }

    func testEverythingSeed26RowsAboveAMorphingPinRowFollowTheRunningPinFollow() {
        let run = EngineHarness.runChecked(Scenario(name: "everything 26", start: .pinned, frames: 75)
            .at(31, .grow(.newest, byPt: 4, at: .end, byUser: false))
            .at(43, .insert(count: 1, heightPt: 210, at: .after(.r(228))))
            .at(47, .rename(.r(221), toKey: 700_001)), evaluates: fullPin)
        XCTAssertEqual(run.result.row(key(299), at: 74)!.presentedBottomPt, 700, accuracy: 0.5)
        XCTAssertEqual(run.result.displacement(key(295), frames: 30...74) ?? .nan, -4, accuracy: 0.5)
    }

    func testReadingUpdatesSeed27AGrowthAndDeleteOfOneRowInOneTransactionCountOnce() {
        let run = EngineHarness.runChecked(Scenario(name: "readingUpdates 27", start: .pinned, frames: 40)
            .at(2, .insert(count: 3, heightPt: 31, at: .after(.r(299))))
            .at(3, .grow(.r(299), byPt: 126, at: .whole, byUser: false), .delete([.r(299)])), evaluates: fullPin)
        XCTAssertEqual(run.result.displacement(key(290), frames: 1...39) ?? .nan, 140 - 3 * 31, accuracy: 0.5)
    }

    func testPromptStreamSeed20AGlideFrozenByInputLeavesNoTrailThatDrawsRowsAwayFromTheirBlock() {
        let reply = RowKey(800_005)
        var scenario = Scenario(name: "promptStream 20", start: .pinned, frames: 160)
            .at(1, .incoming(heightPt: 104)).at(4, .incoming(heightPt: 41)).at(13, .incoming(heightPt: 160))
            .at(34, .insets(topPt: nil, bottomPt: 569, curve: .easeOut(duration: 0.35)))
            .at(42, .grow(.r(299), byPt: 56, at: .end, byUser: false))
        for (frame, growth) in [(64, 14.0), (65, 15.0), (66, 10.0), (67, 8.0), (69, 10.0), (70, 10.0), (71, 23.0), (72, 11.0)] {
            scenario = scenario.at(frame, .grow(.key(800_002), byPt: growth, at: .end, byUser: false))
        }
        scenario = scenario
            .at(73, .incoming(heightPt: 102), .promptHold(.key(800_001), gapPt: 0)).at(78, .incoming(heightPt: 53))
            .at(92, .grow(.r(298), byPt: 29, at: .whole, byUser: false))
            .at(108, .grow(.key(reply.raw), byPt: 10, at: .end, byUser: false))
            .at(110, .grow(.key(reply.raw), byPt: 9, at: .end, byUser: false))
            .at(112, .input(.wheel(lines: -3)))
            .at(129, .grow(.key(reply.raw), byPt: 22, at: .end, byUser: false))
            .at(131, .grow(.r(294), byPt: 59, at: .start, byUser: true))
        let run = EngineHarness.runChecked(scenario, evaluates: fullRead)
        XCTAssertEqual(run.result.mode(at: 159)?.kind, .reading)
    }

    func testReadingUpdatesSeed33AnInstantReflowOverARunningMorphKeepsTheAnchorExactlyInTheModel() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 33", start: .held(row: 132, placement: .center), frames: 120)
            .at(80, .grow(.r(132), byPt: 76, at: .at(12), byUser: true))
            .at(86, .reflow(rows: .rows([.r(134), .r(132), .r(131), .r(130), .r(136), .r(135)]), factor: 0.94)), evaluates: [.anchor, .presence, .rest])
    }

    func testReadingUpdatesSeed56DeletingARowAboveTheViewportMovesNothing() {
        let run = EngineHarness.runChecked(Scenario(name: "readingUpdates 56", start: .reading(row: 11, offsetPt: 35), frames: 80)
            .at(58, .delete([.r(9)])), evaluates: fullRead)
        run.assertStill([key(11), key(12)], frames: 57...79)
    }

    func testDeletingARowThatAShorterViewportPushedOutMovesNothing() {
        let run = EngineHarness.runChecked(Scenario(name: "shorter viewport", start: .reading(row: 100, offsetPt: 35), frames: 50)
            .at(20, .viewport(heightPt: 500)).at(30, .delete([.r(100)])), evaluates: rest)
        let seen = (101 ... 120).map(key).filter { run.result.row($0, at: 29) != nil && run.result.row($0, at: 49) != nil }
        XCTAssertGreaterThan(seen.count, 1)
        run.assertStill(seen, frames: 29...49)
    }

    func testTheRowAfterADeletedGroupStartTakesItsPlaceWithTheHeader() {
        let tops = [0.0, 20].map { header in
            EngineHarness.runChecked(Scenario(name: "group start", start: .reading(row: 100, offsetPt: 10), frames: 90)
                .at(20, .delete([.r(100)]), .grow(.r(101), byPt: header, at: .start, byUser: false)), evaluates: rest).result.row(key(101), at: 89)!.presentedTopPt
        }
        XCTAssertEqual(tops[1], tops[0], accuracy: 0.5)
    }

    func testHeldPointInsideARemovedSpanIsNotJudgedAgainstAPointThatNoLongerExists() {
        EngineHarness.runChecked(Scenario(name: "linesAndLayout 116", world: .w300(top: 218), start: .pinned, frames: 50)
            .at(22, .jump(.r(51), JumpSpec(placement: .top(gapPx: 0), animated: false, highlight: nil)))
            .at(30, .grow(.r(51), byPt: -1, at: .start, byUser: false)), evaluates: rest)
    }

    func testReadingUpdatesSeed1100RowsEnteringDuringAnInstantReflowTakeTheirBlocksMotion() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 1100", start: .reading(row: 239, offsetPt: 7), frames: 120)
            .at(6, .insert(count: 2, heightPt: 195, at: .after(.r(243))))
            .at(80, .grow(.r(241), byPt: -28, at: .whole, byUser: false))
            .at(90, .reflow(rows: .rows([.r(239), .r(235), .r(239), .r(236), .r(240), .r(242)]), factor: 0.94)), evaluates: [.side, .presence, .rest])
    }

    func testReadingUpdatesSeed1027ARowEnteringBesideAFadingInsertFollowsTheNeighbourItTouches() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 1027", world: .w300(top: 83), start: .held(row: 105, placement: .center), frames: 150)
            .at(111, .grow(.r(105), byPt: 107, at: .end, byUser: false))
            .at(117, .insert(count: 3, heightPt: 188, at: .before(.r(106))))
            .at(119, .delete([.r(105)])), evaluates: sideRead)
    }

    func testReadingUpdatesSeed102ARowEnteringBetweenNeighboursThatDoNotTouchNeedsToTouchOnlyOne() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 102", start: .pinned, frames: 90)
            .at(11, .incoming(heightPt: 203)).at(19, .grow(.r(299), byPt: 46, at: .end, byUser: false))
            .at(31, .grow(.r(299), byPt: 34, at: .whole, byUser: false)).at(42, .incoming(heightPt: 154))
            .at(44, .grow(.r(299), byPt: 86, at: .at(4), byUser: false))
            .at(47, .insert(count: 2, heightPt: 219, at: .before(.r(299)))).at(53, .delete([.r(299)])), evaluates: sidePin)
    }

    func testNavigationStormSeed121KeepInPlaceDuringInputKeepsTheUsersScroll() {
        EngineHarness.runChecked(Scenario(name: "navigationStorm 121", start: .held(row: 264, placement: .center), frames: 180)
            .at(132, .input(.wheel(lines: -11))).at(139, .input(.wheel(lines: -12))).at(141, .keepInPlace(.r(67))))
    }

    func testNavigationStormSeed89KeepInPlaceTwiceDuringAGlideLeavesTheGlideAlone() {
        let run = EngineHarness.runChecked(Scenario(name: "navigationStorm 89", world: .w300(top: 142), start: .held(row: 160, placement: .center), frames: 200)
            .at(133, .jump(.r(131), JumpSpec(placement: .minimalVisible, highlight: nil, skipsWhenFullyVisible: false)))
            .at(134, .keepInPlace(.r(297)), .keepInPlace(.r(229))))
        XCTAssertEqual(run.result.navigationEnds.map(\.end.landed), [true, true])
    }

    func testNavigationStormSeed102AFarStartAfterRowsInsertedAboveIsTheAllowedTeleport() {
        let run = EngineHarness.runChecked(Scenario(name: "navigationStorm 102", world: .w300(top: 48), start: .held(row: 39, placement: .center), frames: 140)
            .at(67, .toOldest).at(75, .toOldest, .insert(count: 3, heightPt: 121, at: .before(.r(0)))))
        XCTAssertEqual(run.result.mode(at: 139)?.hold, .jump)
    }

    func testPromptStreamSeed64AnArrivalDuringInputWhileHiddenSettlesToThePinWhenInputEnds() {
        let run = EngineHarness.runChecked(Scenario(name: "promptStream 64", start: .pinned, frames: 120)
            .at(24, .hide).at(76, .input(.wheel(lines: 4))).at(77, .incoming(heightPt: 23)).at(78, .show), evaluates: [.pin, .presence, .rest])
        XCTAssertEqual(run.result.row(RowKey(800_001), at: 119)!.presentedBottomPt, 700, accuracy: 0.5)
    }

    func testEverythingSeed1015InsertsBesideAnUnloadedRowAreNotSentAndDuplicateKeysAreIgnored() {
        EngineHarness.runChecked(Scenario(name: "everything 1015", world: .w300(loaded: 106..<217, top: 118), start: .held(row: 161, placement: .center), frames: 240)
            .at(44, .jumpUnloaded(historyIndex: 89, JumpSpec())).at(136, .insert(count: 3, heightPt: 69, at: .before(.r(147)))).at(179, .jump(.r(117), JumpSpec())))
        let world = World.w300(), engine = PositionEngine(lines: world.lines), specs = world.loadedSpecs()
        _ = engine.openFixture(specs, initialLines: world.lines)
        _ = engine.apply(FixtureTransaction(ops: [.insert([specs[10], specs[20]], at: .end)]), snapshot: .testSnapshot())
        XCTAssertEqual(engine.rowCount, 300)
        XCTAssertEqual(engine.rows.last?.bottomPx, specs.reduce(0) { $0 + $1.heightPx })
    }

    func testReadingUpdatesSeed1072AShrinkPastTheEndOfAHeldRowClampsItsPointAndIsNotJudgedAgainstIt() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 1072", world: .w300(top: 71), start: .held(row: 230, placement: .center), frames: 60)
            .at(34, .grow(.r(230), byPt: -29, at: .at(32), byUser: false)), evaluates: rest)
    }

    func testReadingUpdatesSeed1081AnUndrawnRowAboveADeletionKeepsItsOwnMotionWhenItIsDrawn() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 1081", start: .reading(row: 27, offsetPt: 43), frames: 190)
            .at(103, .grow(.r(27), byPt: 121, at: .start, byUser: false)).at(147, .delete([.r(27)])).at(154, .grow(.r(26), byPt: 75, at: .end, byUser: true)), evaluates: sideRead)
    }

    func testARowThatLeavesTheDrawnWindowMidMotionComesBackWithItsBlock() {
        EngineHarness.runChecked(Scenario(name: "re-entry", start: .reading(row: 262, offsetPt: 52), frames: 110)
            .at(72, .grow(.r(264), byPt: 41, at: .at(3), byUser: false)).at(83, .delete([.r(264)])), evaluates: sideRead)
    }

    func testARowEnteringAcrossAClosingDeletionGapIsJudgedByItsOwnMotion() {
        EngineHarness.runChecked(Scenario(name: "closing gap", world: .w300(top: 87), start: .pinned, frames: 80)
            .at(10, .delete([.r(294)])).at(14, .grow(.r(299), byPt: -26, at: .end, byUser: false))
            .at(32, .grow(.r(295), byPt: 24, at: .whole, byUser: false)).at(36, .insert(count: 2, heightPt: 115, at: .after(.r(299)))).at(43, .delete([.r(299)])), evaluates: sidePin)
    }

    func testReadingUpdatesSeed58AnUpdateWithoutOpsRestartsEveryRunningMotionTogether() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 58", start: .held(row: 169, placement: .center), frames: 90)
            .at(16, .delete([.r(173)])).at(36, .keepInPlace(.r(170))).at(50, .delete([.r(175)])), evaluates: sideRead)
    }

    func testReadingUpdatesSeed1083RowsInsertedOffScreenBesideASlidingRowEnterWhereTheyAre() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 1083", world: .w300(top: 156), start: .pinned, frames: 120)
            .at(7, .incoming(heightPt: 155)).at(78, .delete([.r(299)])).at(83, .insert(count: 3, heightPt: 54, at: .before(.r(293)))).at(91, .delete([.r(297)])), evaluates: sidePin)
    }

    func testPartialWindowSeed1020AFarStartAfterAWindowArrivalLeavesNoStaleRowMotion() {
        EngineHarness.runChecked(Scenario(name: "partialWindow 1020", world: .w300(loaded: 45..<141), start: .pinned, frames: 200)
            .at(15, .jump(.r(57), JumpSpec(placement: .minimalVisible))).at(17, .grow(.r(138), byPt: 89, at: .at(18), byUser: false))
            .at(110, .jump(.r(109), JumpSpec(placement: .minimalVisible, highlight: nil)), .input(.wheel(lines: -5)))
            .at(119, .jumpUnloaded(historyIndex: 145, JumpSpec(highlight: nil))).at(138, .jump(.r(55), JumpSpec())))
    }

    func testPartialWindowSeed2039AWindowAnswerArrivingWithAJumpToAMissingRowStillStartsItsNavigation() {
        let run = EngineHarness.runChecked(Scenario(name: "partialWindow 2039", world: .w300(loaded: 83..<143, top: 174), start: .held(row: 95, placement: .center), frames: 160)
            .at(39, .jumpUnloaded(historyIndex: 197, JumpSpec(highlight: nil))).at(63, .jumpUnloaded(historyIndex: 244, JumpSpec())).at(75, .jump(.r(132), JumpSpec())))
        let awaited = run.result.intents.filter { if case .jump(let j) = $0.intent.kind, case .unloaded = j.target { return true } else { return false } }.map(\.intent.id)
        XCTAssertEqual(run.ends(awaited[1]).map(\.landed), [true])
        XCTAssertFalse(run.result.mode(at: 159)?.awaitingWindow ?? true)
    }

    func testEverythingSeed3100RowsReplacedByATeleportNeedNotStayDrawn() {
        EngineHarness.runChecked(Scenario(name: "everything 3100", start: .reading(row: 30, offsetPt: 38), frames: 160)
            .at(38, .jump(.r(52), JumpSpec())).at(97, .insert(count: 3, heightPt: 178, at: .before(.r(208))))
            .at(103, .jump(.r(71), JumpSpec(placement: .minimalVisible, skipsWhenFullyVisible: false))))
    }

    func testPinnedArrivalsSeed4053ARowDeletedAsTheComposerGrowsOverItStillFadesOut() {
        let run = EngineHarness.runChecked(Scenario(name: "pinnedArrivals 4053", world: .w300(top: 52), start: .pinned, frames: 70)
            .at(19, .input(.wheel(lines: 1))).at(21, .grow(.r(298), byPt: 61, at: .whole, byUser: false))
            .at(33, .insets(topPt: 139, bottomPt: 589, curve: nil), .delete([.r(299)])))
        XCTAssertTrue(run.result.samples.contains { $0.frame == 33 && $0.departing.contains { $0.key == 1299 } })
    }

    func testReadingUpdatesSeed4031ARowStillMovingFarAboveTakesTheShiftOfALaterUpdate() {
        EngineHarness.runChecked(Scenario(name: "readingUpdates 4031", start: .pinned, frames: 160)
            .at(0, .grow(.r(299), byPt: 69, at: .whole, byUser: false)).at(6, .grow(.r(299), byPt: 108, at: .end, byUser: false))
            .at(24, .reflow(rows: .rows([.r(298), .r(296), .r(299), .r(297), .r(299), .r(298)]), factor: 1.23))
            .at(40, .delete([.r(297)])).at(61, .insert(count: 2, heightPt: 80, at: .after(.r(299)))).at(62, .delete([.r(298)]))
            .at(101, .grow(.r(299), byPt: 159, at: .start, byUser: false)).at(111, .insert(count: 2, heightPt: 186, at: .before(.r(299))))
            .at(114, .grow(.r(299), byPt: 56, at: .at(11), byUser: false)).at(117, .grow(.r(299), byPt: 69, at: .start, byUser: true))
            .at(125, .delete([.r(299)])), evaluates: [.instant, .pin, .presence, .rest])
    }

    func testStartAfterWindowUsesClampedFallbackOffsetInsteadOfOldPresentedOffset() {
        let lines = Lines(viewportPx: 600, topPx: 0, bottomPx: 600, scale: PixelScale(factor: 1)), engine = PositionEngine(lines: lines)
        let open = engine.openFixture(makeRows(keysFrom: 1, count: 120, height: 100), window: WindowEdges(containsOldest: false, containsNewest: true), initialLines: lines, snapshot: .testSnapshot(time: 10))
        let jumpId = engine.mintIntentId()
        let jump = Jump(target: .unloaded(HistoryRef(raw: 5000)), placement: .minimalVisible, animated: true, highlight: nil)
        _ = engine.apply(FixtureTransaction(window: WindowEdges(containsOldest: false, containsNewest: true), intents: [Intent(id: jumpId, kind: .jump(jump))]), snapshot: .testSnapshot(time: 11, offset: open.offsetPx))
        let resolved = engine.apply(FixtureTransaction(ops: [.replaceWindow(makeRows(keysFrom: 5000, count: 20, height: 100))], window: WindowEdges(containsOldest: false, containsNewest: false), resolutions: [.found(jumpId, RowKey(5015), nil)], cause: .history), snapshot: .testSnapshot(time: 12, offset: open.offsetPx))
        XCTAssertEqual(resolved.offsetPx, 1400)
        XCTAssertEqual(resolved.navigation, .none)
        XCTAssertEqual(resolved.ended.first?.reason, .noMotion)
    }

    func testRevealDuringTrackingClearsTracking() {
        let lines = Lines(viewportPx: 600, topPx: 0, bottomPx: 600, scale: PixelScale(factor: 1)), engine = PositionEngine(lines: lines)
        let baseOffset = engine.openFixture(makeRows(keysFrom: 1, count: 50, height: 100), window: WindowEdges(containsOldest: false, containsNewest: false), initialLines: lines, snapshot: .testSnapshot(time: 10)).offsetPx
        let s3 = Snapshot.testSnapshot(time: 13, offset: baseOffset)
        _ = engine.handle(.inputBegan(.wheel), snapshot: s3)
        let reveal = engine.apply(FixtureTransaction(intents: [Intent(id: engine.mintIntentId(), kind: .reveal(RowKey(5), animated: true))]), snapshot: s3)
        XCTAssertNotEqual(reveal.navigation, .none)
        XCTAssertEqual(engine.handle(.frame, snapshot: Snapshot.testSnapshot(time: 13.016, offset: baseOffset)).offsetPx, reveal.offsetPx)
    }

    func testNonAnimatedEdgeIntentsStayNonAnimatedAcrossWindowLoad() {
        let lines = Lines(viewportPx: 600, topPx: 0, bottomPx: 600, scale: PixelScale(factor: 1)), engine = PositionEngine(lines: lines)
        var decision = engine.openFixture(makeRows(keysFrom: 100, count: 20, height: 100), window: WindowEdges(containsOldest: false, containsNewest: false), initialLines: lines, snapshot: .testSnapshot(time: 10))
        var current = WindowEdges(containsOldest: false, containsNewest: false)
        let edges: [(IntentKind, Int64, Int64, WindowEdges)] = [
            (.toOldest(animated: false), 1, 1, WindowEdges(containsOldest: true, containsNewest: false)),
            (.toNewest(ToNewest(animated: false, reason: .goDown)), 200, 219, WindowEdges(containsOldest: false, containsNewest: true)),
        ]
        for (step, (kind, first, target, window)) in edges.enumerated() {
            let id = engine.mintIntentId(), snapshot = Snapshot.testSnapshot(time: Double(11 + step), offset: decision.offsetPx)
            _ = engine.apply(FixtureTransaction(window: current, intents: [Intent(id: id, kind: kind)]), snapshot: snapshot)
            current = window
            decision = engine.apply(FixtureTransaction(ops: [.replaceWindow(makeRows(keysFrom: first, count: 20, height: 100))], window: window, resolutions: [.found(id, RowKey(target), nil)]), snapshot: snapshot)
            XCTAssertEqual(decision.navigation, .none)
            XCTAssertEqual(decision.ended.first?.landed, true)
        }
    }
}
