import Foundation
@testable import Svg
import XCTest

struct BlockFont: SvgFont {
    let ascent: Float = 1, descent: Float = 0.5, xHeight: Float = 0.5
    var isItalic = false, height: Float = 1, letters = "abcdefAV\u{EA}\u{1EBF} \u{A0}"

    func glyph(for scalar: Unicode.Scalar) -> Int? { letters.unicodeScalars.contains(scalar) ? Int(scalar.value) : nil }
    func advance(of _: Int) -> Float { 1 }
    func kerning(_ first: Int, _ second: Int) -> Float { first == 65 && second == 86 ? -1 : 0 }
    func outline(of glyph: Int) -> [[SIMD2<Float>]] {
        let height = glyph == 0x1EBF ? 2 : height, corners = [SIMD2<Float>(0, 0), SIMD2(0, height), SIMD2(1, height), SIMD2(1, 0), SIMD2(0, 0)]
        return glyph == 32 || glyph == 160 ? [] : [[corners[0]] + zip(corners, corners.dropFirst()).flatMap { [$0, $1, $1] }]
    }
}

final class SvgTests: XCTestCase {
    private func svg(_ body: String, _ frame: String = "viewBox=\"0 0 100 100\"") -> Data { Data("<svg xmlns=\"http://www.w3.org/2000/svg\" \(frame)>\(body)</svg>".utf8) }

    private func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) throws -> SvgColor {
        #if canImport(PlatformRasterMac)
        return try XCTUnwrap(CGColor(colorSpace: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), components: [red, green, blue, 1]))
        #else
        return SvgColor(red: red, green: green, blue: blue, alpha: 1)
        #endif
    }

    func testPreflightAndWorkingMemoryBridge() {
        XCTAssertEqual([SvgPreflight.isAcceptable(Data("<svg/>".utf8)), SvgPreflight.isAcceptable(Data("<!DOCTYPE svg><svg/>".utf8)), SvgPreflight.isAcceptable(Data("<!DOCTYPE svg><svg/>".utf8), allowsDoctype: true), SvgPreflight.isAcceptable(Data([0xff]))], [true, false, true, false])
        defer { SvgSetWorkingMemoryLimit(0) }
        let busy = svg("<path d=\"M0 0\(String(repeating: "h1", count: 3000))\"/>")
        SvgSetWorkingMemoryLimit(64 * 1024)
        XCTAssertNil(createSvgImage(busy, CGSize(width: 40, height: 80), nil, nil, 1, false))
        XCTAssertTrue(SvgWorkingMemoryLimitExceeded())
        SvgSetWorkingMemoryLimit(0)
        XCTAssertEqual([SvgWorkingMemory.ofPicture.allows(text: 1 << 27), SvgWorkingMemoryLimitExceeded()], [false, false])
    }

    func testPreparedMonochromeSlotsAndFontBridge() throws {
        let data = svg("<rect width=\"50\" height=\"100\" opacity=\"0.5\"/>"), size = CGSize(width: 4, height: 4)
        let red = try color(1, 0, 0), blue = try color(0, 0, 1), prepared = try XCTUnwrap(prepareSvgImage(data))
        XCTAssertEqual([validatePreparedSvg(prepared) { $0 == 100 && $1 == 100 }, validatePreparedSvg(prepared) { _, _ in false }, validatePreparedSvg(Data([1, 2, 0])) { _, _ in true }], [true, false, false])
        XCTAssertEqual(createPreparedSvgImage(prepared, size, blue, 1)?.width, 4)
        XCTAssertEqual(createSvgImage(data, size, red, blue, 1, true)?.height, 4)
        XCTAssertEqual(createSvgImageNanoAtScale(data, size, nil, 2)?.width, 8)
        let slotSvg = svg("<g id=\"GiftPatterns\"><rect x=\"10\" y=\"10\" width=\"20\" height=\"20\" fill=\"#FF00FF\"/></g>"), slotSize = CGSize(width: 100, height: 100)
        let places = try XCTUnwrap(svgSlotsDataFromSVG(slotSvg, slotSize))
        XCTAssertEqual(places["neatSpot"] as? Int, 0)
        XCTAssertEqual((places["slots"] as? [[String: Any]])?.first?["pixel"] as? [String: Double], ["x": 10, "y": 70, "w": 20, "h": 20])
        let tile = try XCTUnwrap(createSvgImage(svg("<rect width=\"100\" height=\"100\"/>"), CGSize(width: 8, height: 8), nil, red, 1, false))
        for isPattern in [false, true] { XCTAssertNotNil(createSvgImageNano(slotSvg, slotSize, [SvgSlotImage(tile, isPattern: isPattern)])) }
        var seen: [SvgFontStyle] = []
        let text = svg("<text y=\"1\" style=\"font:italic bold 1px/2 Courier\">AV</text>", "viewBox=\"0 0 4 2\" font-size=\"1\"")
        let picture = try XCTUnwrap(SvgColorPicture(text, fonts: { style in
            seen.append(style)
            return [BlockFont(isItalic: style.isItalic)]
        }))
        XCTAssertEqual(picture.image(scale: 1)?.width, 4)
        XCTAssertEqual(seen, [SvgFontStyle(.mono, isBold: true, isItalic: true)])
    }
}
