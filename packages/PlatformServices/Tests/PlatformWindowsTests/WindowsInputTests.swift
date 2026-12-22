import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsInputTests: XCTestCase {
    private final class Host: WindowsInputHost {
        var currentEvent: PlatformInputEvent?
        var mouseLocation: CGPoint = .zero
        var pressedMouseButtons: Int = 0
        var posted: [(PlatformInputEvent, Bool)] = []

        func postEvent(_ event: PlatformInputEvent, atStart: Bool) {
            posted.append((event, atStart))
        }
    }

    func testMapsWindowsModifiersAndNormalizesCoordinates() {
        let modifiers: WindowsKeyModifiers = [.shift, .control, .alt, .win, .extended]
        let event = WindowsInputEvent(mask: 1, windowsModifiers: modifiers, locationInWindow: CGPoint(x: CGFloat.nan, y: 42))
        XCTAssertEqual(event.modifiers, [.shift, .control, .option, .command, .function])
        XCTAssertEqual(event.locationInWindow, CGPoint(x: 0, y: 42))
    }

    func testPostsAndExposesCurrentEvent() {
        let host = Host()
        let input = WindowsInput(host: host)
        XCTAssertNil(input.currentEvent)

        let first = WindowsInputEvent(mask: 1, modifiers: [.shift], locationInWindow: CGPoint(x: 10, y: 20))
        let second = WindowsInputEvent(mask: 2, modifiers: [.command], locationInWindow: CGPoint(x: 30, y: 40))
        host.currentEvent = first
        XCTAssertTrue(input.currentEvent === first)

        input.postEvent(first, atStart: false)
        input.postEvent(second, atStart: true)
        XCTAssertEqual(host.posted.count, 2)
        XCTAssertTrue(host.posted[0].0 === first)
        XCTAssertFalse(host.posted[0].1)
        XCTAssertTrue(host.posted[1].0 === second)
        XCTAssertTrue(host.posted[1].1)

        host.mouseLocation = CGPoint(x: 120, y: CGFloat.infinity)
        host.pressedMouseButtons = -1
        XCTAssertEqual(input.mouseLocation, CGPoint(x: 120, y: 0))
        XCTAssertEqual(input.pressedMouseButtons, 0)
        host.pressedMouseButtons = 3
        XCTAssertEqual(input.pressedMouseButtons, 3)
    }

    func testLocalMonitorsFilterRewriteSwallowAndCancel() {
        let input = WindowsInput(host: Host())
        XCTAssertNil(input.monitorLocal(mask: 0) { $0 })

        let keyMask: UInt64 = 1 << 0
        let mouseMask: UInt64 = 1 << 1
        let rewritten = WindowsInputEvent(mask: keyMask, modifiers: [.control])
        var order: [String] = []

        let first = input.monitorLocal(mask: keyMask) { event in
            order.append("first")
            return rewritten
        }
        let second = input.monitorLocal(mask: keyMask) { event in
            order.append(event === rewritten ? "second-rewritten" : "second-original")
            return nil
        }
        let third = input.monitorLocal(mask: keyMask) { event in
            order.append("third")
            return event
        }
        let mouseOnly = input.monitorLocal(mask: mouseMask) { event in
            order.append("mouse")
            return event
        }

        XCTAssertEqual(input.localMonitorCount, 4)
        let original = WindowsInputEvent(mask: keyMask)
        XCTAssertNil(input.dispatchLocal(original, mask: keyMask))
        XCTAssertEqual(order, ["first", "second-rewritten"])

        order.removeAll()
        second?.cancel()
        XCTAssertEqual(input.localMonitorCount, 3)
        let result = input.dispatchLocal(original, mask: keyMask)
        XCTAssertTrue(result === rewritten)
        XCTAssertEqual(order, ["first", "third"])

        order.removeAll()
        first?.cancel()
        third?.cancel()
        mouseOnly?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)
        XCTAssertTrue(input.dispatchLocal(original, mask: keyMask) === original)
    }

    func testGlobalMonitorsRespectMaskAndCancel() {
        let input = WindowsInput(host: Host())
        XCTAssertNil(input.monitorGlobal(mask: 0) { _ in })

        let maskA: UInt64 = 1 << 2
        let maskB: UInt64 = 1 << 3
        var seenA = 0
        var seenB = 0

        let obsA = input.monitorGlobal(mask: maskA) { _ in seenA += 1 }
        let obsB = input.monitorGlobal(mask: maskB) { _ in seenB += 1 }
        let event = WindowsInputEvent(mask: maskA)

        input.dispatchGlobal(event, mask: maskA)
        XCTAssertEqual(seenA, 1)
        XCTAssertEqual(seenB, 0)

        obsA?.cancel()
        input.dispatchGlobal(event, mask: maskA | maskB)
        XCTAssertEqual(seenA, 1)
        XCTAssertEqual(seenB, 1)

        obsB?.cancel()
        XCTAssertEqual(input.globalMonitorCount, 0)
    }
}
