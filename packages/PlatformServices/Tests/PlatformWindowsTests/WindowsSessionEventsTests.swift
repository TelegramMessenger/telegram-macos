import Dispatch
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsSessionEventsTests: XCTestCase {
    private let bus = FakeSessionBus()
    private var received: [PlatformWorkspaceEvent] = []
    private var observations: [PlatformObservation] = []
    private let lockEvents = [PlatformWorkspaceEvent.screenDidLock, .screenDidUnlock]
    private lazy var events = WindowsSessionEvents(bus: bus, deliver: { $0() })

    override func setUp() {
        observations = PlatformWorkspaceEvent.allCases.filter { !lockEvents.contains($0) }.map { event in
            events.observe(event) { [weak self] in self?.received.append(event) }
        }
    }

    func testTheScreenLockIsReportedBesideTheSession() {
        observations += lockEvents.map { event in events.observe(event) { [weak self] in self?.received.append(event) } }
        send(.sessionLocked(true), .sessionLocked(true), .sessionConnected(false), .sessionLocked(false), .sessionConnected(true))
        XCTAssertEqual(received, [.screenDidLock, .sessionDidResignActive, .screenDidUnlock, .sessionDidBecomeActive])
        received = []
        send(.sessionConnected(false), .sessionLocked(true), .sessionConnected(true), .notificationLost, .sessionLocked(false))
        XCTAssertEqual(received, [.sessionDidResignActive, .screenDidLock])
    }

    func testWin32MessageDecodingMatchesPowerAndSessionConstants() {
        XCTAssertEqual(WindowsSessionSignal.powerBroadcast(wParam: 0x0004), .suspend)
        XCTAssertEqual(WindowsSessionSignal.powerBroadcast(wParam: 0x0007), .resume)
        XCTAssertEqual(WindowsSessionSignal.powerBroadcast(wParam: 0x0012), .resume)
        XCTAssertEqual(WindowsSessionSignal.powerBroadcast(wParam: 0x8013, displayPowerState: 0), .displayPower(on: false))
        XCTAssertEqual(WindowsSessionSignal.powerBroadcast(wParam: 0x8013, displayPowerState: 1), .displayPower(on: true))
        XCTAssertEqual(WindowsSessionSignal.powerBroadcast(wParam: 0x8013, displayPowerState: 2), .displayPower(on: true))
        XCTAssertNil(WindowsSessionSignal.powerBroadcast(wParam: 0x8013, displayPowerState: nil))
        XCTAssertNil(WindowsSessionSignal.powerBroadcast(wParam: 0x8013, displayPowerState: 3))
        XCTAssertNil(WindowsSessionSignal.powerBroadcast(wParam: 0x000A))

        XCTAssertEqual(WindowsSessionSignal.sessionChange(wParam: 0x1), .sessionConnected(true))
        XCTAssertEqual(WindowsSessionSignal.sessionChange(wParam: 0x2), .sessionConnected(false))
        XCTAssertEqual(WindowsSessionSignal.sessionChange(wParam: 0x3), .sessionConnected(true))
        XCTAssertEqual(WindowsSessionSignal.sessionChange(wParam: 0x4), .sessionConnected(false))
        XCTAssertEqual(WindowsSessionSignal.sessionChange(wParam: 0x7), .sessionLocked(true))
        XCTAssertEqual(WindowsSessionSignal.sessionChange(wParam: 0x8), .sessionLocked(false))
        XCTAssertNil(WindowsSessionSignal.sessionChange(wParam: 0x5))
    }

    func testEachTransitionIsReportedOnceIncludingPairedResumeEvents() {
        send(.resume, .sessionConnected(true), .sessionLocked(false), .displayPower(on: true))
        XCTAssertEqual(received, [])
        send(.suspend, .suspend, .resume, .resume)
        XCTAssertEqual(received, [.willSleep, .didWake])
        send(.displayPower(on: false), .displayPower(on: false), .displayPower(on: true), .displayPower(on: true))
        XCTAssertEqual(received, [.willSleep, .didWake, .screensDidSleep, .screensDidWake])
    }

    func testSessionBecomesAvailableOnlyWhenConnectedAndUnlocked() {
        send(.sessionLocked(true), .sessionConnected(false), .sessionLocked(false))
        XCTAssertEqual(received, [.sessionDidResignActive])
        XCTAssertFalse(events.isSessionAvailable)
        send(.sessionLocked(true), .sessionConnected(true))
        XCTAssertEqual(received, [.sessionDidResignActive])
        send(.sessionLocked(false))
        XCTAssertEqual(received, [.sessionDidResignActive, .sessionDidBecomeActive])
        XCTAssertTrue(events.isSessionAvailable)
    }

    func testLockDuringSleepOutlivesWake() {
        send(.suspend, .sessionLocked(true), .displayPower(on: false), .resume)
        XCTAssertEqual(received, [.willSleep, .sessionDidResignActive, .screensDidSleep, .didWake])
        send(.displayPower(on: true), .sessionLocked(false))
        XCTAssertEqual(received.suffix(2), [.screensDidWake, .sessionDidBecomeActive])
    }

    func testNotificationLossWakesSleepAndDisplaysWithoutUnlockingSession() {
        send(.suspend, .displayPower(on: false), .sessionLocked(true), .notificationLost)
        XCTAssertEqual(received, [.willSleep, .screensDidSleep, .sessionDidResignActive, .didWake, .screensDidWake])
        XCTAssertFalse(events.isSessionAvailable)
        send(.sessionLocked(false))
        XCTAssertEqual(received.count, 5)
        XCTAssertFalse(events.isSessionAvailable)
        send(.sessionLocked(true), .sessionLocked(false))
        XCTAssertEqual(received.last, .sessionDidBecomeActive)
        XCTAssertTrue(events.isSessionAvailable)
    }

    func testBusLearnsWhenHandlersHaveRun() {
        var queue: [() -> Void] = []
        var events: WindowsSessionEvents? = WindowsSessionEvents(bus: bus, deliver: { queue.append($0) })
        observations = []
        var calls: [String] = []
        let observation = events?.observe(.willSleep) { calls.append("handler") }
        bus.emit(.suspend) { calls.append("handled") }
        XCTAssertEqual(calls, ["handled"])
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["handled", "handler", "handled"])
        (queue, calls) = ([], [])
        bus.emit(.suspend) { calls.append("handled") }
        XCTAssertEqual(calls, ["handled", "handled"])
        send(.resume)
        calls = []
        bus.emit(.suspend) { calls.append("handled") }
        events = nil
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["handled", "handled"])
        withExtendedLifetime(observation) {}
    }

    func testEventsArriveOnMainQueueInOrder() {
        let events = WindowsSessionEvents(bus: bus)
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
            for index in 0..<200 {
                bus.emit(index % 2 == 0 ? .suspend : .resume)
            }
        }
        wait(for: [finished], timeout: 30)
        XCTAssertEqual(calls, (0..<200).map { $0 % 2 == 0 ? .willSleep : .didWake })
        withExtendedLifetime(kept) {}
    }

    func testCancelledAndMutatedObservationsAreRespected() {
        var queue: [() -> Void] = []
        let events = WindowsSessionEvents(bus: bus, deliver: { queue.append($0) })
        observations = []
        var calls: [String] = []
        var second: PlatformObservation?
        var added: PlatformObservation?
        let first = events.observe(.willSleep) {
            calls.append("first")
            second?.cancel()
            added = events.observe(.willSleep) { calls.append("added") }
        }
        second = events.observe(.willSleep) { calls.append("second") }
        send(.suspend)
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["first"])
        queue = []
        send(.resume)
        send(.suspend)
        first.cancel()
        queue.forEach { $0() }
        XCTAssertEqual(calls, ["first", "added"])
        withExtendedLifetime((first, second, added)) {}
    }

    func testProviderOwnsItsBusUntilTeardown() {
        weak var source: FakeSessionBus?
        var owner: WindowsSessionEvents?
        do {
            let bus = FakeSessionBus()
            source = bus
            owner = WindowsSessionEvents(bus: bus, deliver: { $0() })
        }
        var calls = 0
        let observation = owner?.observe(.willSleep) { calls += 1 }
        withExtendedLifetime(owner) { source?.emit(.suspend) }
        XCTAssertEqual(calls, 1)
        owner = nil
        XCTAssertNil(source)
        withExtendedLifetime(observation) {}
    }

    private func send(_ signals: WindowsSessionSignal...) {
        signals.forEach { bus.emit($0) }
    }
}

private final class FakeSessionBus: WindowsSessionBus {
    private let lock = NSLock()
    private var handlers: [UInt64: (WindowsSessionSignal, @escaping () -> Void) -> Void] = [:]
    private var nextID: UInt64 = 0

    func observe(_ handler: @escaping (WindowsSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation {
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

    func emit(_ signal: WindowsSessionSignal, handled: @escaping () -> Void = {}) {
        let current = lock.withLock { Array(handlers.values) }
        current.forEach { $0(signal, handled) }
    }
}
