import SwiftSignalKit
import XCTest
@testable import CallsUI

final class DesktopCaptureGateTests: XCTestCase {
    private final class Recorder {
        var events: [String] = []
    }

    private func spin(_ seconds: Double) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    func testCaptureStartsOnlyAfterTheDelayWhileThePlayableTileIsInAVisibleWindow() {
        let recorder = Recorder()
        let window = ValuePromise<Bool>(true, ignoreRepeated: true)
        let gate = DesktopCaptureGate(window: window.get(), startDelay: 0.05, start: { recorder.events.append("start") }, stop: { recorder.events.append("stop") })
        gate.setPlayable(true)
        XCTAssertEqual(recorder.events, [])
        spin(0.2)
        XCTAssertEqual(recorder.events, ["start"])
        withExtendedLifetime(gate) {}
    }

    func testLeavingTheViewportBeforeTheDelayEndsCancelsTheStart() {
        let recorder = Recorder()
        let window = ValuePromise<Bool>(true, ignoreRepeated: true)
        let gate = DesktopCaptureGate(window: window.get(), startDelay: 0.05, start: { recorder.events.append("start") }, stop: { recorder.events.append("stop") })
        gate.setPlayable(true)
        gate.setPlayable(false)
        spin(0.2)
        XCTAssertEqual(recorder.events, ["stop"])
        withExtendedLifetime(gate) {}
    }

    func testAHiddenWindowStopsCaptureAndShowingItRestartsIt() {
        let recorder = Recorder()
        let window = ValuePromise<Bool>(true, ignoreRepeated: true)
        let gate = DesktopCaptureGate(window: window.get(), startDelay: 0, start: { recorder.events.append("start") }, stop: { recorder.events.append("stop") })
        gate.setPlayable(true)
        XCTAssertEqual(recorder.events, ["start"])
        window.set(false)
        XCTAssertEqual(recorder.events, ["start", "stop"])
        window.set(true)
        XCTAssertEqual(recorder.events, ["start", "stop", "start"])
        withExtendedLifetime(gate) {}
    }

    func testNothingStartsWhileTheWindowIsHiddenAndReleasingTheGateStops() {
        let recorder = Recorder()
        let window = ValuePromise<Bool>(false, ignoreRepeated: true)
        var gate: DesktopCaptureGate? = DesktopCaptureGate(window: window.get(), startDelay: 0, start: { recorder.events.append("start") }, stop: { recorder.events.append("stop") })
        gate?.setPlayable(true)
        XCTAssertEqual(recorder.events, [])
        window.set(true)
        XCTAssertEqual(recorder.events, ["start"])
        gate = nil
        XCTAssertEqual(recorder.events, ["start", "stop"])
    }
}
