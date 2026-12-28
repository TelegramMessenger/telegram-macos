import PlatformServices
import XCTest

final class PlatformFilePreviewsTests: XCTestCase {
    func testAPlatformWithoutAPanelOffersNone() {
        XCTAssertNil(Platform.headless().filePreviews)
        let preview = PlatformFilePreview(file: URL(fileURLWithPath: "/Report.pdf"), title: "Report")
        XCTAssertEqual(preview.sourceFrame(), .zero)
        XCTAssertNil(preview.sourceImage())
    }
}
