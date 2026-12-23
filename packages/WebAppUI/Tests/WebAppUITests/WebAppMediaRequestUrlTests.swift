import XCTest
@testable import WebAppUI

final class WebAppMediaRequestUrlTests: XCTestCase {
    func testEncodedMediaUrlIsNotEncodedAgain() {
        let url = "https://files.example/My%20report.pdf?X-Amz-Credential=key%2F20260101%2Faws4_request&name=a%26b%3Dc"
        XCTAssertEqual(webAppMediaRequestUrl(url), url)
    }
}
