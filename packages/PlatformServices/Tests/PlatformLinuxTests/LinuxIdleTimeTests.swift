import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxIdleTimeTests: XCTestCase {
    private var now: TimeInterval = 100
    private var mutter: UInt64?
    private var screenSaver: UInt32?

    private func makeIdle(isWaylandSession: Bool = false) -> LinuxIdleTime {
        LinuxIdleTime(isWaylandSession: isWaylandSession, mutter: { self.mutter }, screenSaver: { self.screenSaver }, clock: { self.now })
    }

    func testMutterMillisecondsBecomeSeconds() {
        mutter = 61_500
        XCTAssertEqual(makeIdle().current, 61.5)
    }

    func testMutterWinsOverTheScreenSaverExtension() {
        mutter = 2_000
        screenSaver = 90_000
        XCTAssertEqual(makeIdle().current, 2)
    }

    func testScreenSaverExtensionAnswersWithoutMutter() {
        screenSaver = 45_000
        XCTAssertEqual(makeIdle().current, 45)
    }

    func testWaylandSessionIgnoresTheScreenSaverExtension() {
        screenSaver = 90_000
        let idle = makeIdle(isWaylandSession: true)
        now = 103
        XCTAssertEqual(idle.current, 3)
    }

    func testWaylandSessionUsesMutter() {
        mutter = 7_000
        XCTAssertEqual(makeIdle(isWaylandSession: true).current, 7)
    }

    func testOwnInputAnswersWithoutSystemSources() {
        let idle = makeIdle()
        now = 130
        XCTAssertEqual(idle.current, 30)
        idle.inputReceived()
        XCTAssertEqual(idle.current, 0)
        now = 142
        XCTAssertEqual(idle.current, 12)
    }

    func testSystemSourceIsAskedAgainAfterAFailure() {
        let idle = makeIdle()
        now = 110
        XCTAssertEqual(idle.current, 10)
        mutter = 1_000
        XCTAssertEqual(idle.current, 1)
        mutter = nil
        XCTAssertEqual(idle.current, 10)
    }

    func testHostReportsIdleTimeThroughLinuxInput() {
        final class Host: LinuxIdleTimeHost {
            let idle: LinuxIdleTime
            let currentEvent: DesktopInputEvent? = nil
            let mouseLocation: CGPoint = .zero
            let pressedMouseButtons = 0
            let keyboardLanguages: [String] = []
            let keyboardLanguage: String? = nil
            let keyboardSelectionDidChange = Notification.Name("LinuxIdleTimeTests.keyboardSelectionDidChange")
            init(idle: LinuxIdleTime) { self.idle = idle }
            func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
        }
        mutter = 12_000
        XCTAssertEqual(DesktopInput(host: Host(idle: makeIdle())).idleTime, 12)
    }
}
