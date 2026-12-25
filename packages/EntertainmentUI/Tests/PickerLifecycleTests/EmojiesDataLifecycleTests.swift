import Foundation
import PickerLifecycle
import XCTest

final class EmojiesDataLifecycleTests: XCTestCase {
    private final class Clock {
        private var armed: [Int: (delay: Double, fire: () -> Void)] = [:]
        private var serial = 0

        var delays: [Double] { armed.sorted { $0.key < $1.key }.map(\.value.delay) }

        func schedule(_ delay: Double, _ fire: @escaping () -> Void) -> () -> Void {
            serial += 1
            let token = serial
            armed[token] = (delay, fire)
            return { [weak self] in self?.armed[token] = nil }
        }

        func fire() {
            let due = armed
            armed.removeAll()
            due.values.forEach { $0.fire() }
        }
    }

    private let clock = Clock()
    private var log: [String] = []

    private func lifecycle(timeout: Double? = nil) throws -> EmojiesDataLifecycle {
        let lifecycle = EmojiesDataLifecycle(document: try PickerDocument.compiled("picker.data-lifecycle"), timeout: timeout, schedule: clock.schedule)
        lifecycle.attach(release: { [unowned self] in log.append("release") }, rebuild: { [unowned self] in log.append("rebuild") })
        return lifecycle
    }

    private func show(_ lifecycle: EmojiesDataLifecycle, _ events: String...) {
        for event in events {
            lifecycle.visibility(event, onStage: { [unowned self] in log.append($0 ? "stage on" : "stage off") }, beforeDisappearing: { log.append("leaving") })
        }
    }

    private func taken() -> [String] {
        defer { log.removeAll() }
        return log
    }

    func testDataIsReleasedOnceFiveMinutesAfterTheTabAndItsPanelAreHidden() throws {
        let lifecycle = try lifecycle()
        show(lifecycle, "hostWillAppear", "willAppear")
        XCTAssertTrue(lifecycle.isVisible)
        show(lifecycle, "willDisappear")
        XCTAssertFalse(lifecycle.isVisible)
        XCTAssertEqual(clock.delays, [])
        show(lifecycle, "hostWillDisappear")
        XCTAssertEqual(clock.delays, [300])
        XCTAssertEqual(taken(), ["stage on", "leaving", "stage off"])
        clock.fire()
        XCTAssertEqual(taken(), ["release"])
        show(lifecycle, "hostWillDisappear")
        XCTAssertEqual(clock.delays, [])
    }

    func testAPickerWithoutAPanelAroundItUsesItsOwnTimeout() throws {
        let lifecycle = try lifecycle(timeout: 8)
        show(lifecycle, "willAppear", "willDisappear", "willDisappear")
        XCTAssertEqual(clock.delays, [8])
    }

    func testShowingTheTabOrItsPanelKeepsTheData() throws {
        let lifecycle = try lifecycle()
        for event in ["willAppear", "hostWillAppear"] {
            show(lifecycle, "willAppear", "willDisappear", "hostWillDisappear")
            XCTAssertEqual(clock.delays, [300], event)
            show(lifecycle, event)
            XCTAssertEqual(clock.delays, [], event)
        }
        XCTAssertFalse(taken().contains("release"))
    }

    func testAReleasedTabIsRebuiltWhenShownAndRestoresItsPlaceAfterTheFirstRows() throws {
        let lifecycle = try lifecycle()
        show(lifecycle, "willAppear", "willDisappear")
        clock.fire()
        _ = taken()
        show(lifecycle, "willAppear")
        XCTAssertEqual(taken(), ["stage on", "rebuild"])
        lifecycle.whenRebuilt { [unowned self] in log.append("restored") }
        XCTAssertEqual(taken(), [])
        lifecycle.didApplyTransition()
        lifecycle.didApplyTransition()
        XCTAssertEqual(taken(), ["restored"])
        lifecycle.whenRebuilt { [unowned self] in log.append("at once") }
        XCTAssertEqual(taken(), ["at once"])
    }

    func testOpeningAChatRebuildsAReleasedTabOffscreen() throws {
        let lifecycle = try lifecycle()
        show(lifecycle, "prepare")
        XCTAssertEqual(taken(), [])
        show(lifecycle, "willAppear", "willDisappear")
        clock.fire()
        _ = taken()
        show(lifecycle, "prepare")
        XCTAssertEqual(taken(), ["stage on", "rebuild"])
        XCTAssertEqual(clock.delays, [300])
        XCTAssertFalse(lifecycle.isVisible)
        lifecycle.didApplyTransition()
        XCTAssertEqual(taken(), ["stage off"])
        XCTAssertEqual(clock.delays, [300])
        clock.fire()
        XCTAssertEqual(taken(), ["release"])
    }

    func testARebuildThatNeverFinishedIsReleasedWithItsCallbacks() throws {
        let lifecycle = try lifecycle()
        show(lifecycle, "willAppear", "willDisappear")
        clock.fire()
        show(lifecycle, "prepare")
        lifecycle.whenRebuilt { [unowned self] in log.append("restored") }
        _ = taken()
        clock.fire()
        lifecycle.didApplyTransition()
        XCTAssertEqual(taken(), ["release"])
        show(lifecycle, "willAppear")
        lifecycle.didApplyTransition()
        XCTAssertEqual(taken(), ["stage on", "rebuild"])
    }

    func testAnInvalidatedOrDeallocatedTabNeverFires() throws {
        var lifecycle: EmojiesDataLifecycle? = try lifecycle()
        show(try XCTUnwrap(lifecycle), "willAppear", "willDisappear")
        lifecycle?.invalidate()
        XCTAssertEqual(clock.delays, [])
        show(try XCTUnwrap(lifecycle), "willAppear", "willDisappear")
        XCTAssertEqual(clock.delays, [])
        lifecycle = try self.lifecycle()
        show(try XCTUnwrap(lifecycle), "willAppear", "willDisappear")
        XCTAssertEqual(clock.delays, [300])
        lifecycle = nil
        XCTAssertEqual(clock.delays, [])
        XCTAssertFalse(taken().contains("release"))
    }

    func testTheMainQueueTimerFiresOnceUnlessCancelled() {
        let fired = expectation(description: "fired"), cancelled = expectation(description: "cancelled")
        cancelled.isInverted = true
        let timers = [
            EmojiesDataLifecycle.onMainQueue(0.01) {
                XCTAssertTrue(Thread.isMainThread)
                fired.fulfill()
            },
            EmojiesDataLifecycle.onMainQueue(0.01) { cancelled.fulfill() },
        ]
        timers[1]()
        wait(for: [fired, cancelled], timeout: 0.3)
        timers[0]()
    }
}
