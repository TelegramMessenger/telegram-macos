import Dispatch
import Foundation
import PlatformServices
import XCTest

final class DesktopSessionEventStreamTests: XCTestCase {
    private let bus = FakeChangeBus()
    private var received: [PlatformWorkspaceEvent] = []
    private var observations: [PlatformObservation] = []
    private let lockEvents = [PlatformWorkspaceEvent.screenDidLock, .screenDidUnlock]
    private lazy var events = DesktopSessionEventStream(bus: bus, observe: bus.observe, translate: { $0 }, deliver: { $0() })

    override func setUp() {
        observations = PlatformWorkspaceEvent.allCases.filter { !lockEvents.contains($0) }.map { event in
            events.observe(event) { [weak self] in self?.received.append(event) }
        }
    }

    func testTransitionsAndAvailabilityAndLockOutlivingWake() {
        observations += lockEvents.map { event in events.observe(event) { [weak self] in self?.received.append(event) } }
        send(.sleeping(false), .active(true), .locked(false), .screenSaver(false))
        XCTAssertEqual(received, [])
        send(.sleeping(true), .sleeping(true), .sleeping(false), .sleeping(false))
        send(.displaysAsleep(true), .displaysAsleep(true), .displaysAsleep(false), .displaysAsleep(false))
        XCTAssertEqual(received, [.willSleep, .didWake, .screensDidSleep, .screensDidWake])

        received = []
        send(.locked(true), .screenSaver(true), .active(false), .locked(false), .screenSaver(false), .active(true))
        XCTAssertEqual(received, [.screenDidLock, .sessionDidResignActive, .screenDidUnlock, .sessionDidBecomeActive])
        XCTAssertTrue(events.isSessionAvailable)

        received = []
        send(.sleeping(true), .locked(true), .displaysAsleep(true), .sleeping(false))
        XCTAssertEqual(received, [.willSleep, .screenDidLock, .sessionDidResignActive, .screensDidSleep, .didWake])
        XCTAssertFalse(events.isSessionAvailable)
        send(.displaysAsleep(false), .locked(false))
        XCTAssertEqual(received.suffix(3), [.screensDidWake, .screenDidUnlock, .sessionDidBecomeActive])
        XCTAssertTrue(events.isSessionAvailable)
    }

    func testTheScreenLockIsUnknownUntilAServiceReportsItAndThenFollowsTheEvents() {
        observations += lockEvents.map { event in events.observe(event) { [weak self] in self?.received.append(event) } }
        send(.sleeping(true), .active(false), .displaysAsleep(true), .loginServiceLost, .notificationLost, .sleeping(false), .active(true))
        XCTAssertNil(events.isScreenLocked)
        let changes: [DesktopSessionChange] = [.locked(false), .locked(true), .screenSaver(true), .locked(false), .active(false), .screenSaver(false), .screenSaver(true), .loginServiceLost,
                                               .screenSaver(false), .active(true), .locked(true), .loginServiceLost, .locked(false), .locked(true), .notificationLost, .screenSaver(true), .screenSaver(false)]
        var values: [Bool?] = []
        for change in changes {
            send(change)
            values.append(events.isScreenLocked)
            XCTAssertEqual(events.isScreenLocked, received.last(where: lockEvents.contains) == .screenDidLock)
        }
        XCTAssertEqual(values, [false, true, true, true, true, false, true, true, false, false, true, true, true, true, true, true, false])
    }

    func testServiceLossKeepsLockUntilConfirmedUnlockOrScreenSaverEnds() {
        send(.sleeping(true), .locked(true), .loginServiceLost)
        XCTAssertEqual(received, [.willSleep, .sessionDidResignActive, .didWake])
        send(.sleeping(false), .active(true), .locked(false))
        XCTAssertEqual(received.count, 3)
        XCTAssertFalse(events.isSessionAvailable)
        send(.locked(true), .locked(false))
        XCTAssertEqual(received.last, .sessionDidBecomeActive)

        received = []
        send(.screenSaver(true), .locked(true), .loginServiceLost, .locked(false))
        XCTAssertEqual(received, [.sessionDidResignActive])
        send(.screenSaver(false))
        XCTAssertEqual(received, [.sessionDidResignActive, .sessionDidBecomeActive])

        received = []
        send(.active(false), .loginServiceLost, .locked(false))
        XCTAssertEqual(received, [.sessionDidResignActive])
        send(.active(true))
        XCTAssertEqual(received, [.sessionDidResignActive, .sessionDidBecomeActive])

        received = []
        send(.sleeping(true), .displaysAsleep(true), .locked(true), .notificationLost, .locked(false))
        XCTAssertEqual(received, [.willSleep, .screensDidSleep, .sessionDidResignActive, .didWake, .screensDidWake])
        XCTAssertFalse(events.isSessionAvailable)
        send(.locked(true), .locked(false))
        XCTAssertEqual(received.last, .sessionDidBecomeActive)
    }

