import PlatformLinux
import XCTest

final class LinuxCaptureProtectionTests: XCTestCase {
    func testHyprlandOverrideAndRelease() {
        var requests: [String] = []
        let service = LinuxCaptureProtection { request in
            requests.append(request)
            return requests.count == 1 ? "ok" : "Window not found"
        }
        XCTAssertTrue(service.setProtected(true, for: .window(0xab)))
        XCTAssertFalse(service.setProtected(false, for: .window(0xab)))
        XCTAssertEqual(requests, ["/dispatch setprop address:0xab no_screen_share 1", "/dispatch setprop address:0xab no_screen_share unset"])
    }
}
