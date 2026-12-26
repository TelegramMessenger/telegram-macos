import Foundation
import PlatformServices
import XCTest

final class DesktopAppearanceTests: XCTestCase {
    func testChannelIsolationAndDeduplication() {
        var deliveries = 0
        let appearance = DesktopAppearance<Int>(deliver: { deliveries += 1; $0() })
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertNil(appearance.accent)
        XCTAssertFalse(appearance.reduceMotion)
        XCTAssertFalse(appearance.reduceTransparency)

        var appearanceCalls = 0, displayCalls = 0
        let tokens = [appearance.observeAppearance { appearanceCalls += 1 }, appearance.observeDisplayOptions { displayCalls += 1 }]
        defer { tokens.forEach { $0.cancel() } }

        appearance.apply(DesktopAppearanceState())
        XCTAssertEqual([deliveries, appearanceCalls, displayCalls], [0, 0, 0])

        appearance.apply(DesktopAppearanceState(effectiveAppearance: .dark, accent: 7))
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        XCTAssertEqual(appearance.accent, 7)
        XCTAssertEqual([deliveries, appearanceCalls, displayCalls], [1, 1, 0])

        appearance.apply(DesktopAppearanceState(effectiveAppearance: .dark, accent: 7))
        XCTAssertEqual([deliveries, appearanceCalls, displayCalls], [1, 1, 0])

        appearance.apply(DesktopAppearanceState(effectiveAppearance: .dark, accent: 7, reduceMotion: true))
        XCTAssertTrue(appearance.reduceMotion)
        XCTAssertEqual([deliveries, appearanceCalls, displayCalls], [2, 1, 1])

        appearance.apply(DesktopAppearanceState(effectiveAppearance: .dark, accent: 7, reduceMotion: true, reduceTransparency: true))
        XCTAssertTrue(appearance.reduceTransparency)
        XCTAssertEqual([deliveries, appearanceCalls, displayCalls], [3, 1, 2])

        appearance.apply(DesktopAppearanceState(effectiveAppearance: .light, accent: nil, reduceMotion: false, reduceTransparency: false))
        XCTAssertEqual([deliveries, appearanceCalls, displayCalls], [4, 2, 3])
    }

    func testCancellationBeforeQueuedDeliveryAndDuringDelivery() {
        var queued: [() -> Void] = []
        let appearance = DesktopAppearance<Int>(deliver: { queued.append($0) })
        var calls: [String] = []
        var thirdToken: PlatformObservation?

        let first = appearance.observeAppearance { calls.append("first") }
        let second = appearance.observeAppearance { calls.append("second"); thirdToken?.cancel() }
        thirdToken = appearance.observeAppearance { calls.append("third") }
        let display = appearance.observeDisplayOptions { calls.append("display") }
        defer { second.cancel(); display.cancel() }

        appearance.apply(DesktopAppearanceState(effectiveAppearance: .dark, reduceMotion: true))
        XCTAssertEqual(queued.count, 1)
        first.cancel()
        queued.removeFirst()()
        XCTAssertEqual(calls, ["second", "display"])
    }

    func testObserverRegisteredDuringDeliveryWaitsForNextChange() {
        let appearance = DesktopAppearance<Int>(deliver: { $0() })
        var calls: [Int] = [], nested: PlatformObservation?
        let first = appearance.observeAppearance {
            calls.append(1)
            if nested == nil { nested = appearance.observeAppearance { calls.append(2) } }
        }
        defer { first.cancel(); nested?.cancel() }
        appearance.apply(DesktopAppearanceState(effectiveAppearance: .dark))
        XCTAssertEqual(calls, [1])
        appearance.apply(DesktopAppearanceState(effectiveAppearance: .light))
        XCTAssertEqual(calls, [1, 1, 2])
    }

    func testCancellingObserverReleasingAnotherDoesNotDeadlock() {
        let appearance = DesktopAppearance<Int>(deliver: { $0() })
        let token = appearance.observeAppearance { [nested = appearance.observeDisplayOptions({ XCTFail("cancelled observer fired") })] in
            nested.cancel()
            XCTFail("cancelled observer fired")
        }
        let finished = expectation(description: "cancelled nested observation")
        DispatchQueue.global().async { token.cancel(); finished.fulfill() }
        wait(for: [finished], timeout: 2)
        appearance.apply(DesktopAppearanceState(effectiveAppearance: .dark, reduceMotion: true))
    }
}
