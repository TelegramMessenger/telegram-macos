import XCTest
@testable import WebAppUI

final class WebAppDownloadSizeTests: XCTestCase {
    func testTheDownloadPromptShowsTheSizeInBytes() {
        XCTAssertEqual(webAppDownloadSizeText(999), " (999 B)")
        XCTAssertEqual(webAppDownloadSizeText(1536), " (1.5 KB)")
        XCTAssertEqual(webAppDownloadSizeText(5_242_880), " (5 MB)")
        XCTAssertEqual(webAppDownloadSizeText(1_073_741_824), " (1 GB)")
    }

    func testAnUnknownSizeAddsNothing() {
        XCTAssertEqual(webAppDownloadSizeText(nil), "")
    }
}
