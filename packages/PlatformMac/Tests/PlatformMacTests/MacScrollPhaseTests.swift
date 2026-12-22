import AppKit
import XCTest
import PlatformServices
@testable import PlatformMac

final class MacScrollPhaseTests: XCTestCase {
    private func wheel(phase: Int64 = 0, momentum: Int64 = 0) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 3, wheel2: -30, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    func testNativePhasesNormalize() {
        let cases: [(NSEvent.Phase, PlatformScrollPhase)] = [
            ([], .none), (.mayBegin, .mayBegin), (.began, .began), (.changed, .active), (.stationary, .active),
            (.ended, .ended), (.cancelled, .cancelled), (NSEvent.Phase(rawValue: 1 << 10), .active), ([.began, .changed], .active),
        ]
        for (native, portable) in cases {
            XCTAssertEqual(PlatformScrollPhase(native), portable, "\(native.rawValue)")
        }
    }

    func testScrollWheelEventsCarryTheirPhases() throws {
        let cases: [(Int64, Int64, PlatformScrollPhase, PlatformScrollPhase)] = [
            (0, 0, .none, .none), (128, 0, .mayBegin, .none), (1, 0, .began, .none), (2, 0, .active, .none),
            (4, 0, .ended, .none), (8, 0, .cancelled, .none), (0, 1, .none, .began), (0, 2, .none, .active), (0, 3, .none, .ended),
        ]
        for (phase, momentum, expectedPhase, expectedMomentum) in cases {
            let event = try wheel(phase: phase, momentum: momentum)
            XCTAssertEqual(event.scrollPhase, expectedPhase, "phase \(phase)")
            XCTAssertEqual(event.momentumScrollPhase, expectedMomentum, "momentum \(momentum)")
        }
    }

    func testEventsOtherThanScrollWheelHaveNoPhase() throws {
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                 context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        XCTAssertEqual(key.scrollPhase, .none)
        XCTAssertEqual(key.momentumScrollPhase, .none)
    }
}
