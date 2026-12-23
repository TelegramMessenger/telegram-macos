import PlatformServices
import XCTest

final class PlatformCaptureProtectionTests: XCTestCase {
    func testHeadlessDoesNotClaimProtection() {
        let platform = Platform.headless(windows: HeadlessWindows())
        XCTAssertFalse(platform.captureProtection.setProtected(true, for: .window(1)))
    }
}
