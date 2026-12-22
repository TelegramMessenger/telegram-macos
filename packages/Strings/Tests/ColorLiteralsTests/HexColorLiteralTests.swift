import XCTest
import ColorLiterals; import Colors

final class HexColorLiteralTests: XCTestCase {
    func testSupportedLiterals() {
        let table: [(String, UInt32)] = [
            ("#2481cc", 0x2481ccff), ("#2481CC", 0x2481ccff), ("123456#", 0x123456ff), ("#00000000", 0x00000000),
            ("#ffffff80", 0xffffff80), ("#FFFFFF7f", 0xffffff7f), ("#2481cc8", 0x2481ccff), ("#2481cc#1", 0x2481cc00),
            ("#2481cc1#", 0x2481cc01), ("#12#456", 0x000012ff), ("1234567", 0x234567ff), ("123456789", 0x23456789),
        ]
        for (literal, rgba) in table { XCTAssertEqual(HexColorLiteral.rgba(literal), rgba, literal) }
    }

    func testRejectedLiterals() {
        let table = ["", "#", "#fff", "#2481c", "#2481cc800", "#2481cg", "#0x1234", " #2481cc", "##24816", "#\u{130}2481c", "#2481cé"]
        for literal in table { XCTAssertNil(HexColorLiteral.rgba(literal), literal) }
    }
}

final class PlatformColorTests: XCTestCase {
    func testHexStringsAndChannels() throws {
        let color = try XCTUnwrap(PlatformColor(hexString: "#ff800040"))
        XCTAssertEqual([color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent], [1, 128.0 / 255, 0, 64.0 / 255])
        XCTAssertEqual(color.hexString, "#FF8000:0.25")
        XCTAssertEqual(PlatformColor(argb: 0x802481cc).argb, 0x802481cc)
        XCTAssertEqual(PlatformColor(0xff0000).hsb.hue, 1)
    }

    func testBlendsMixInCalibratedSpaceLikeAppKit() {
        let blend = PlatformColor(0x282828).blended(withFraction: 0.06, of: .white)
        XCTAssertEqual(blend.sRGB.redComponent * 255, 57.37, accuracy: 0.05)
        XCTAssertEqual(PlatformColor(0x2481cc).blended(withFraction: 0.5, of: PlatformColor(0x2481cc)).rgb, 0x2481cc, accuracy: 0x010101)
    }
}
