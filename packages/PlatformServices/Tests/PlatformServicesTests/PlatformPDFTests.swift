import Foundation
import XCTest
import PlatformServices

final class PlatformPDFTests: XCTestCase {
    func testPageNeedsRoomInsideTheMarginsAndPositiveLimits() {
        func valid(_ width: CGFloat, _ height: CGFloat, _ margin: CGFloat, pages: Int = 1, bytes: Int = 1) -> Bool {
            PlatformPDFLayout(page: CGSize(width: width, height: height), margin: margin, maximumPages: pages, maximumBytes: bytes).isValid
        }
        XCTAssertTrue(valid(612, 792, 36))
        XCTAssertFalse(valid(72, 792, 36))
        XCTAssertFalse(valid(612, 72, 36))
        XCTAssertFalse(valid(.infinity, 792, 36))
        XCTAssertFalse(valid(612, .nan, 36))
        XCTAssertFalse(valid(612, 792, -1))
        XCTAssertFalse(valid(612, 792, 36, pages: 0))
        XCTAssertFalse(valid(612, 792, 36, bytes: 0))
    }

    func testAPlatformWithoutTextLayoutMakesNoPDF() {
        let layout = PlatformPDFLayout(page: CGSize(width: 612, height: 792), margin: 36, maximumPages: 10, maximumBytes: 1024)
        XCTAssertNil(Platform.headless().pdf(of: NSAttributedString(string: "Text"), layout: layout))
        XCTAssertNil(Platform.headless().fonts.nativeFont(named: nil, size: 12, bold: true, italic: true))
    }
}
