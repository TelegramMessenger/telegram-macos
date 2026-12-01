import XCTest
@testable import HarnessCore

final class DesktopPointerGateTests: XCTestCase {
    func testWatchingNeverReachesTheMachine() {
        var gate = DesktopPointerGate()
        XCTAssertNil(gate.mouseEntered())
        XCTAssertFalse(gate.passesEvents)
        XCTAssertNil(gate.mouseExited())
        XCTAssertFalse(gate.forwarded)
    }

    func testTakingOverInsideEntersAndHandingBackExits() {
        var gate = DesktopPointerGate()
        XCTAssertNil(gate.mouseEntered())
        XCTAssertEqual(gate.setControlling(true), .enter)
        XCTAssertTrue(gate.passesEvents)
        XCTAssertEqual(gate.setControlling(false), .exit)
        XCTAssertFalse(gate.forwarded)
    }

    func testLeavingTheViewWhileControllingExits() {
        var gate = DesktopPointerGate()
        XCTAssertNil(gate.setControlling(true))
        XCTAssertEqual(gate.mouseEntered(), .enter)
        XCTAssertEqual(gate.mouseExited(), .exit)
        XCTAssertNil(gate.mouseExited())
    }

    func testDetachClosesAnOpenEnter() {
        var gate = DesktopPointerGate()
        _ = gate.setControlling(true)
        XCTAssertEqual(gate.mouseEntered(), .enter)
        XCTAssertEqual(gate.detach(), .exit)
        XCTAssertFalse(gate.controlling)
        XCTAssertNil(gate.detach())
    }

    func testEntersAndExitsStayBalancedForAnySequence() {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> UInt64 {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return seed
        }
        for _ in 0..<200 {
            var gate = DesktopPointerGate()
            var open = 0
            for _ in 0..<60 {
                let forward: DesktopPointerGate.Forward?
                switch next() % 5 {
                case 0: forward = gate.mouseEntered()
                case 1: forward = gate.mouseExited()
                case 2: forward = gate.setControlling(true)
                case 3: forward = gate.setControlling(false)
                default: forward = gate.detach()
                }
                if forward == .enter { open += 1 }
                if forward == .exit { open -= 1 }
                XCTAssertTrue(open == 0 || open == 1)
                XCTAssertEqual(open == 1, gate.forwarded)
                XCTAssertEqual(gate.forwarded, gate.inside && gate.controlling)
            }
            _ = gate.detach()
            XCTAssertFalse(gate.forwarded)
        }
    }

    func testControlOptionReleasesTheMachine() {
        let control = DesktopReleaseKeys.control
        let option = DesktopReleaseKeys.option
        XCTAssertTrue(DesktopReleaseKeys.releases(control | option))
        XCTAssertTrue(DesktopReleaseKeys.releases(control | option | (1 << 16)))
        XCTAssertFalse(DesktopReleaseKeys.releases(control))
        XCTAssertFalse(DesktopReleaseKeys.releases(option))
        XCTAssertFalse(DesktopReleaseKeys.releases(control | option | DesktopReleaseKeys.command))
        XCTAssertFalse(DesktopReleaseKeys.releases(control | option | DesktopReleaseKeys.shift))
    }
}
