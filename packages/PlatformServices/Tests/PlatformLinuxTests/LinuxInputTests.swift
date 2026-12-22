import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxInputTests: XCTestCase {
    private final class Host: LinuxInputHost {
        var currentEvent: PlatformInputEvent?
        var mouseLocation: CGPoint = .zero
        var pressedMouseButtons: Int = 0
        var posted: [(PlatformInputEvent, Bool)] = []

        func postEvent(_ event: PlatformInputEvent, atStart: Bool) {
            posted.append((event, atStart))
        }
    }

    func testMapsLinuxModifiersAndNormalizesCoordinates() {
        let modifiers: LinuxKeyModifiers = [.shift, .control, .alt, .super, .mod5]
        let event = LinuxInputEvent(mask: 1, linuxModifiers: modifiers, locationInWindow: CGPoint(x: CGFloat.nan, y: 24))
        XCTAssertEqual(event.modifiers, [.shift, .control, .option, .command, .function])
        XCTAssertEqual(event.locationInWindow, CGPoint(x: 0, y: 24))
    }

    func testPostsAndClampsPointerState() {
        let host = Host()
        let input = LinuxInput(host: host)
        let first = LinuxInputEvent(mask: 1, modifiers: [.shift])
        let second = LinuxInputEvent(mask: 2, modifiers: [.option])
        host.currentEvent = first
        host.mouseLocation = CGPoint(x: 80, y: CGFloat.infinity)
        host.pressedMouseButtons = -2

        XCTAssertTrue(input.currentEvent === first)
        XCTAssertEqual(input.mouseLocation, CGPoint(x: 80, y: 0))
        XCTAssertEqual(input.pressedMouseButtons, 0)
        host.pressedMouseButtons = 1
        XCTAssertEqual(input.pressedMouseButtons, 1)

        input.postEvent(first, atStart: false)
        input.postEvent(second, atStart: true)
        XCTAssertEqual(host.posted.count, 2)
        XCTAssertFalse(host.posted[0].1)
        XCTAssertTrue(host.posted[1].1)
    }

    func testLocalAndGlobalMonitorsDispatchAndCancel() {
        let input = LinuxInput(host: Host())
        XCTAssertNil(input.monitorLocal(mask: 0) { $0 })
        XCTAssertNil(input.monitorGlobal(mask: 0) { _ in })

        let keyMask: UInt64 = 1 << 0
        let scrollMask: UInt64 = 1 << 1
        let replacement = LinuxInputEvent(mask: keyMask, modifiers: [.command])
        var localLog: [String] = []
        var globalCount = 0

        let first = input.monitorLocal(mask: keyMask) { _ in
            localLog.append("first")
            return replacement
        }
        let second = input.monitorLocal(mask: keyMask) { event in
            localLog.append(event === replacement ? "replaced" : "original")
            return nil
        }
        let global = input.monitorGlobal(mask: scrollMask) { _ in globalCount += 1 }

        let event = LinuxInputEvent(mask: keyMask)
        XCTAssertNil(input.dispatchLocal(event, mask: keyMask))
        XCTAssertEqual(localLog, ["first", "replaced"])

        second?.cancel()
        localLog.removeAll()
        XCTAssertTrue(input.dispatchLocal(event, mask: keyMask) === replacement)
        XCTAssertEqual(localLog, ["first"])

        input.dispatchGlobal(event, mask: keyMask)
        XCTAssertEqual(globalCount, 0)
        input.dispatchGlobal(event, mask: scrollMask)
        XCTAssertEqual(globalCount, 1)

        first?.cancel()
        global?.cancel()
        XCTAssertEqual(input.localMonitorCount, 0)
        XCTAssertEqual(input.globalMonitorCount, 0)
    }
}
