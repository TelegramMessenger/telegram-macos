import Foundation
import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class DesktopSessionEventsTests: XCTestCase {
    private let bus = FakeSessionBus()
    private var received: [PlatformWorkspaceEvent] = []
    private var observations: [PlatformObservation] = []
    private lazy var events = DesktopSessionEvents(bus: bus, deliver: { $0() })

    override func setUp() {
        observations = PlatformWorkspaceEvent.allCases.map { event in
            events.observe(event) { [weak self] in self?.received.append(event) }
        }
    }

    func testScreenSaverAndLostServicesMapThroughDesktopSessionBus() {
        send(.active(false), .screenSaver(true), .active(true), .screenSaverServiceLost)
        XCTAssertEqual(received, [.sessionDidResignActive, .screenDidLock, .screenDidUnlock, .sessionDidBecomeActive])

        received = []
        send(.locked(true), .screenSaver(true), .displaysAsleep(true), .displayServiceLost, .displayServiceLost)
        XCTAssertEqual(received, [.screenDidLock, .sessionDidResignActive, .screensDidSleep, .screensDidWake])
        send(.screenSaverServiceLost, .locked(false))
        XCTAssertEqual(received.suffix(2), [.screenDidUnlock, .sessionDidBecomeActive])
    }

    func testStartInLockedSessionAndLoginServiceLoss() {
        let standalone = DesktopSessionEvents(bus: bus, deliver: { $0() })
        XCTAssertTrue(standalone.isSessionAvailable)
        send(.sleeping(true), .locked(true), .loginServiceLost, .locked(false))
        XCTAssertFalse(standalone.isSessionAvailable)
        send(.locked(true), .locked(false))
        XCTAssertTrue(standalone.isSessionAvailable)
    }

    private func send(_ signals: DesktopSessionSignal...) {
        signals.forEach { bus.emit($0) }
    }
}

final class FakeSessionBus: DesktopSessionBus {
    private let listeners = Listeners<(DesktopSessionSignal, @escaping () -> Void) -> Void>()
    func emit(_ signal: DesktopSessionSignal, handled: @escaping () -> Void = {}) { listeners.all.forEach { $0(signal, handled) } }
    func observe(_ handler: @escaping (DesktopSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation { listeners.add(handler) }
}
