import PickerLifecycle
import XCTest

final class EntertainmentSectionsLifecycleTests: XCTestCase {
    private var calls: [String] = []
    private var timers: [(delay: Double, fire: () -> Void)] = []

    private func pager(selected: Int = 0) throws -> EntertainmentSectionsLifecycle {
        EntertainmentSectionsLifecycle(document: try PickerDocument.compiled("pager.lifecycle"), count: 3, selected: selected, schedule: { [unowned self] in timers.append(($0, $1)) },
                                       send: { [unowned self] in calls.append("\($0) \($1)" + ($2 ? " animated" : "")) })
    }

    private func shown(selected: Int = 0) throws -> EntertainmentSectionsLifecycle {
        let pager = try pager(selected: selected)
        pager.willAppear(false)
        pager.didAppear(false)
        _ = taken()
        return pager
    }

    private func taken() -> [String] {
        defer { calls.removeAll() }
        return calls
    }

    private func fireTimers() {
        let due = timers
        timers.removeAll()
        due.forEach { $0.fire() }
    }

    func testOnlyTheSelectedTabAppearsAndLeavesWithThePanel() throws {
        let pager = try pager(selected: 1)
        pager.attachSelected()
        pager.willAppear(false)
        pager.didAppear(false)
        XCTAssertEqual(taken(), ["willAppear 1 animated", "didAppear 1"])
        pager.willDisappear(true)
        pager.didDisappear(false)
        XCTAssertEqual(taken(), ["willDisappear 1 animated", "didDisappear 1"])
        XCTAssertEqual(pager.selectedIndex, 1)
    }

    func testASwipeShowsTheNextTabAndSettlesAfterItsAnimation() throws {
        let pager = try shown()
        pager.track(position: 0.2)
        pager.track(position: 0.6)
        XCTAssertEqual(taken(), ["willAppear 1 animated"])
        XCTAssertEqual(pager.selectedIndex, 0)
        pager.commit(1)
        XCTAssertEqual(pager.selectedIndex, 1)
        XCTAssertEqual(taken(), ["willDisappear 0 animated"])
        XCTAssertEqual(timers.map(\.delay), [0.4])
        fireTimers()
        XCTAssertEqual(taken(), ["didDisappear 0 animated", "didAppear 1 animated"])
    }

    func testOnlyTheNewestSettleCounts() throws {
        let pager = try shown()
        pager.commit(1)
        pager.settled()
        XCTAssertEqual(timers.count, 2)
        _ = taken()
        let newest = timers.removeLast()
        fireTimers()
        XCTAssertEqual(taken(), [])
        newest.fire()
        XCTAssertEqual(taken(), ["didDisappear 0 animated", "didAppear 1 animated"])
    }

    func testANewSwipeFinishesTheOneBefore() throws {
        let pager = try shown()
        pager.commit(1)
        _ = taken()
        pager.track(position: 1.3)
        XCTAssertEqual(taken(), ["didDisappear 0 animated", "didAppear 1 animated", "willAppear 2 animated"])
        fireTimers()
        XCTAssertEqual(taken(), [])
    }

    func testAPreparedTabIsDismissedUnlessTheSwipeHoldsIt() throws {
        let pager = try shown()
        pager.prepareAppearing(1)
        pager.cancelAppearing(1)
        XCTAssertEqual(taken(), ["willAppear 1 animated", "willDisappear 1", "didDisappear 1"])
        pager.track(position: 0.5)
        pager.cancelAppearing(1)
        XCTAssertEqual(taken(), ["willAppear 1 animated"])
    }

    func testHidingThePanelDuringASwipeDismissesBothTabsAndItsTimer() throws {
        let pager = try shown()
        pager.commit(2)
        _ = taken()
        pager.willDisappear(false)
        pager.didDisappear(false)
        XCTAssertEqual(taken(), ["didDisappear 0 animated", "willDisappear 2", "didDisappear 2"])
        fireTimers()
        XCTAssertEqual(taken(), [])
    }

    func testTabsOutsideThePanelAreIgnored() throws {
        let pager = try shown(selected: 2)
        pager.track(position: 2.4)
        for index in [-1, 2, 3] { pager.commit(index) }
        XCTAssertEqual(taken(), [])
        XCTAssertEqual(pager.selectedIndex, 2)
        let missing = EntertainmentSectionsLifecycle(document: nil, count: 3, selected: 1) { _, _, _ in XCTFail("no document, no calls") }
        missing.willAppear(true)
        missing.commit(0)
        XCTAssertEqual(missing.selectedIndex, 1)
    }

    func testASettleRunsOnTheMainQueueAndDoesNotKeepThePagerAlive() throws {
        let settled = expectation(description: "settled")
        var pager: EntertainmentSectionsLifecycle? = EntertainmentSectionsLifecycle(document: try PickerDocument.compiled("pager.lifecycle"), count: 2, selected: 0) { callback, index, _ in
            if callback == .didAppear, index == 1 { settled.fulfill() }
        }
        pager?.didAppear(false)
        pager?.commit(1)
        wait(for: [settled], timeout: 5)
        pager?.commit(0)
        weak var released = pager
        pager = nil
        XCTAssertNil(released)
    }
}
