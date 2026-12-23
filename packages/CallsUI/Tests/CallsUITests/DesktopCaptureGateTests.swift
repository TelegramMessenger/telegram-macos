import SwiftSignalKit
import XCTest
@testable import CallsUI

final class DesktopCaptureGateTests: XCTestCase {
    private var events: [String] = []
    private let window = ValuePromise<Bool>(true, ignoreRepeated: true)

    private func makeGate(delay: Double = 0) -> DesktopCaptureGate {
        DesktopCaptureGate(window: window.get(), startDelay: delay, start: { self.events.append("start") }, stop: { self.events.append("stop") })
    }

    private func spin(_ seconds: Double) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    func testCaptureStartsOnlyAfterTheDelayWhileThePlayableTileIsInAVisibleWindow() {
        let gate = makeGate(delay: 0.05)
        gate.setPlayable(true)
        XCTAssertEqual(events, [])
        spin(0.2)
        XCTAssertEqual(events, ["start"])
        withExtendedLifetime(gate) {}
    }

    func testLeavingTheViewportBeforeTheDelayEndsCancelsTheStart() {
        let gate = makeGate(delay: 0.05)
        gate.setPlayable(true)
        gate.setPlayable(false)
        spin(0.2)
        XCTAssertEqual(events, ["stop"])
        withExtendedLifetime(gate) {}
    }

    func testAHiddenWindowStopsCaptureAndShowingItRestartsIt() {
        let gate = makeGate()
        gate.setPlayable(true)
        XCTAssertEqual(events, ["start"])
        window.set(false)
        XCTAssertEqual(events, ["start", "stop"])
        window.set(true)
        XCTAssertEqual(events, ["start", "stop", "start"])
        withExtendedLifetime(gate) {}
    }

    func testNothingStartsWhileTheWindowIsHiddenAndReleasingTheGateStops() {
        window.set(false)
        var gate: DesktopCaptureGate? = makeGate()
        gate?.setPlayable(true)
        XCTAssertEqual(events, [])
        window.set(true)
        XCTAssertEqual(events, ["start"])
        gate = nil
        XCTAssertEqual(events, ["start", "stop"])
    }
}
