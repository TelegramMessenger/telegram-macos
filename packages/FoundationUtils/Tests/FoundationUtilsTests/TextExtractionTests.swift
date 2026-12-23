import FoundationUtils
import XCTest

final class TextExtractionTests: XCTestCase {
    func testKeepsNonASCIIFragmentsForInstantView() {
        let url = "https://example.com/guide"
        XCTAssertEqual(extractAnchor(from: "See \(url)#caf%C3%A9.", matching: url), "caf%C3%A9")
        XCTAssertEqual(extractAnchor(from: "See (\(url)#настройка).", matching: url), "настройка")
        XCTAssertEqual(extractAnchor(from: "\(url)#e\u{301}-2", matching: url), "e\u{301}-2")
    }

    func testPlainAndASCIIURLsKeepExistingBehavior() {
        let url = "https://example.com/guide?mode=1"
        XCTAssertNil(extractAnchor(from: "See \(url).", matching: url))
        XCTAssertEqual(extractAnchor(from: "See \(url)#Step_2-next.", matching: url), "Step_2-next")
        XCTAssertNil(extractAnchor(from: "See https://example.com/guide?mode=2#other.", matching: url))
    }
}
