import XCTest
@testable import WebAppUI

final class WebAppColorHexTests: XCTestCase {
    func testAcceptsTheFormatsTheAppKitParserAccepted() {
        XCTAssertEqual(WebAppColorHex.parse("#2481CC"), "#2481cc")
        XCTAssertEqual(WebAppColorHex.parse("#2481cc80"), "#2481cc80")
        XCTAssertEqual(WebAppColorHex.parse("#2481ccff"), "#2481cc")
        XCTAssertEqual(WebAppColorHex.parse("#2481cc8"), "#2481cc")
        XCTAssertNil(WebAppColorHex.parse("#24c"))
        XCTAssertNil(WebAppColorHex.parse("red"))
        XCTAssertNil(WebAppColorHex.parse("#2481cg"))
        XCTAssertNil(WebAppColorHex.parse("#2481cc8000"))
    }

    func testFormatsBotSettingsColoursAsSRGBHex() {
        XCTAssertEqual(WebAppColorHex.rgb(0xff2481cc), "#2481cc")
        XCTAssertEqual(WebAppColorHex.rgb(0x0a0b0c).uppercased(), "#0A0B0C")
    }
}
