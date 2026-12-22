import XCTest
import ColorLiterals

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

#if canImport(AppKit)
import AppKit
import Colors
final class NSColorHexStringTests: XCTestCase {
    func testSerializedColorsRoundTrip() throws {
        for (alpha, literal) in [(0.0, "#010ACF:0.00"), (0.5, "#010ACF:0.50"), (1.0, "#010ACF")] {
            let color = NSColor(rgb: 0x010acf, alpha: CGFloat(alpha))
            XCTAssertEqual(color.hexString, literal)
            let restored = try XCTUnwrap(NSColor(hexString: color.hexString))
            XCTAssertEqual(restored.alphaComponent, color.alphaComponent)
            XCTAssertEqual(restored.hexString, literal)
        }
    }

    func testConvertsChannelsToDeviceRGB() throws {
        let color = try XCTUnwrap(NSColor(hexString: "#ff800040"))
        XCTAssertEqual([color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent], [1, 128.0 / 255, 0, 64.0 / 255])
        XCTAssertEqual(color.colorSpaceName, .deviceRGB)
        XCTAssertEqual(try XCTUnwrap(NSColor(hexString: "#2481cc00")).alphaComponent, 0)
    }
}
#endif
