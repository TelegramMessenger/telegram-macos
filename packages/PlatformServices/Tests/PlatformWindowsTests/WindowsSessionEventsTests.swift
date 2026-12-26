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

private final class FakeSessionBus: WindowsSessionBus {
    private let listeners = Listeners<(WindowsSessionSignal, @escaping () -> Void) -> Void>()
    func observe(_ handler: @escaping (WindowsSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation { listeners.add(handler) }
    func emit(_ signal: WindowsSessionSignal, handled: @escaping () -> Void = {}) { listeners.all.forEach { $0(signal, handled) } }
}
