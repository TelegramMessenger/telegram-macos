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

    func testSerializedAlphaRetainsHundredths() throws {
        let color = try XCTUnwrap(HexColorLiteral.components("#2481cc:0.50"))
        XCTAssertEqual(color.rgb, 0x2481cc)
        XCTAssertEqual(color.alpha, 0.5)
        XCTAssertEqual(HexColorLiteral.components("#2481cc:1.00")?.alpha, 1)
        XCTAssertNil(HexColorLiteral.rgba("#2481cc:0.50"))
        for invalid in ["#12#456:0.50", "#2481cc:1.01", "#2481cc:0.5x", "2481cc:0.50", "#2481cc:"] {
            XCTAssertNil(HexColorLiteral.components(invalid), invalid)
        }
    }

    func testRejectedLiterals() {
        let table = ["", "#", "#fff", "#2481c", "#2481cc800", "#2481cg", "#0x1234", " #2481cc", "##24816", "#\u{130}2481c", "#2481cé"]
        for literal in table { XCTAssertNil(HexColorLiteral.rgba(literal), literal) }
    }
}

final class PlatformColorTests: XCTestCase {
    func testDisplayP3ChannelsConvertWithoutAPlatformProvider() {
        let rgb = PlatformColor(space: .displayP3, components: [0.65, 0.45, 0.25, 0.75]).sRGB
        XCTAssertEqual(rgb.space, .sRGB)
        XCTAssertEqual(rgb.redComponent, 0.685172, accuracy: 0.0005)
        XCTAssertEqual(rgb.greenComponent, 0.438972, accuracy: 0.0005)
        XCTAssertEqual(rgb.blueComponent, 0.205964, accuracy: 0.0005)
        XCTAssertEqual(rgb.alpha, 0.75)
    }

    func testHexStringsAndChannels() throws {
        let color = try XCTUnwrap(PlatformColor(hexString: "#ff800040"))
        XCTAssertEqual([color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent], [1, 128.0 / 255, 0, 64.0 / 255])
        XCTAssertEqual(color.hexString, "#FF8000:0.25")
        XCTAssertEqual(PlatformColor(argb: 0x802481cc).argb, 0x802481cc)
        XCTAssertEqual(PlatformColor(0xff0000).hsb.hue, 1)
    }

    func testSerializedColorsRoundTrip() throws {
        for (alpha, literal) in [(0.0, "#010ACF:0.00"), (0.5, "#010ACF:0.50"), (1.0, "#010ACF")] {
            let color = PlatformColor(rgb: 0x010acf, alpha: CGFloat(alpha))
            XCTAssertEqual(color.hexString, literal)
            let restored = try XCTUnwrap(PlatformColor(hexString: color.hexString))
            XCTAssertEqual(restored.alphaComponent, color.alphaComponent)
            XCTAssertEqual(restored.hexString, literal)
        }
    }

    func testHexStringClampsChannelsBeforeFormatting() {
        XCTAssertEqual(PlatformColor(red: 1.1, green: 0.5, blue: 0).hexString, "#FF8000")
        let color = PlatformColor(red: -0.1, green: 0.5, blue: 1.1, alpha: 0.5)
        XCTAssertEqual(color.hexString, "#0080FF:0.50")
        XCTAssertEqual(PlatformColor(hexString: color.hexString), PlatformColor(0x0080ff, 0.5))
        XCTAssertEqual(color.withAlphaComponent(-0.1).hexString, "#0080FF:0.00")
        XCTAssertEqual(color.loomSRGBHex, "#0080FF80")
        XCTAssertEqual(PlatformColor(red: .nan, green: -.infinity, blue: .infinity).hexString, "#FF00FF")
    }

    func testBlendsMixInCalibratedSpaceLikeAppKit() {
        let blend = PlatformColor(0x282828).blended(withFraction: 0.06, of: .white)
        XCTAssertEqual(blend.sRGB.redComponent * 255, 57.37, accuracy: 0.05)
        XCTAssertEqual(PlatformColor(0x2481cc).blended(withFraction: 0.5, of: PlatformColor(0x2481cc)).rgb, 0x2481cc, accuracy: 0x010101)
    }
}
