import XCTest
import PlatformServices

final class PlatformFormulaFontsTests: XCTestCase {
    func testAPlatformWithoutFormulaFontsLoadsNothing() {
        let file = URL(fileURLWithPath: #filePath)
        XCTAssertNil(Platform.headless(windows: HeadlessWindows()).formulaFonts.font(contentsOf: file))
    }
}
