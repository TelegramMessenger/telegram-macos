import Foundation
import HTMLBubblePolicy
import XCTest

final class HTMLDocumentPolicyTests: XCTestCase {
    private func accepts(_ mimeType: String, _ fileName: String? = nil, size: Int64? = 100) -> Bool {
        HTMLDocumentPolicy.isHTMLDocument(mimeType: mimeType, fileName: fileName, size: size)
    }

    func testMimeAndName() {
        XCTAssertTrue(accepts("text/html"))
        XCTAssertTrue(accepts("TEXT/HTML", "x.bin"))
        XCTAssertTrue(accepts(" text/html\t"))
        XCTAssertTrue(accepts("application/octet-stream", "weather.HTML"))
        XCTAssertTrue(accepts("", ".html"))
        XCTAssertFalse(accepts("text/html; charset=utf-8"))
        XCTAssertFalse(accepts("application/xhtml+xml"))
        XCTAssertFalse(accepts("text/plain", "notes.txt"))
        XCTAssertFalse(accepts("text/plain", "page.htm"))
        XCTAssertFalse(accepts("text/plain", "page.html.exe"))
        XCTAssertFalse(accepts("text/plain", "html"))
        XCTAssertFalse(accepts(""))
    }

    func testSizeLimit() {
        XCTAssertTrue(accepts("text/html", size: 1))
        XCTAssertTrue(accepts("text/html", size: 256 * 1024))
        XCTAssertFalse(accepts("text/html", size: 256 * 1024 + 1))
        XCTAssertFalse(accepts("text/plain", "page.html", size: 256 * 1024 + 1))
        XCTAssertFalse(accepts("text/html", size: 0))
        XCTAssertFalse(accepts("text/html", size: -1))
        XCTAssertFalse(accepts("text/html", size: nil))
    }

    func testDebugAllowlist() {
        XCTAssertEqual(HTMLDocumentPolicy.debugBotIds([]), [])
        XCTAssertEqual(HTMLDocumentPolicy.debugBotIds([NSNumber(value: 42), "77", "junk"]), [42, 77])
        XCTAssertEqual(HTMLDocumentPolicy.debugBotIds([NSNumber(value: Int64.max), "42", NSNumber(value: 42), "-5"]), [.max, 42, -5])
        XCTAssertEqual(HTMLDocumentPolicy.debugBotIds(["", " 7", "7.5", "9223372036854775808", ["8"], Date()]), [])
    }
}
