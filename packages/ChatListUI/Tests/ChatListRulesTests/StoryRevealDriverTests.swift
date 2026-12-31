import PlatformServices
import XCTest
@testable import ChatListRules

final class StoryRevealDriverTests: XCTestCase {
    private final class Table: StoryRevealScrollTarget {
        var revealOffset: CGFloat = 0, revealLimit: CGFloat = 400
        func revealScroll(to y: CGFloat) { revealOffset = y }
    }

    private var time = 100.0
    private func driver(_ table: Table, revealed: Bool = false) -> StoryRevealDriver {
        StoryRevealDriver(table: table, model: StoryRevealModel(revealed: revealed), now: { [unowned self] in time })
    }

    private func scroll(_ driver: StoryRevealDriver, _ phase: PlatformScrollPhase, dy: CGFloat, momentum: PlatformScrollPhase = .none) -> Bool {
        time += 1.0 / 120.0
        let event = DesktopInputEvent(typeMask: 0, timestamp: time, scrollingDeltaY: dy, hasPreciseScrollingDeltas: true, location: .zero, scrollPhase: phase, momentumScrollPhase: momentum)
        return driver.handle(StoryRevealModel.input(event, time: StoryRevealDriver.eventTime(event, now: time)))
    }

    private func settle(_ driver: StoryRevealDriver) {
        var steps = 0
        while driver.model.isAnimating, steps < 600 {
            time += 1.0 / 120.0
            driver.tick()
            steps += 1
        }
        XCTAssertFalse(driver.model.isAnimating)
    }

    func testAPullAtTheTopRevealsTheStoriesAndReportsEveryStep() {
        let table = Table(), driver = driver(table)
        var steps: [(previous: CGFloat, tracking: Bool)] = []
        driver.didChange = { steps.append(($0, $1)) }
        XCTAssertTrue(scroll(driver, .began, dy: 20))
        XCTAssertTrue(scroll(driver, .active, dy: 30))
        XCTAssertGreaterThan(driver.model.fraction, 0.5)
        XCTAssertEqual(steps.last?.tracking, true)
        XCTAssertTrue(scroll(driver, .ended, dy: 0))
        settle(driver)
        XCTAssertEqual(driver.model.fraction, 1)
        XCTAssertEqual(steps.first?.previous, 0)
        XCTAssertEqual(steps.last?.tracking, false)
        XCTAssertEqual(table.revealOffset, 0)
        driver.tableDidScroll(to: 40)
        XCTAssertEqual(driver.model.spring?.target, 0)
    }

    func testAScrolledListKeepsItsGesture() {
        let table = Table()
        let driver = StoryRevealDriver(table: table, now: { XCTFail("Concealed stories requested a frame time"); return 100 })
        table.revealOffset = 120
        driver.tableDidScroll(to: table.revealOffset)
        XCTAssertFalse(scroll(driver, .began, dy: 20))
        XCTAssertFalse(scroll(driver, .active, dy: 20))
        XCTAssertEqual(driver.model.fraction, 0)
    }

    func testAFlickUpCollapsesTheStoriesAndMovesTheListWithinItsLimit() {
        for (limit, expected) in [(CGFloat(400), nil), (12, CGFloat(12)), (0, 0)] as [(CGFloat, CGFloat?)] {
            let table = Table(), driver = driver(table, revealed: true)
            table.revealLimit = limit
            for phase in [PlatformScrollPhase.began, .active, .active] { XCTAssertTrue(scroll(driver, phase, dy: -30)) }
            XCTAssertTrue(scroll(driver, .ended, dy: 0))
            settle(driver)
            XCTAssertEqual(driver.model.fraction, 0)
            XCTAssertLessThanOrEqual(table.revealOffset, limit)
            if let expected { XCTAssertEqual(table.revealOffset, expected) } else { XCTAssertGreaterThan(table.revealOffset, 0) }
        }
    }

    func testRevealingFromCodeAndDisabling() {
        let table = Table(), driver = driver(table)
        driver.setRevealed(true, animated: false)
        XCTAssertEqual(driver.model.fraction, 1)
        driver.setRevealed(false, animated: true)
        XCTAssertTrue(driver.model.isAnimating)
        settle(driver)
        XCTAssertEqual(driver.model.fraction, 0)
        var changes = 0
        driver.didChange = { _, _ in changes += 1 }
        driver.setEnabled(true)
        XCTAssertEqual(changes, 0)
        driver.setEnabled(false)
        XCTAssertFalse(scroll(driver, .began, dy: 20))
        XCTAssertEqual(driver.model.fraction, 0)
        driver.table = nil
        XCTAssertFalse(scroll(driver, .active, dy: 20))
    }

    func testInputTakesPhasesAndOnlyTrustsRecentTimestamps() {
        let phases: [(PlatformScrollPhase, StoryRevealInput.Phase, StoryRevealInput.Momentum)] = [
            (.none, .none, .none), (.began, .began, .began), (.active, .changed, .changed), (.ended, .ended, .ended), (.cancelled, .cancelled, .ended), (.mayBegin, .mayBegin, .none),
        ]
        for (platform, phase, momentum) in phases {
            let event = DesktopInputEvent(typeMask: 0, scrollingDeltaX: 3, scrollingDeltaY: -4, location: .zero, scrollPhase: platform)
            XCTAssertEqual(StoryRevealModel.input(event, time: 7), StoryRevealInput(phase: phase, momentum: .none, deltaX: 3, deltaY: -4, precise: false, time: 7))
            let glide = DesktopInputEvent(typeMask: 0, location: .zero, momentumScrollPhase: platform)
            XCTAssertEqual(StoryRevealModel.input(glide, time: 7).momentum, momentum)
        }
        for (stamp, expected) in [(9.8, 9.8), (10.2, 10), (9.4, 10), (0, 10)] {
            XCTAssertEqual(StoryRevealDriver.eventTime(DesktopInputEvent(typeMask: 0, timestamp: stamp, location: .zero), now: 10), expected)
        }
    }
}
