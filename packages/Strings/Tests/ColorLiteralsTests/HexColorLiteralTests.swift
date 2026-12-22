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

    func testRejectedLiterals() {
        let table = ["", "#", "#fff", "#2481c", "#2481cc800", "#2481cg", "#0x1234", " #2481cc", "##24816", "#\u{130}2481c", "#2481cé"]
        for literal in table { XCTAssertNil(HexColorLiteral.rgba(literal), literal) }
    }
}

#if canImport(AppKit)
import AppKit
import Colors
final class NSColorHexStringTests: XCTestCase {
    func testConvertsChannelsToDeviceRGB() throws {
        let color = try XCTUnwrap(NSColor(hexString: "#ff800040"))
        XCTAssertEqual([color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent], [1, 128.0 / 255, 0, 64.0 / 255])
        XCTAssertEqual(color.colorSpaceName, .deviceRGB)
        XCTAssertEqual(try XCTUnwrap(NSColor(hexString: "#2481cc00")).alphaComponent, 0)
    }

    func testChannelsRoundTripThroughSRGB() throws {
        let channels = SIMD4(0.25, 0.5, 0.75, 0.5)
        let color = NSColor(srgba: channels)
        for read in [color.srgba, try XCTUnwrap(color.cgColor.srgba)] {
            for index in channels.indices { XCTAssertEqual(read[index], channels[index], accuracy: 0.0001) }
        }
    }
}
#endif
