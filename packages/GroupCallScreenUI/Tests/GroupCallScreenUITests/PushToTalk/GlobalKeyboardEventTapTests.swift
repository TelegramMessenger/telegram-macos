import XCTest
import AppKit
@testable import GroupCallScreenUI

final class GlobalKeyboardEventTapTests: XCTestCase {
    func testUnknownSubscriptionsAndStrayEventsAreHarmless() throws {
        let tap = GlobalKeyboardEventTap.shared
        let before = tap.subscriberCount
        tap.unsubscribe(Int.max)
        tap.unsubscribe(-1)
        XCTAssertEqual(tap.subscriberCount, before)
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true))
        tap.handle(type: .keyDown, event: event)
        tap.handle(type: .tapDisabledByTimeout, event: event)
        tap.handle(type: .tapDisabledByUserInput, event: event)
    }

    func testSubscriptionsShareOneTapAndReleaseIt() throws {
        let tap = GlobalKeyboardEventTap.shared
        let before = tap.subscriberCount
        guard let first = tap.subscribe({ _ in }) else {
            throw XCTSkip("no input monitoring permission for an event tap")
        }
        var received: [Int] = []
        let second = try XCTUnwrap(tap.subscribe({ _ in received.append(2) }))
        XCTAssertEqual(tap.subscriberCount, before + 2)
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true))
        tap.handle(type: .keyDown, event: event)
        XCTAssertEqual(received, [2])
        tap.unsubscribe(first)
        tap.unsubscribe(second)
        XCTAssertEqual(tap.subscriberCount, before)
    }
}
