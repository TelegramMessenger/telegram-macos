import XCTest
import InAppSettings
@testable import GroupCallScreenUI

final class PushToTalkCoordinatorTests: XCTestCase {
    private func value(_ key: UInt16) -> PushToTalkValue {
        PushToTalkValue(keyCodes: [key], otherMouse: [], modifierFlags: [], string: "")
    }

    private func ended(_ value: PushToTalkValue, cancelled: Bool = false) -> PushToTalkHold.Change {
        .ended(value, isCancelled: cancelled)
    }

    func testOverlappingHoldsEndOnlyAfterTheLastSourceReleases() {
        let binding = value(0), space = value(49)
        for spaceFirst in [false, true] {
            var coordinator = PushToTalkCoordinator()
            let firstValue = spaceFirst ? space : binding
            let secondValue = spaceFirst ? binding : space
            let firstSource = spaceFirst ? 1 : 0
            let secondSource = spaceFirst ? 0 : 1

            XCTAssertEqual(coordinator.apply(.began, from: firstSource), .began)
            XCTAssertNil(coordinator.apply(.began, from: secondSource), "second source must not restart the hold")
            XCTAssertTrue(coordinator.isActive)
            XCTAssertNil(coordinator.apply(ended(firstValue), from: firstSource))
            XCTAssertTrue(coordinator.isActive)
            XCTAssertEqual(coordinator.apply(ended(secondValue), from: secondSource), ended(secondValue))
            XCTAssertFalse(coordinator.isActive)
        }
    }

    func testReleasingTheLastSourceSchedulesOneStop() {
        let binding = value(0), space = value(49)
        var coordinator = PushToTalkCoordinator()
        var stops: [PushToTalkValue] = []
        var pending: PushToTalkValue?

        func schedule(_ change: PushToTalkHold.Change?) {
            guard case let .ended(value, isCancelled: false) = change else { return }
            pending = value
        }
        func fireDelay() {
            guard let value = pending else { return }
            pending = nil
            stops.append(value)
        }

        schedule(coordinator.apply(.began, from: 0))
        schedule(coordinator.apply(.began, from: 1))
        schedule(coordinator.apply(ended(binding), from: 0))
        fireDelay()
        XCTAssertEqual(stops, [], "the space source is still held")
        XCTAssertNil(pending)
        schedule(coordinator.apply(ended(space), from: 1))
        XCTAssertNotNil(pending)
        fireDelay()
        XCTAssertEqual(stops, [space])
        XCTAssertNil(pending)
        fireDelay()
        XCTAssertEqual(stops, [space])
    }

    func testCancellationOfOneSourceKeepsTheOtherSpeaking() {
        let binding = value(0), space = value(49)
        var coordinator = PushToTalkCoordinator()
        XCTAssertEqual(coordinator.apply(.began, from: 0), .began)
        XCTAssertNil(coordinator.apply(.began, from: 1))
        XCTAssertNil(coordinator.apply(ended(binding, cancelled: true), from: 0))
        XCTAssertTrue(coordinator.isActive)
        XCTAssertEqual(coordinator.apply(ended(space, cancelled: true), from: 1), ended(space, cancelled: true))
        XCTAssertFalse(coordinator.isActive)
    }

    func testDuplicateAndUnknownEventsAreIgnored() {
        let binding = value(0)
        var coordinator = PushToTalkCoordinator()
        XCTAssertNil(coordinator.apply(ended(binding), from: 0))
        XCTAssertEqual(coordinator.apply(.began, from: 0), .began)
        XCTAssertNil(coordinator.apply(.began, from: 0))
        XCTAssertEqual(coordinator.apply(ended(binding), from: 0), ended(binding))
        XCTAssertNil(coordinator.apply(ended(binding), from: 0))
        XCTAssertFalse(coordinator.isActive)
    }

    func testSharedSpaceTogglesOnOnlyTheFirstRelease() {
        for first in [0, 1] {
            var coordinator = PushToTalkCoordinator()
            coordinator.reset(sharesSpace: true)
            XCTAssertFalse(coordinator.shouldToggle(.began, from: 0))
            XCTAssertFalse(coordinator.shouldToggle(.began, from: 1))
            XCTAssertTrue(coordinator.shouldToggle(ended(value(49)), from: first))
            XCTAssertFalse(coordinator.shouldToggle(ended(value(49)), from: 1 - first))
            XCTAssertFalse(coordinator.shouldToggle(.began, from: 1))
            XCTAssertTrue(coordinator.shouldToggle(ended(value(49)), from: 1))
        }
    }

    func testCancelledAndIndependentToggleShortcuts() {
        var coordinator = PushToTalkCoordinator()
        coordinator.reset(sharesSpace: true)
        XCTAssertFalse(coordinator.shouldToggle(.began, from: 0))
        XCTAssertFalse(coordinator.shouldToggle(.began, from: 1))
        XCTAssertFalse(coordinator.shouldToggle(ended(value(49), cancelled: true), from: 0))
        XCTAssertFalse(coordinator.shouldToggle(ended(value(49), cancelled: true), from: 1))
        coordinator.reset()
        XCTAssertFalse(coordinator.shouldToggle(.began, from: 0))
        XCTAssertFalse(coordinator.shouldToggle(.began, from: 1))
        XCTAssertTrue(coordinator.shouldToggle(ended(value(0)), from: 0))
        XCTAssertTrue(coordinator.shouldToggle(ended(value(49)), from: 1))
    }

    func testResetThenReconfigureStartsANewHold() {
        let binding = value(0), space = value(49)
        var coordinator = PushToTalkCoordinator()
        XCTAssertEqual(coordinator.apply(.began, from: 0), .began)
        XCTAssertNil(coordinator.apply(.began, from: 1))
        coordinator.reset()
        XCTAssertFalse(coordinator.isActive)
        XCTAssertNil(coordinator.apply(ended(binding), from: 0))
        XCTAssertNil(coordinator.apply(ended(space), from: 1))
        XCTAssertEqual(coordinator.apply(.began, from: 1), .began)
        XCTAssertNil(coordinator.apply(ended(binding), from: 0))
        XCTAssertEqual(coordinator.apply(ended(space), from: 1), ended(space))
        XCTAssertFalse(coordinator.isActive)
    }
}
