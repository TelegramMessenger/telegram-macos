import Dispatch
import Foundation
import PlatformServices
import PlatformTestSupport
import PlatformWindows
import XCTest

final class WindowsSessionEventsTests: XCTestCase {
    private let bus = FakeSessionBus()
    private var received: [PlatformWorkspaceEvent] = []
    private var observations: [PlatformObservation] = []
    private lazy var events = WindowsSessionEvents(bus: bus, deliver: { $0() })

    override func setUp() {
        observations = PlatformWorkspaceEvent.allCases.map { event in
            events.observe(event) { [weak self] in self?.received.append(event) }
        }
    }

    func testWindowsSessionSignalsAndNotificationLossMapThroughBus() {
        XCTAssertNil(events.isScreenLocked)
        send(.suspend, .displayPower(on: false), .sessionLocked(true), .sessionConnected(false), .notificationLost)
        XCTAssertEqual(received, [.willSleep, .screensDidSleep, .screenDidLock, .sessionDidResignActive, .didWake, .screensDidWake])
        XCTAssertFalse(events.isSessionAvailable)
        send(.sessionConnected(true), .sessionLocked(false))
        XCTAssertFalse(events.isSessionAvailable)
        XCTAssertEqual(events.isScreenLocked, true)
        send(.sessionLocked(true), .sessionLocked(false))
        XCTAssertEqual(events.isScreenLocked, false)
        XCTAssertEqual(received.suffix(2), [.screenDidUnlock, .sessionDidBecomeActive])
        XCTAssertTrue(events.isSessionAvailable)
    }

    private func send(_ signals: WindowsSessionSignal...) {
        signals.forEach { bus.emit($0) }
    }
}

final class FakeSessionBus: WindowsSessionBus {
    private let listeners = Listeners<(WindowsSessionSignal, @escaping () -> Void) -> Void>()
    func observe(_ handler: @escaping (WindowsSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation { listeners.add(handler) }
    func emit(_ signal: WindowsSessionSignal, handled: @escaping () -> Void = {}) { listeners.all.forEach { $0(signal, handled) } }
}
