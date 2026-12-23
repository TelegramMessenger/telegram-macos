import Foundation
import XCTest
import PlatformServices

final class PlatformPDFTests: XCTestCase {
    func testAPlatformWithoutTextLayoutMakesNoPDF() {
        let layout = PlatformPDFLayout(page: CGSize(width: 612, height: 792), margin: 36, maximumPages: 10, maximumBytes: 1024)
        XCTAssertNil(Platform.headless().pdf(of: NSAttributedString(string: "Text"), layout: layout))
    }
}