    func testBusLearnsWhenHandlersHaveRunAndDeallocatedStreamStillCompletesHandled() {
        var queue: [() -> Void] = []
        var stream: DesktopSessionEventStream<DesktopSessionChange>? = DesktopSessionEventStream(bus: bus, observe: bus.observe, translate: { $0 }, deliver: { queue.append($0) })
        observations = []
        var calls: [String] = []
        let observation = stream?.observe(.willSleep) { calls.append("handler") }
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
        stream = nil
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["handled", "handled"])
        withExtendedLifetime(observation) {}
    }

    func testEventsArriveOnMainQueueInOrder() {
        let stream = DesktopSessionEventStream(bus: bus, observe: bus.observe, translate: { $0 })
        let finished = expectation(description: "events")
        var calls: [PlatformWorkspaceEvent] = []
        let kept = [PlatformWorkspaceEvent.willSleep, .didWake].map { event in
            stream.observe(event) {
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

    func testCancelledAndMutatedObservationsAreRespected() {
        var queue: [() -> Void] = []
        let stream = DesktopSessionEventStream(bus: bus, observe: bus.observe, translate: { $0 }, deliver: { queue.append($0) })
        observations = []
        var calls: [String] = []
        var second: PlatformObservation?
        var added: PlatformObservation?
        let first = stream.observe(.willSleep) {
            calls.append("first")
            second?.cancel()
            added = stream.observe(.willSleep) { calls.append("added") }
        }
        second = stream.observe(.willSleep) { calls.append("second") }
        send(.sleeping(true))
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["first"])
        queue = []
        send(.sleeping(false))
        send(.sleeping(true))
        let late = stream.observe(.willSleep) { calls.append("late") }
        first.cancel()
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["first", "added"])
        withExtendedLifetime((first, second, added, late)) {}
    }

    func testStreamOwnsBusAndStopsListeningOnTeardown() {
        weak var source: FakeChangeBus?
        var owner: DesktopSessionEventStream<DesktopSessionChange>?
        do {
            let localBus = FakeChangeBus()
            source = localBus
            owner = DesktopSessionEventStream(bus: localBus, observe: localBus.observe, translate: { $0 }, deliver: { $0() })
        }
        XCTAssertEqual(source?.handlerCount, 1)
        var calls = 0
        let observation = owner?.observe(.willSleep) { calls += 1 }
        withExtendedLifetime(owner) { source?.emit(.sleeping(true)) }
        XCTAssertEqual(calls, 1)
        owner = nil
        XCTAssertNil(source)
        withExtendedLifetime(observation) {}
    }

    private func send(_ changes: DesktopSessionChange...) {
        changes.forEach { bus.emit($0) }
    }
}

private final class FakeChangeBus {
    private let lock = NSLock()
    private var handlers: [UInt64: (DesktopSessionChange, @escaping () -> Void) -> Void] = [:]
    private var nextID: UInt64 = 0

    var handlerCount: Int { lock.withLock { handlers.count } }

    func observe(_ handler: @escaping (DesktopSessionChange, @escaping () -> Void) -> Void) -> PlatformObservation {
        let id: UInt64 = lock.withLock {
            nextID += 1
            handlers[nextID] = handler
            return nextID
        }
        return PlatformBlockObservation { [weak self] in
            guard let self else { return }
            _ = self.lock.withLock { self.handlers.removeValue(forKey: id) }
        }
    }

    func emit(_ change: DesktopSessionChange, handled: @escaping () -> Void = {}) {
        let current = lock.withLock { handlers.sorted { $0.key < $1.key }.map(\.value) }
        current.forEach { $0(change, handled) }
    }
}
