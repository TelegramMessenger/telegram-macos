import CoreGraphics
import XCTest
@testable import HarnessCore

final class DotScopeFrameClockTests: XCTestCase {
    func testTheFirstFrameAfterAResumeUsesItsOwnDurationNotTheGap() {
        var clock = DotScopeFrameClock()
        XCTAssertEqual(clock.tick(timestamp: 100, targetTimestamp: 100 + 1.0 / 120.0), 1.0 / 120.0, accuracy: 1e-9)
        XCTAssertEqual(clock.tick(timestamp: 100 + 1.0 / 120.0, targetTimestamp: 100 + 2.0 / 120.0), 1.0 / 120.0, accuracy: 1e-9)
        clock.reset()
        XCTAssertEqual(clock.tick(timestamp: 500, targetTimestamp: 500 + 1.0 / 60.0), 1.0 / 60.0, accuracy: 1e-9)
    }

    func testDeltasClampBetween240HzAnd20Hz() {
        var clock = DotScopeFrameClock()
        _ = clock.tick(timestamp: 0, targetTimestamp: 1)
        XCTAssertEqual(clock.tick(timestamp: 1, targetTimestamp: 3), DotScopeFrameClock.longest)
        XCTAssertEqual(clock.tick(timestamp: 3, targetTimestamp: 3.0001), DotScopeFrameClock.shortest)
        XCTAssertEqual(clock.tick(timestamp: 3, targetTimestamp: 2), DotScopeFrameClock.shortest)
    }
}

final class HUDPlacementScreenTests: XCTestCase {
    let frames = [
        CGRect(x: 0, y: 0, width: 1512, height: 982),
        CGRect(x: -2560, y: 0, width: 2560, height: 1440)
    ]

    func testThePointerPicksItsScreenIncludingTheTopRowOfTheMenuBar() {
        XCTAssertEqual(HUDPlacement.screenIndex(containing: CGPoint(x: 700, y: 400), in: frames, main: 1), 0)
        XCTAssertEqual(HUDPlacement.screenIndex(containing: CGPoint(x: -10, y: 1439), in: frames, main: 0), 1)
        XCTAssertEqual(HUDPlacement.screenIndex(containing: CGPoint(x: 700, y: 982), in: frames, main: 1), 0)
        XCTAssertEqual(HUDPlacement.screenIndex(containing: CGPoint(x: 0, y: 100), in: frames, main: 1), 0)
    }

    func testAPointerOffEveryScreenFallsBackToTheMainOne() {
        XCTAssertEqual(HUDPlacement.screenIndex(containing: CGPoint(x: 5000, y: 5000), in: frames, main: 1), 1)
        XCTAssertNil(HUDPlacement.screenIndex(containing: CGPoint(x: 5000, y: 5000), in: [], main: nil))
    }

    func testTheContentIsTheWindowWithItsWidestPlate() {
        let content = HUDPlacement.content(islandSpread: 28)
        XCTAssertEqual(content.window, CGSize(width: 320, height: 128))
        XCTAssertEqual(content.plate, CGSize(width: 296, height: 26))
        XCTAssertEqual(content.islandSpread, 28)
    }
}

final class DictationTonesPlaybackTests: XCTestCase {
    func testDoneOnlyPlaysTwoSecondsAfterStop() {
        var policy = DictationTonePolicy()
        XCTAssertTrue(policy.admit(.done, at: 1, duration: 0.33))
        XCTAssertTrue(policy.admit(.stop, at: 10, duration: 0.23))
        XCTAssertFalse(policy.admit(.done, at: 11.9, duration: 0.33))
        XCTAssertTrue(policy.admit(.done, at: 12, duration: 0.33))
        XCTAssertTrue(policy.admit(.error, at: 10.5, duration: 0.28))
    }

    func testARetractedStartIsDroppedInsideTheGraceAndFadedWhileItSounds() {
        var policy = DictationTonePolicy()
        policy.requestStart()
        XCTAssertEqual(policy.retractStart(at: 0.01), .drop)
        XCTAssertFalse(policy.startPending)
        XCTAssertEqual(policy.retractStart(at: 0.02), .none)
        policy.requestStart()
        XCTAssertTrue(policy.admit(.start, at: 0.04, duration: 0.116))
        XCTAssertFalse(policy.startPending)
        XCTAssertEqual(policy.retractStart(at: 0.1), .fade)
        XCTAssertEqual(policy.retractStart(at: 0.11), .none)
        XCTAssertTrue(policy.admit(.start, at: 1, duration: 0.116))
        XCTAssertEqual(policy.retractStart(at: 1.2), .none)
    }

    func testPlayersAreReleasedFiveMinutesAfterTheLastToneEnds() {
        var policy = DictationTonePolicy()
        XCTAssertTrue(policy.idle(at: 0))
        XCTAssertTrue(policy.admit(.stop, at: 10, duration: 0.25))
        XCTAssertTrue(policy.admit(.start, at: 10.125, duration: 0.0625))
        XCTAssertFalse(policy.idle(at: 10.25 + 299))
        XCTAssertTrue(policy.idle(at: 10.25 + DictationTonePolicy.idleRelease))
    }
}
