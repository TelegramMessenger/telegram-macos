import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class DesktopSessionEventsTests: XCTestCase {
    private let bus = FakeSessionBus()
    private var received: [PlatformWorkspaceEvent] = []
    private var observations: [PlatformObservation] = []
    private let lockEvents = [PlatformWorkspaceEvent.screenDidLock, .screenDidUnlock]
    private lazy var events = DesktopSessionEvents(bus: bus, deliver: { $0() })

    override func setUp() {
        observations = PlatformWorkspaceEvent.allCases.filter { !lockEvents.contains($0) }.map { event in
            events.observe(event) { [weak self] in self?.received.append(event) }
        }
    }

    func testTheScreenLockIsReportedBesideTheSession() {
        observations += lockEvents.map { event in events.observe(event) { [weak self] in self?.received.append(event) } }
        send(.locked(true), .screenSaver(true), .active(false), .locked(false), .screenSaver(false), .active(true))
        XCTAssertEqual(received, [.screenDidLock, .sessionDidResignActive, .screenDidUnlock, .sessionDidBecomeActive])
        received = []
        send(.active(false), .screenSaver(true), .active(true), .screenSaverServiceLost)
        XCTAssertEqual(received, [.sessionDidResignActive, .screenDidLock, .screenDidUnlock, .sessionDidBecomeActive])
    }

    func testEachChangeIsReportedOnce() {
        send(.sleeping(false), .active(true), .locked(false), .screenSaver(false))
        XCTAssertEqual(received, [])
        send(.sleeping(true), .sleeping(true), .sleeping(false), .sleeping(false))
        XCTAssertEqual(received, [.willSleep, .didWake])
        send(.displaysAsleep(true), .displaysAsleep(true), .displaysAsleep(false), .displaysAsleep(false))
        XCTAssertEqual(received, [.willSleep, .didWake, .screensDidSleep, .screensDidWake])
    }

    func testTheSessionReturnsOnlyWhenActiveAndUnlocked() {
        send(.locked(true), .active(false), .locked(false))
        XCTAssertEqual(received, [.sessionDidResignActive])
        send(.locked(true), .active(true))
        XCTAssertEqual(received, [.sessionDidResignActive])
        send(.locked(false))
        XCTAssertEqual(received, [.sessionDidResignActive, .sessionDidBecomeActive])
    }

    func testTheScreenSaverLocksTheSessionAndLeavesTheDisplaysAwake() {
        send(.screenSaver(true), .locked(true), .screenSaver(false))
        XCTAssertEqual(received, [.sessionDidResignActive])
        send(.locked(false))
        XCTAssertEqual(received, [.sessionDidResignActive, .sessionDidBecomeActive])
    }

    func testALockDuringSleepOutlivesTheWake() {
        send(.sleeping(true), .locked(true), .displaysAsleep(true), .sleeping(false))
        XCTAssertEqual(received, [.willSleep, .sessionDidResignActive, .screensDidSleep, .didWake])
        send(.displaysAsleep(false), .locked(false))
        XCTAssertEqual(received.suffix(2), [.screensDidWake, .sessionDidBecomeActive])
    }

    func testAStartInALockedSessionIsVisibleWithoutAnObserver() {
        let events = DesktopSessionEvents(bus: bus, deliver: { $0() })
        XCTAssertTrue(events.isSessionAvailable)
        send(.active(true), .locked(true))
        XCTAssertFalse(events.isSessionAvailable)
        send(.locked(false))
        XCTAssertTrue(events.isSessionAvailable)
    }

    func testARestartedLoginServiceDoesNotUnlock() {
        send(.sleeping(true), .locked(true), .loginServiceLost)
        XCTAssertEqual(received, [.willSleep, .sessionDidResignActive, .didWake])
        send(.sleeping(false), .active(true), .locked(false))
        XCTAssertEqual(received.count, 3)
        XCTAssertFalse(events.isSessionAvailable)
        send(.locked(true), .locked(false))
        XCTAssertEqual(received.last, .sessionDidBecomeActive)
    }

    func testTheScreenSaverEndsALockThatTheLoginServiceForgot() {
        send(.screenSaver(true), .locked(true), .loginServiceLost, .locked(false))
        XCTAssertEqual(received, [.sessionDidResignActive])
        send(.screenSaver(false))
        XCTAssertEqual(received, [.sessionDidResignActive, .sessionDidBecomeActive])
    }

    func testALostLoginServiceKeepsAnInactiveSession() {
        send(.active(false), .loginServiceLost, .locked(false))
        XCTAssertEqual(received, [.sessionDidResignActive])
        send(.active(true))
        XCTAssertEqual(received, [.sessionDidResignActive, .sessionDidBecomeActive])
    }

    func testOtherLostServicesEndOnlyTheirOwnState() {
        send(.locked(true), .screenSaver(true), .displaysAsleep(true), .displayServiceLost, .displayServiceLost)
        XCTAssertEqual(received, [.sessionDidResignActive, .screensDidSleep, .screensDidWake])
        send(.locked(false))
        XCTAssertEqual(received.count, 3)
        send(.screenSaverServiceLost)
        XCTAssertEqual(received.last, .sessionDidBecomeActive)
    }

    func testTheBusLearnsWhenHandlersHaveRun() {
        var queue: [() -> Void] = []
        var events: DesktopSessionEvents? = DesktopSessionEvents(bus: bus, deliver: { queue.append($0) })
        observations = []
        var calls: [String] = []
        let observation = events?.observe(.willSleep) { calls.append("handler") }
        bus.emit(.sleeping(true)) { calls.append("handled") }
        XCTAssertEqual(calls, ["handled"])
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["handled", "handler", "handled"])
        (queue, calls) = ([], [])
        bus.emit(.sleeping(true)) { calls.append("handled") }
        XCTAssertEqual(calls, ["handled", "handled"])
        send(.sleeping(false))
        calls = []
        bus.emit(.sleeping(true)) { calls.append("handled") }
        events = nil
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["handled", "handled"])
        withExtendedLifetime(observation) {}
    }

    func testEventsArriveOnTheMainQueueInOrder() {
        let events = DesktopSessionEvents(bus: bus)
        let finished = expectation(description: "events")
        var calls: [PlatformWorkspaceEvent] = []
        let kept = [PlatformWorkspaceEvent.willSleep, .didWake].map { event in
            events.observe(event) {
                XCTAssertTrue(Thread.isMainThread)
                calls.append(event)
                if calls.count == 200 { finished.fulfill() }
            }
        }
        observations = []
        DispatchQueue.global().async { [bus] in
            for index in 0..<200 { bus.emit(.sleeping(index % 2 == 0)) }
        }
        wait(for: [finished], timeout: 30)
        XCTAssertEqual(calls, (0..<200).map { $0 % 2 == 0 ? .willSleep : .didWake })
        withExtendedLifetime(kept) {}
    }

    func testACancelledObservationIsNotCalled() {
        observations[0].cancel()
        send(.sleeping(true), .sleeping(false))
        XCTAssertEqual(received, [.didWake])
        observations = []
        send(.sleeping(true), .sleeping(false))
        XCTAssertEqual(received, [.didWake])
    }

    func testCancellingBeforeDeliveryDropsTheEvent() {
        var queue: [() -> Void] = []
        let events = DesktopSessionEvents(bus: bus, deliver: { queue.append($0) })
        var calls: [String] = []
        let first = events.observe(.willSleep) { calls.append("first") }
        let second = events.observe(.willSleep) { calls.append("second") }
        send(.sleeping(true))
        let late = events.observe(.willSleep) { calls.append("late") }
        first.cancel()
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["second"])
        withExtendedLifetime((second, late)) {}
    }

    func testAHandlerMayChangeObservations() {
        var calls: [String] = []
        var second: PlatformObservation?
        var added: PlatformObservation?
        let first = events.observe(.willSleep) { [events] in
            calls.append("first")
            second?.cancel()
            added = events.observe(.didWake) { calls.append("added") }
        }
        second = events.observe(.willSleep) { calls.append("second") }
        send(.sleeping(true), .sleeping(false))
        XCTAssertEqual(calls, ["first", "added"])
        withExtendedLifetime((first, added)) {}
    }

    func testTeardownStopsListening() {
        var owner: DesktopSessionEvents? = DesktopSessionEvents(bus: bus, deliver: { $0() })
        XCTAssertNotNil(owner)
        XCTAssertEqual(bus.handlers.count, 2)
        owner = nil
        XCTAssertEqual(bus.handlers.count, 1)
    }

    func testProviderOwnsItsBusUntilTeardown() {
        weak var source: FakeSessionBus?
        var owner: DesktopSessionEvents?
        do {
            let bus = FakeSessionBus()
            source = bus
            owner = DesktopSessionEvents(bus: bus, deliver: { $0() })
        }
        var calls = 0
        let observation = owner?.observe(.willSleep) { calls += 1 }
        withExtendedLifetime(owner) { source?.emit(.sleeping(true)) }
        XCTAssertEqual(calls, 1)
        owner = nil
        XCTAssertNil(source)
        withExtendedLifetime(observation) {}
    }

    private func send(_ signals: DesktopSessionSignal...) {
        signals.forEach { bus.emit($0) }
    }
}

private final class FakeSessionBus: DesktopSessionBus {
    typealias Handler = (DesktopSessionSignal, @escaping () -> Void) -> Void

    private final class Observation: PlatformObservation {
        private let onCancel: () -> Void
        init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
        func cancel() { onCancel() }
    }

    var handlers: [Int: Handler] = [:]
    private var lastID = 0

    func emit(_ signal: DesktopSessionSignal, handled: @escaping () -> Void = {}) {
        handlers.sorted { $0.key < $1.key }.forEach { $0.value(signal, handled) }
    }

    func observe(_ handler: @escaping Handler) -> PlatformObservation {
        lastID += 1
        let id = lastID
        handlers[id] = handler
        return Observation { [weak self] in self?.handlers[id] = nil }
    }
}
