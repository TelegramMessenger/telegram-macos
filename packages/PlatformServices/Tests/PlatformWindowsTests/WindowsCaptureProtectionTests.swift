import PlatformWindows
import XCTest

final class WindowsCaptureProtectionTests: XCTestCase {
    func testOnlySuccessfulWindowChangesAffectState() {
        final class DummyLayer {}
        var calls: [UInt32] = []
        var succeeds = false
        let service = WindowsCaptureProtection(build: 19041) { _, value in
            calls.append(value)
            return succeeds
        }
        XCTAssertFalse(service.setProtected(true, for: .layer(DummyLayer(), width: 1, height: 1)))
        XCTAssertTrue(service.setProtected(false, for: .window(7)))
        service.windowWillClose(7)
        XCTAssertTrue(calls.isEmpty)
        XCTAssertFalse(service.setProtected(true, for: .window(7)))
        succeeds = true
        XCTAssertTrue(service.setProtected(true, for: .window(7)))
        succeeds = false
        XCTAssertFalse(service.setProtected(false, for: .window(7)))
        succeeds = true
        XCTAssertTrue(service.setProtected(false, for: .window(7)))
        XCTAssertTrue(service.setProtected(false, for: .window(7)))
        service.windowWillClose(7)
        XCTAssertEqual(calls, [0x11, 0x11, 0, 0])
    }

    func testAffinityFollowsBuildAndWindowLifetime() {
        var calls: [[UInt]] = []
        for build in [18363, 19041] {
            let service = WindowsCaptureProtection(build: build) { hwnd, value in
                calls.append([hwnd, UInt(value)])
                return true
            }
            for hwnd in [1, 1, 2] as [UInt] {
                XCTAssertTrue(service.setProtected(true, for: .window(hwnd)))
            }
            XCTAssertTrue(service.setProtected(false, for: .window(1)))
            service.windowWillClose(1)
            service.windowWillClose(2)
            service.windowWillClose(2)
        }
        XCTAssertEqual(calls, [[1, 1], [2, 1], [1, 0], [2, 0], [1, 0x11], [2, 0x11], [1, 0], [2, 0]])
    }
}
