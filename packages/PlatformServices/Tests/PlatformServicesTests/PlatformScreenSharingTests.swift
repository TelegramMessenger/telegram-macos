import PlatformServices
import XCTest

final class PlatformScreenSharingTests: XCTestCase {
    func testHeadlessOffersNoSources() {
        XCTAssertNil(Platform.headless().screenSharing)
    }
}
