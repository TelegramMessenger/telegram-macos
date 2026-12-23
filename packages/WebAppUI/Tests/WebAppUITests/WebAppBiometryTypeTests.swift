import XCTest
@testable import WebAppUI

final class WebAppBiometryTypeTests: XCTestCase {
    func testMiniAppsReceiveTheDocumentedNames() {
        XCTAssertEqual(webAppBiometricTypeString(.fingerprint), "finger")
        XCTAssertEqual(webAppBiometricTypeString(.face), "face")
        XCTAssertEqual(webAppBiometricTypeString(nil), "unknown")
    }
}
