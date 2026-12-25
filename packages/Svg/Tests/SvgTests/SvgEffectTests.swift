import Foundation
@testable import Svg
import XCTest

final class SvgEffectTests: XCTestCase {
    private static let letters = ["00000000": ".", "ff0000ff": "R", "00ff00ff": "G", "0000ffff": "B", "000000ff": "K", "ffffffff": "W", "80000080": "r", "00008080": "b", "00000080": "k"]
    private static let plain = " color-interpolation-filters=\"sRGB\""

    private func file(_ body: String, _ frame: String = "viewBox=\"0 0 6 4\"") -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" \(frame)>\(body)</svg>".utf8)
    }

    private func colors(_ body: String, frame: String = "viewBox=\"0 0 6 4\"", reader: SvgPictureReader? = nil, line: UInt = #line) throws -> [[String]] {
        let image = try XCTUnwrap(SvgColorPicture(file(body, frame), fonts: { _ in [BlockFont()] }, reader: reader)?.image(scale: 1), String(body.prefix(200)), line: line)
        return (0 ..< image.height).map { row in
            (0 ..< image.width).map { column in
                let start = row * image.bytesPerRow + column * 4
                return [2, 1, 0, 3].map { String(Int(image.pixels[start + $0]) + 256, radix: 16).dropFirst() }.joined()
            }
        }
    }

    private func check(_ body: String, _ rows: [String], reader: SvgPictureReader? = nil, line: UInt = #line) throws {
        XCTAssertEqual(try colors(body, reader: reader, line: line).map { $0.map { Self.letters[$0] ?? "<\($0)>" }.joined() }, rows, body, line: line)
    }

    private func color(_ body: String, line: UInt = #line) throws -> String { try colors(body, frame: "viewBox=\"0 0 1 1\"", line: line)[0][0] }

    private func filter(_ steps: String, _ attributes: String = "x=\"-1\" y=\"-1\" width=\"6\" height=\"4\" filterUnits=\"userSpaceOnUse\"") -> String { "<filter id=\"f\" \(attributes)\(Self.plain)>\(steps)</filter>" }

    func testFiltersMoveFillAndJoinPictures() throws {
        let red = ##"<rect x="1" y="1" width="2" height="2" fill="red" filter="url(#f)"/>"##
        try check(filter(##"<feOffset dx="1" dy="1"/>"##) + red, ["......", "......", "..RR..", "......"])
        try check(filter(##"<feOffset dx="1"/>"##, "") + red, ["......", "..RR..", "..RR..", "......"])
        try check(filter(##"<feOffset dx="1"/>"##, ##"x="0" y="0" width="1" height="1""##) + red, ["......", "..R...", "..R...", "......"])
        try check(filter(##"<feOffset dx="1" result="a"/><feOffset in="SourceAlpha" dx="-1"/><feMerge><feMergeNode in="a"/><feMergeNode/></feMerge>"##) + red, ["......", "KKRR..", "KKRR..", "......"])
        try check(filter(##"<feFlood flood-color="blue" x="2" y="0" width="2" height="2" result="b"/><feComposite in="SourceGraphic" in2="b"/>"##) + red, ["..BB..", ".RRB..", ".RR...", "......"])
        for (name, rows) in [("in", ["......", "..R...", "......", "......"]), ("out", ["......", ".R....", ".RR...", "......"]), ("atop", ["..BB..", "..RB..", "......", "......"]), ("xor", ["..BB..", ".R.B..", ".RR...", "......"]), ("lighter", ["..BB..", ".R<ff00ffff>B..", ".RR...", "......"])] {
            try check(filter("<feFlood flood-color=\"blue\" x=\"2\" y=\"0\" width=\"2\" height=\"2\" result=\"b\"/><feComposite in=\"SourceGraphic\" in2=\"b\" operator=\"\(name)\"/>") + red, rows)
        }
        try check(filter(##"<feOffset dx="1" result="a"/><feComposite in="SourceGraphic" in2="a" operator="arithmetic" k2="1" k3="-1"/>"##) + red, ["......", ".R....", ".R....", "......"])
        try check(filter(##"<feMorphology operator="dilate" radius="1 0"/>"##) + red, ["......", "RRRR..", "RRRR..", "......"])
        try check(filter(##"<feMorphology radius="1"/>"##) + ##"<rect width="4" height="3" fill="red" filter="url(#f)"/>"##, ["......", ".RR...", "......", "......"])
        try check(filter(##"<feFlood flood-color="red" width="1" height="1" x="0" y="0" result="a"/><feOffset x="0" y="0" width="2" height="2"/><feTile/>"##) + red, ["R.R.R.", "......", "R.R.R.", "......"].map { String($0.prefix(5)) + "." })
        try check(filter(##"<feOffset dx="-1"/>"##, ##"x="2" y="1" width="1" height="2" filterUnits="userSpaceOnUse""##) + ##"<rect x="1" y="1" width="3" height="2" fill="red" filter="url(#f)"/>"##, ["......", "..R...", "..R...", "......"])
        try check(filter(##"<feOffset dx="1px" dy="50%"/>"##) + red, ["......", ".RR...", ".RR...", "......"])
        try check(filter(##"<feFlood flood-color="blue" x="1" y="1" width="2" height="2"/>"##) + ##"<path d="M0 0H2V2" fill="none" filter="url(#f)"/>"##, ["......", ".BB...", ".BB...", "......"])
        for (steps, rows) in [
            (##"<feOffset dx=".5"/>"##, ["......", ".rRr..", ".rRr..", "......"]), (##"<feOffset dx="1"/><feBogus/><feOffset in="bogus" dy="1"/>"##, ["......", "......", "..RR..", "......"]),
            (##"<feFlood flood-opacity=".5" result="b"/><feComposite in="SourceGraphic" in2="b" operator="in"/>"##, ["......", ".rr...", ".rr...", "......"]),
            (##"<feComposite in2="SourceGraphic" operator="arithmetic" k1="1"/>"##, ["......", ".RR...", ".RR...", "......"]), (##"<feComposite in2="SourceAlpha" operator="arithmetic" k2="1" k3="-.5"/>"##, ["......", ".rr...", ".rr...", "......"]),
            (##"<feComposite in2="SourceGraphic" operator="arithmetic" k4="1" x="0" y="0" width="3" height="1"/>"##, ["WWW...", "......", "......", "......"]),
            (##"<feFlood flood-color="red" x="3" y="0" width="1" height="1"/><feOffset x="3" y="0" width="3" height="2"/><feTile/>"##, [".R.R..", "......", ".R.R..", "......"]),
            (##"<feFlood flood-color="red" x="0" y="0" width="1" height="1" result="a"/><feFlood flood-color="blue" x="2" y="0" width="1" height="1" result="b"/><feMerge><feMergeNode in="a"/><feMergeNode in="b"/></feMerge>"##, ["R.B...", "......", "......", "......"]),
            (##"<feFlood flood-color="red" result="a"/><feMerge x="0" y="0" width="1" height="1"><feMergeNode/><feMergeNode in="a"/></feMerge>"##, ["R.....", "......", "......", "......"]),
            (##"<feDropShadow x="3" y="0" width="2" height="3" dx="2" dy="0" stdDeviation="0" flood-color="blue"/>"##, ["......", "...BB.", "...BB.", "......"]),
            (##"<feFlood flood-color="red" x="1.5" y="0" width="0" height="4"/>"##, ["......", "......", "......", "......"]),
        ] { try check(filter(steps) + red, rows) }
        try check(filter(String(repeating: "<feOffset dx=\".5\"/>", count: 4)) + ##"<rect x="-1" width="2" height="1" fill="red" filter="url(#f)"/>"##, ["<50000050><9f00009f><9f00009f><50000050><10000010>.", "......", "......", "......"])
        try check(filter(##"<feMorphology operator="dilate" radius="1 0"/>"##) + ##"<g transform="scale(2)"><rect x="1" width="1" height="1" fill="red" filter="url(#f)"/></g>"##, ["RRRRRR", "RRRRRR", "......", "......"])
        try check(filter(##"<feDropShadow dx=".5" dy=".5" stdDeviation="0" flood-color="blue"/>"##, ##"primitiveUnits="objectBoundingBox" width="2" height="2""##) + red, ["......", ".RR...", ".RRB..", "..BB.."])
        try check(filter(##"<feOffset dx="1"/>"##) + red.replacingOccurrences(of: "fill", with: "opacity=\".5\" fill"), ["......", "..rr..", "..rr..", "......"])
        try check(filter(##"<feFlood flood-color="red"/>"##, "") + ##"<rect x="2" y="1" width="2" height="2" filter="url(#f)"/>"##, [String](repeating: ".RRRR.", count: 4))
        try check(filter(##"<feFlood flood-color="red" x="-9" y="0" width="99" height="1"/>"##, ##"x="1.9995" y="0" width="1.001" height="4" filterUnits="userSpaceOnUse""##) + red, ["..R...", "......", "......", "......"])
        try check(filter(##"<feMorphology operator="dilate" radius=".6 0"/>"##) + ##"<g filter="url(#f)"><rect x="2" width="1" height="3" fill="red" fill-opacity=".5"/><rect x="3" width="1" height="3" fill="red"/></g>"##, [".rRRR.", ".rRRR.", ".rRRR.", "......"])
        try check(filter(##"<feOffset dx=".5" dy=".25"/>"##, ##"primitiveUnits="objectBoundingBox" x="-1" y="-1" width="3" height="3""##) + ##"<rect x="1" width="2" height="4" fill="red" filter="url(#f)"/>"##, ["......", "..RR..", "..RR..", "..RR.."])
    }

    func testAShadowOfADrawingProgramHasExactPixels() throws {
        let shadow = ##"<feFlood flood-opacity="0" result="BackgroundImageFix"/><feColorMatrix in="SourceAlpha" values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 127 0" result="hardAlpha"/><feOffset dx="1" dy="1"/><feComposite in2="hardAlpha" operator="out"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0.5 0"/><feBlend in2="BackgroundImageFix" result="drop"/><feBlend in="SourceGraphic" in2="drop" result="shape"/>"##
        try check(filter(shadow) + ##"<g filter="url(#f)"><rect x="1" width="2" height="2" fill="red"/></g>"##, [".RR...", ".RRb..", "..bb..", "......"])
        let inner = ##"<feColorMatrix in="SourceAlpha" values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 127 0" result="hardAlpha"/><feOffset dy="1"/><feComposite in2="hardAlpha" operator="arithmetic" k2="-1" k3="1"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0"/><feBlend in2="shape"/>"##
        try check(filter(shadow + inner) + ##"<g filter="url(#f)"><rect x="1" width="2" height="2" fill="red"/></g>"##, [".KK...", ".RRb..", "..bb..", "......"])
        try check(filter(##"<feDropShadow dx="1" dy="1" stdDeviation="0" flood-color="blue" flood-opacity=".5"/>"##) + ##"<rect x="1" width="2" height="2" fill="red" filter="url(#f)"/>"##, [".RR...", ".RRb..", "..bb..", "......"])
        try check(##"<rect x="1" width="2" height="2" fill="red" style="filter: drop-shadow(1px 1px rgba(0, 0, 255, .5))"/>"##, [".RR...", ".RRb..", "..bb..", "......"])
        try check(##"<rect x="-3" width="2" height="2" fill="red" filter="drop-shadow(blue 5px 1px 0)"/>"##, ["......", "..BB..", "..BB..", "......"])
        try check(##"<g transform="rotate(90)"><rect x="1" y="-3" width="1" height="2" fill="red" filter="drop-shadow(1px 1px blue)"/></g>"##, ["......", ".RR...", "BB....", "......"])
        try check(##"<g transform="scale(-1 1)"><rect x="-3" y="1" width="1" height="1" fill="red" filter="drop-shadow(1px 1px blue)"/></g>"##, ["......", "..R...", ".B....", "......"])
        for shadow in ["2px 1px 0", "currentcolor 2px 1px"] { try check("<rect width=\"2\" height=\"2\" color=\"lime\" fill=\"red\" filter=\"drop-shadow(\(shadow))\"/>", ["RR....", "RRGG..", "..GG..", "......"]) }
        for shadow in ["1px", "1px 1px bogus", "1px 1px 0 0", "red 1px 1px blue", "1px red 1px", ""] { try check("<rect width=\"2\" height=\"2\" fill=\"red\" filter=\"drop-shadow(\(shadow))\"/>", ["RR....", "RR....", "......", "......"]) }
        let window = ##" width="2" height="2" viewBox="0 0 1 1"><rect width="3" height="1" fill="red"/>"##
        try check("<svg filter=\"drop-shadow(.5px .5px blue)\"\(window)</svg>", ["RR....", "RRB...", ".BB...", "......"])
        try check(filter(##"<feOffset dx="1" dy=".5"/>"##) + "<symbol id=\"s\" filter=\"url(#f)\"\(window)</symbol><use href=\"#s\"/>", ["......", "..RR..", "..RR..", "......"])
        let half = filter(##"<feOffset/>"##) + ##"<mask id="m"><rect width="2" height="4" fill="#fff"/></mask><g filter="url(#f)" opacity=".5" mask="url(#m)"><rect width="4" height="2" fill="red"/><rect width="4" height="2" fill="blue"/></g>"##
        try check(half, ["bb....", "bb....", "......", "......"])
    }

    func testAFilterThatChangesNothingLeavesThePicture() throws {
        let same = filter("<feOffset/>", ##"x="-99" y="-99" width="200" height="200" filterUnits="userSpaceOnUse""##), marker = ##"<marker id="m" markerWidth="1" markerHeight="1" markerUnits="userSpaceOnUse" filter="drop-shadow(4px 1px lime)"><rect width="9" height="9" fill="red"/></marker>"##
        for shape in [##"<path d="M1 2h4" stroke="red" stroke-width="4"/>"##, ##"<path d="M0 3L3 2.5L0 2" fill="none" stroke="red" stroke-miterlimit="9"/>"##, ##"<path d="M-6 3L1 2.5L-6 2" fill="none" stroke="red" stroke-miterlimit="20"/>"##, ##"<g transform="scale(8)"><path d="M0 .5h1" stroke="red" stroke-linejoin="round"/></g>"##, ##"<text x="4" y="1" font-size="2" fill="red" rotate="180">a</text>"##, ##"<text x="-5" y="2" font-size="1" fill="red" stroke="red" stroke-width="12">a</text>"##, ##"<rect width="1" height="1" fill="red" filter="drop-shadow(4px 1px blue)"/>"##, marker + ##"<path d="M0 1h1" marker-end="url(#m)"/>"##] {
            XCTAssertEqual(try colors(same + "<g filter=\"url(#f)\">\(shape)</g>"), try colors(shape), shape)
        }
    }

    func testAnEffectOutsideOfThePictureReachesIt() throws {
        let region = ##"x="-6" y="-4" width="18" height="12" filterUnits="userSpaceOnUse""##, shape = ##"<rect x="-5" y="-3" width="3" height="2" fill="red" filter="url(#f)"/>"##
        for body in [##"<rect x="-3" width="3" height="4" fill="red" filter="blur(1px)"/>"##, filter(##"<feMorphology operator="dilate" radius="3"/>"##, region) + shape, filter(##"<feOffset x="-5" y="-3" width="4" height="3"/><feTile/>"##, region) + shape] {
            let picture = try colors(body), large = try colors(body, frame: "viewBox=\"-6 -4 18 12\"")
            XCTAssertEqual(picture, large[4 ..< 8].map { Array($0[6 ..< 12]) }, body)
            XCTAssertNotEqual(picture[0][0], "00000000", body)
        }
    }

    func testShortFormsAndStandardValues() throws {
        func picture(_ steps: String) throws -> [[String]] { try colors("<filter id=\"f\" x=\"-9\" y=\"-9\" width=\"99\" height=\"99\" filterUnits=\"userSpaceOnUse\">\(steps)</filter><rect width=\"2\" height=\"2\" fill=\"red\" fill-opacity=\".5\" filter=\"url(#f)\"/>") }
        XCTAssertEqual(try picture("<feDropShadow/>"), try picture(##"<feGaussianBlur in="SourceAlpha" stdDeviation="2"/><feOffset dx="2" dy="2" result="o"/><feFlood/><feComposite in2="o" operator="in"/><feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>"##))
        for (short, steps) in [("BLUR(1px)", ##"<feGaussianBlur stdDeviation="1" color-interpolation-filters="sRGB"/>"##), ("drop-shadow(1px 0 1px blue)", ##"<feDropShadow dx="1" dy="0" stdDeviation="1" flood-color="blue" color-interpolation-filters="sRGB"/>"##)] {
            XCTAssertEqual(try colors("<rect width=\"2\" height=\"2\" fill=\"red\" fill-opacity=\".5\" filter=\"\(short)\"/>"), try picture(steps), short)
            XCTAssertEqual(try colors("<g transform=\"scale(2)\"><rect width=\"1\" height=\"1\" fill=\"red\" fill-opacity=\".5\" filter=\"\(short.replacingOccurrences(of: "1px", with: ".5px"))\"/></g>"), try picture(steps), short)
        }
        let halves = ##"<g filter="url(#f)"><rect x="-9" y="-9" width="99" height="99"/><rect x="3" y="-9" width="99" height="99" fill="#fff"/></g>"##
        XCTAssertEqual(try colors("<filter id=\"f\" x=\"-9\" y=\"-9\" width=\"99\" height=\"99\" filterUnits=\"userSpaceOnUse\"><feGaussianBlur stdDeviation=\"1\"/></filter>" + halves)[0].map { $0.prefix(2) }, ["0e", "44", "95", "da", "f8", "ff"])
        try check(##"<g transform="rotate(90) scale(2)"><rect y="-2" width="1" height="1" fill="red" filter="drop-shadow(1px 1px blue)"/></g>"##, ["..RR..", "..RR..", "BB....", "BB...."])
    }

    func testBlurHasExactLevels() throws {
        func levels(_ size: String, _ width: Int = 1) throws -> [Int] {
            try colors("<filter id=\"f\" x=\"0\" y=\"0\" width=\"15\" height=\"5\" filterUnits=\"userSpaceOnUse\"\(Self.plain)><feGaussianBlur stdDeviation=\"\(size)\"/></filter><rect x=\"7\" width=\"\(width)\" height=\"5\" filter=\"url(#f)\"/>", frame: "viewBox=\"0 0 15 5\"")[2].compactMap { Int($0.suffix(2), radix: 16) }
        }
        XCTAssertEqual(try levels("0 0"), [0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(try levels("1 0"), [0, 0, 0, 0, 1, 14, 62, 102, 62, 14, 1, 0, 0, 0, 0])
        XCTAssertEqual(try levels("2 0"), [0, 0, 3, 10, 19, 32, 41, 45, 41, 32, 19, 10, 3, 0, 0])
        XCTAssertEqual(try levels("0 1").map { $0 > 0 }, (0 ..< 15).map { $0 == 7 })
        XCTAssertEqual(try levels("-1"), try levels("0"))
        XCTAssertEqual(try levels("1000000"), [Int](repeating: 0, count: 15))
    }

    func testColorsOfAFilterFollowTheirSpace() throws {
        func result(_ steps: String, _ fill: String = "#4080c0", space: String = "sRGB") throws -> String {
            try color("<filter id=\"f\" x=\"0\" y=\"0\" width=\"1\" height=\"1\" color-interpolation-filters=\"\(space)\">\(steps)</filter><rect width=\"1\" height=\"1\" fill=\"\(fill)\" filter=\"url(#f)\"/>")
        }
        XCTAssertEqual(try result(##"<feColorMatrix values="0 1 0 0 0 0 0 1 0 0 1 0 0 0 0 0 0 0 1 0"/>"##), "80c040ff")
        XCTAssertEqual(try result(##"<feColorMatrix values="1 2 3"/>"##), "4080c0ff")
        XCTAssertEqual(try result(##"<feColorMatrix type="saturate" values="0"/>"##), "777777ff")
        XCTAssertEqual(try result(##"<feColorMatrix type="saturate"/>"##), "4080c0ff")
        XCTAssertEqual(try result(##"<feColorMatrix type="hueRotate" values="90"/>"##), "c05caeff")
        XCTAssertEqual(try result(##"<feColorMatrix values="0 1 0 0 0 0 0 1 0 0 1 0 0 0 0 0 0 0 1 0"/>"##, "#4080c080"), "40602080")
        XCTAssertEqual(try result(##"<feColorMatrix values="1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 127 0"/>"##), "4080c0ff")
        XCTAssertEqual(try result(##"<feColorMatrix type="luminanceToAlpha"/>"##), "00000077")
        XCTAssertEqual(try result(##"<feComponentTransfer><feFuncR type="table" tableValues="1 0"/><feFuncG type="discrete" tableValues="0 1"/><feFuncB type="linear" slope=".5" intercept=".25"/></feComponentTransfer>"##), "bfffa0ff")
        XCTAssertEqual(try result(##"<feComponentTransfer><feFuncR type="gamma" exponent="2"/><feFuncA type="linear" slope="0" intercept="1"/></feComponentTransfer>"##, "#80808080"), "408080ff")
        XCTAssertEqual(try result(##"<feComponentTransfer><feFuncR type="linear" slope="0"/><feFuncR type="gamma" amplitude=".5" exponent="2" offset=".25"/></feComponentTransfer>"##), "4880c0ff")
        let mix = ##"<feFlood flood-color="#fff" flood-opacity=".5"/><feComposite in2="SourceGraphic"/>"##
        XCTAssertEqual(try result(mix, "#000"), "808080ff")
        for space in ["linearRGB", "auto", "bogus"] { XCTAssertEqual(try result(mix, "#000", space: space), "bcbcbcff", space) }
        XCTAssertEqual(try color("<g color-interpolation-filters=\"sRGB\"><filter id=\"f\">\(mix)</filter></g><rect width=\"1\" height=\"1\" filter=\"url(#f)\"/>"), "808080ff")
        for (steps, expected) in [(##"<feFlood flood-color="#4080c0"/>"##, "4080c0ff"), ("<feOffset/>", "20406080")] { XCTAssertEqual(try result(steps, "#4080c080", space: "linearRGB"), expected, steps) }
        for (mode, expected) in [("normal", "ff8000ff"), ("multiply", "404000ff"), ("screen", "ffc0c0ff"), ("darken", "408000ff"), ("lighten", "ff80c0ff"), ("overlay", "808081ff"), ("difference", "bf00c0ff"), ("exclusion", "bf7fc0ff"), ("color-dodge", "ffffc0ff"), ("color-burn", "400200ff"), ("soft-light", "808091ff"), ("bogus", "ff8000ff"), ("hue", "a86828ff"), ("saturation", "158affff"), ("color", "c26200ff"), ("luminosity", "64a4e4ff")] {
            XCTAssertEqual(try result("<feFlood flood-color=\"#ff8000\"/><feBlend in2=\"SourceGraphic\" mode=\"\(mode)\"/>"), expected, mode)
        }
        for (mode, expected) in [("hard-light", "ff9100ff"), ("soft-light", "003cffff"), ("color-dodge", "0082ffff"), ("color-burn", "0000ffff"), ("Multiply", "001800ff")] {
            XCTAssertEqual(try result("<feFlood flood-color=\"#ffc000\"/><feBlend in2=\"SourceGraphic\" mode=\"\(mode)\"/>", "#0020ff"), expected, mode)
        }
        XCTAssertEqual(try result(##"<feFlood flood-color="#808080"/><feBlend in2="SourceGraphic" mode="hue"/>"##), "747474ff")
        XCTAssertEqual(try result(##"<feFlood flood-opacity="0" result="a"/><feFlood flood-color="red"/><feBlend in2="a" mode="multiply"/>"##), "ff0000ff")
        XCTAssertEqual(try result(##"<feFlood flood-opacity="0"/><feBlend in2="SourceGraphic" mode="multiply"/>"##), "4080c0ff")
        for step in ["<feColorMatrix values=\"0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 1\"/>", "<feComponentTransfer><feFuncA type=\"linear\" intercept=\"1\"/></feComponentTransfer>"] {
            try check(filter(step, "x=\"0\" y=\"0\" width=\"3\" height=\"2\" filterUnits=\"userSpaceOnUse\"") + "<rect x=\"1\" width=\"1\" height=\"1\" fill=\"blue\" filter=\"url(#f)\"/>", ["KBK...", "KKK...", "......", "......"])
        }
        for (function, expected) in [("brightness(50%)", "204060ff"), ("contrast(0)", "808080ff"), ("invert(2)", "bf7f3fff"), ("opacity(.5)", "20406080"), ("grayscale(300%)", "777777ff"), ("saturate(2)", "0989ffff"), ("hue-rotate(90deg)", "c05caeff"), ("hue-rotate(100grad)", "c05caeff"), ("hue-rotate(1.5707963rad)", "c05caeff"), ("hue-rotate(.25turn)", "c05caeff"), ("sepia(0)", "4080c0ff"), ("sepia(2)", "a08e6fff"), ("invert(1) brightness(50%)", "604020ff"), ("none", "4080c0ff"), ("blur(3)", "4080c0ff"), ("blur(1px 1px)", "4080c0ff"), ("bogus(1)", "4080c0ff"), ("url(#none) invert(1)", "bf7f3fff")] {
            XCTAssertEqual(try color("<rect width=\"1\" height=\"1\" fill=\"#4080c0\" filter=\"\(function)\"/>"), expected, function)
        }
    }

    func testFiltersThatAreNotDrawnLeaveTheShape() throws {
        let red = [String](repeating: "RR....", count: 4), shape = ##"<rect width="2" height="4" fill="red" filter="url(#f)"/>"##, none = [String](repeating: "......", count: 4)
        try check(shape, red)
        try check(filter(##"<feTurbulence baseFrequency=".1"/><feComposite in2="SourceGraphic" operator="in"/>"##) + shape, red)
        try check(filter("<feBogus/><feOffset in=\"BackgroundImage\" dx=\"1\"/>", ##"x="0" y="0" width="2" height="1""##) + shape, red.map { ".RR" + $0.dropFirst(3) })
        try check(filter("") + shape, none)
        try check(filter("<feOffset/>", "width=\"0\"") + shape, none)
        try check(filter(##"<feFlood flood-color="red"/>"##, ##"x="0" y="0" width="2" height="4" filterUnits="userSpaceOnUse""##) + ##"<g filter="url(#f)"/>"##, red)
        try check(##"<clipPath id="c"><rect width="2" height="4" filter="opacity(0)"/></clipPath><rect width="6" height="4" fill="red" clip-path="url(#c)"/>"##, red)
    }

    func testPatternsRepeatTheirTile() throws {
        let tile = ##"<rect width="1" height="1" fill="red"/><rect x="1" y="1" width="1" height="1" fill="blue"/>"##, all = ##"<rect width="6" height="4" fill="url(#p)"/>"##, checks = ["R.R.R.", ".B.B.B", "R.R.R.", ".B.B.B"]
        func pattern(_ attributes: String, _ body: String = tile) -> String { "<pattern id=\"p\" \(attributes)>\(body)</pattern>" }
        let units = ##"width="2" height="2" patternUnits="userSpaceOnUse""##
        try check(pattern(units) + all, checks)
        try check(pattern(units + " x=\"1\" y=\"-1\"") + all, ["B.B.B.", ".R.R.R", "B.B.B.", ".R.R.R"])
        try check(pattern(##"width="33.33333%" height=".5""##) + all, checks)
        try check(pattern(##"width="1" height="1" patternContentUnits="objectBoundingBox""##, ##"<rect width=".5" height=".5" fill="red"/>"##) + all, ["RRR...", "RRR...", "......", "......"])
        try check(pattern(units + ##" patternTransform="scale(2 1)""##) + all, ["RR..RR", "..BB..", "RR..RR", "..BB.."])
        try check(pattern(units + ##" viewBox="0 0 4 4""##, ##"<rect width="2" height="4" fill="red"/>"##) + all, [String](repeating: "R.R.R.", count: 4))
        try check(pattern(units + ##" patternTransform="rotate(90)""##) + all, [".R.R.R", "B.B.B.", ".R.R.R", "B.B.B."])
        try check("<pattern id=\"q\" \(units)>\(tile)</pattern>" + pattern(##"href="#q" x="0""##, "") + ##"<path d="M0 1h6" stroke="url(#p)" stroke-width="2"/>"##, Array(checks.prefix(2)) + ["......", "......"])
        try check("<pattern id=\"q\" \(units)>\(tile)</pattern>" + pattern(##"width="3" height="4" patternUnits="userSpaceOnUse""##, ##"<rect width="2" height="4" fill="url(#q)"/>"##) + all, ["R..R..", ".B..B.", "R..R..", ".B..B."])
        try check(pattern(units) + ##"<g opacity=".5"><rect width="6" height="1" fill="url(#p)"/></g><rect y="1" width="6" height="1" fill="url(#p)" fill-opacity=".5"/>"##, ["r.r.r.", ".b.b.b", "......", "......"])
        for body in [pattern(units, ""), pattern("width=\"0\" height=\"1\""), pattern("width=\"-1\" height=\"1\""), pattern(units + " patternTransform=\"matrix(1 1 1 1 0 0)\""), pattern("href=\"#p\" width=\"1\" height=\"1\"", "")] { try check(body + all.replacingOccurrences(of: "url(#p)", with: "url(#p) blue"), [String](repeating: "BBBBBB", count: 4)) }
        try check(pattern(units + ##" patternContentUnits="objectBoundingBox""##, ##"<rect width=".5" height="1" fill="red"/>"##) + ##"<rect width="2" height="2" fill="url(#p)"/><rect x="2" width="4" height="2" fill="url(#p)"/>"##, ["R.RRRR", "R.RRRR", "......", "......"])
        try check(pattern(units + ##" patternContentUnits="objectBoundingBox" viewBox="0 0 8 8""##, ##"<rect width="50%" height="8" fill="red"/>"##) + all, [String](repeating: "R.R.R.", count: 4))
        try check(pattern(##"width="3" height="2" patternUnits="userSpaceOnUse" viewBox="0 0 1 1" preserveAspectRatio="xMaxYMin""##, ##"<rect width="1" height="1" fill="red"/>"##) + all, [String](repeating: ".RR.RR", count: 4))
        try check(pattern(##"width="9000" height="9000" patternUnits="userSpaceOnUse" display="none""##, ##"<rect width="9000" height="9000" fill="red"/>"##) + all, [String](repeating: "RRRRRR", count: 4))
        try check(pattern(units, ##"<rect width="2" height="2" fill="url(#p) red"/>"##) + all, [String](repeating: "RRRRRR", count: 4))
    }

    func testEmbeddedPicturesAreDrawn() throws {
        var asked: [Data] = []
        let reader: SvgPictureReader = { file, allows in
            asked.append(file)
            guard file.first == 1, allows(4) else { return nil }
            return SvgRasterImage(width: 2, height: 2, bytesPerRow: 8, pixels: [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 0, 0, 0, 0])
        }
        func image(_ attributes: String, link: String = "data:image/png;base64,AQ==") -> String { "<image href=\"\(link)\" \(attributes)/>" }
        for head in ["data:image/png;base64,", "data:image/png; base64 ,"] { try check(image("width=\"4\" height=\"4\" image-rendering=\"pixelated\"", link: head + "AQ=="), ["RRGG..", "RRGG..", "BB....", "BB...."], reader: reader) }
        try check(image("width=\"6\" height=\"4\" image-rendering=\"pixelated\""), [".RRGG.", ".RRGG.", ".BB...", ".BB..."], reader: reader)
        try check(image("width=\"6\" height=\"4\" preserveAspectRatio=\"none\" image-rendering=\"pixelated\""), ["RRRGGG", "RRRGGG", "BBB...", "BBB..."], reader: reader)
        try check(image("width=\"4\" height=\"2\" preserveAspectRatio=\"xMidYMin slice\" image-rendering=\"pixelated\""), ["RRGG..", "RRGG..", "......", "......"], reader: reader)
        try check(image("x=\"1\" y=\"1\""), ["......", ".RG...", ".B....", "......"], reader: reader)
        try check(image("height=\"4\" opacity=\".5\" image-rendering=\"pixelated\"", link: " data:;base64,A Q\n").replacingOccurrences(of: "\"4\"", with: "\"2\""), ["r<00800080>....", "b.....", "......", "......"], reader: reader)
        try check(image("width=\"2\" height=\"2\"", link: "data:image/png,%01"), ["RG....", "B.....", "......", "......"], reader: reader)
        try check(##"<clipPath id="c"><rect width="1" height="4"/></clipPath><g clip-path="url(#c)">"## + image("width=\"2\" height=\"2\"") + "</g>", ["R.....", "B.....", "......", "......"], reader: reader)
        try check("<pattern id=\"p\" width=\"1\" height=\"1\" patternContentUnits=\"objectBoundingBox\"><use href=\"#i\" transform=\"scale(.5)\"/></pattern><defs>" + image("id=\"i\" width=\"2\" height=\"2\" image-rendering=\"pixelated\"") + "</defs><rect width=\"4\" height=\"4\" fill=\"url(#p)\"/>", ["RRGG..", "RRGG..", "BB....", "BB...."], reader: reader)
        XCTAssertEqual(asked.count, 10)
        for link in ["picture.png", "file:///etc/hosts", "http://127.0.0.1/a.png", "//a/b.png", "data:image/png;base64", "#i", ""] { try check(image("width=\"4\" height=\"4\"", link: link), [String](repeating: "......", count: 4), reader: reader) }
        XCTAssertEqual(asked.count, 10)
        try check(image("width=\"4\" height=\"4\"", link: "data:,x") + "<rect width=\"1\" height=\"4\" fill=\"red\"/>", [String](repeating: "R.....", count: 4), reader: reader)
        try check(image("width=\"4\" height=\"4\""), [String](repeating: "......", count: 4))
        for (width, size) in [("9", 9), ("1e6", 6), ("1e38", 6)] { XCTAssertEqual(SvgColorPicture(file("<rect width=\"6\" height=\"4\"/>" + image("width=\"\(width)\" height=\"2\""), ""), reader: reader)?.size, CGSize(width: size, height: 4)) }
        XCTAssertEqual(SvgColorPicture(file(image("width=\"9000\" height=\"2\""), ""), reader: reader)?.size, CGSize(width: 9000, height: 2))
        let large: SvgPictureReader = { _, allows in allows(1 << 25) ? SvgRasterImage(width: 1, height: 1, bytesPerRow: 4, pixels: [255, 255, 255, 255]) : nil }
        try check(image("width=\"4\" height=\"4\""), [String](repeating: "......", count: 4), reader: large)
        let small = try colors(image("width=\"1\" height=\"1\" preserveAspectRatio=\"none\""), frame: "viewBox=\"0 0 1 1\"") { _, _ in SvgRasterImage(width: 5, height: 4, bytesPerRow: 20, pixels: (0 ..< 20).flatMap { $0 % 2 == 0 ? [255, 255, 255, 255] : [0, 0, 0, 255] }) }
        XCTAssertEqual(small, [["808080ff"]])
        let again = try colors("<defs><image id=\"i\" width=\"8\" height=\"1\" preserveAspectRatio=\"none\" href=\"data:,\"/></defs><use href=\"#i\" transform=\"scale(.001 1)\"/><use href=\"#i\" x=\"8\" transform=\"scale(.25 1)\"/>", frame: "viewBox=\"0 0 6 1\"") { _, _ in SvgRasterImage(width: 8, height: 1, bytesPerRow: 32, pixels: (0 ..< 8).flatMap { $0 % 4 == 2 ? [255, 255, 255, 255] : [0, 0, 0, 255] }) }
        XCTAssertEqual(again[0][2 ... 3], ["404040ff", "404040ff"])
        let inks: [Character: [UInt8]] = ["R": [0, 0, 255, 255], "G": [0, 255, 0, 255], "B": [255, 0, 0, 255], "K": [0, 0, 0, 255], "W": [255, 255, 255, 255]]
        let letters: SvgPictureReader = { file, _ in
            let rows = String(decoding: file, as: UTF8.self).split(separator: "/")
            return SvgRasterImage(width: rows[0].count, height: rows.count, bytesPerRow: rows[0].count * 4, pixels: rows.joined().flatMap { inks[$0] ?? [] })
        }
        for (attributes, link, rows) in [("width=\"4\"", "RG", ["R<bf4000ff><40bf00ff>G.."]), ("width=\"4\" opacity=\".5\"", "RG", ["r<60200080><20600080><00800080>.."]), ("width=\"1\"", "WKK", ["<404040ff>....."]), ("width=\"2\"", "WWWWKKKK", ["WK...."]), ("width=\"2\" image-rendering=\"pixelated\"", "WWKKKKKK", ["KK...."]), ("width=\"4\" visibility=\"hidden\"", "RG", ["......"])] {
            XCTAssertEqual(try colors(image("height=\"1\" preserveAspectRatio=\"none\" \(attributes)", link: "data:," + link), frame: "viewBox=\"0 0 6 1\"", reader: letters).map { $0.map { Self.letters[$0] ?? "<\($0)>" }.joined() }, rows, attributes)
        }
        try check(image("y=\"1\" width=\"2\" height=\"2\" preserveAspectRatio=\"xMidYMid slice\" image-rendering=\"crisp-edges\"", link: "data:,RR/GG/BB/KK"), ["......", "GG....", "BB....", "......"], reader: letters)
        try check("<g opacity=\".5\">\(image("width=\"1\" height=\"1\"", link: "data:,R"))\(image("width=\"1\" height=\"1\"", link: "data:,B"))</g>", ["b.....", "......", "......", "......"], reader: letters)
        for (side, look) in [("width", "crisp-edges"), ("height", "optimizeSpeed")] { try check(image("\(side)=\"4\" image-rendering=\"\(look)\"", link: "DATA:;BASE64,AQ==").replacingOccurrences(of: "href", with: "xlink:href"), ["RRGG..", "RRGG..", "BB....", "BB...."], reader: reader) }
        try check("<clipPath id=\"c\">" + image("width=\"2\" height=\"2\"") + ##"</clipPath><rect width="6" height="4" fill="red" clip-path="url(#c)"/>"##, [String](repeating: "......", count: 4), reader: reader)
        XCTAssertEqual(SvgColorPicture(file(image("", link: "data:,RGB/RGB"), ""), reader: letters)?.size, CGSize(width: 3, height: 2))
        let two: SvgPictureReader = { _, allows in allows(9_000_000) ? SvgRasterImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 255, 255]) : nil }
        try check(image("width=\"1\" height=\"1\"") + image("x=\"1\" width=\"1\" height=\"1\""), ["R.....", "......", "......", "......"], reader: two)
    }

    func testTheRegionOfAMaskCutsAwayPixels() throws {
        let white = ##"<rect width="6" height="4" fill="#fff"/>"##, red = ##"<rect width="6" height="4" fill="red" mask="url(#m)"/>"##
        try check("<mask id=\"m\" maskUnits=\"userSpaceOnUse\" x=\"1\" y=\"1\" width=\"2\" height=\"50%\">\(white)</mask>" + red, ["......", ".RR...", ".RR...", "......"])
        try check("<mask id=\"m\" x=\".5\" y=\"0\" width=\".5\" height=\"1\">\(white)</mask>" + red, [String](repeating: "...RRR", count: 4))
        try check("<mask id=\"m\" width=\"0\">\(white)</mask>" + red, [String](repeating: "......", count: 4))
        try check("<mask id=\"m\">\(white)</mask>" + red, [String](repeating: "RRRRRR", count: 4))
        try check("<mask id=\"m\" x=\"0\" y=\"0\" width=\"1\" height=\"1\">\(white)</mask><rect x=\"2\" y=\"1\" width=\"2\" height=\"2\" fill=\"red\" stroke=\"blue\" stroke-width=\"2\" mask=\"url(#m)\"/>", ["......", "..BB..", "..BB..", "......"])
        let edges = [6, 9].map { SvgColorPicture(file("<mask id=\"m\" maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"\($0)\" height=\"\($0)\">\(white)</mask>" + red))?.image(scale: 1.2)?.pixels }
        XCTAssertNotNil(edges[0])
        try check(##"<svg x=".5" width="2" height="4"><rect x="-1" width="9" height="9" fill="red"/></svg>"##, [String](repeating: "rRr...", count: 4))
        XCTAssertEqual(edges[0], edges[1])
    }

    func testClipShapesOfAStyle() throws {
        func check(_ shape: String, _ rows: [String], line: UInt = #line) throws { try self.check("<rect width=\"6\" height=\"4\" fill=\"red\" style=\"clip-path: \(shape)\"/>", rows, line: line) }
        try check("inset(1px)", ["......", ".RRRR.", ".RRRR.", "......"])
        try check("inset(0 50% 25% 1px)", [".RR...", ".RR...", ".RR...", "......"])
        try check("polygon(0 0, 50% 0, 50% 100%, 0 100%)", [String](repeating: "RRR...", count: 4))
        try check("polygon(evenodd, 0 0, 6px 0, 6px 4px, 0 4px, 0 0, 1px 1px, 5px 1px, 5px 3px, 1px 3px, 1px 1px)", ["RRRRRR", "R....R", "R....R", "RRRRRR"])
        try check("circle(99px at left top)", [String](repeating: "RRRRRR", count: 4))
        try check("circle(0)", [String](repeating: "......", count: 4))
        try check("ellipse(99px 99px at 1px 100%)", [String](repeating: "RRRRRR", count: 4))
        let box = ##"<rect x="2" y="1" width="4" height="2" fill="red""##
        for (shape, path) in [("circle()", ##"<circle cx="4" cy="2" r="1"/>"##), ("circle(farthest-side at right 1px)", ##"<circle cx="6" cy="2" r="4"/>"##), ("CIRCLE(50% at 1px bottom)", ##"<circle cx="3" cy="3" r="1.5811388"/>"##), ("circle(1px at bottom left)", ##"<circle cx="2" cy="3" r="1"/>"##), ("circle(1px at left)", ##"<circle cx="2" cy="2" r="1"/>"##), ("circle(1px at top)", ##"<circle cx="4" cy="1" r="1"/>"##), ("circle(1px at top bottom)", ##"<rect width="6" height="4"/>"##), ("ellipse(1px 2px at center top)", ##"<ellipse cx="4" cy="1" rx="1" ry="2"/>"##), ("inset(0 1.5px 1px)", ##"<rect x="3.5" y="1" width="1" height="1"/>"##), ("inset(60%)", ""), ("inset(0 round 1px)", ##"<rect x="2" y="1" width="4" height="2" rx="1"/>"##), ("polygon(0 0, 100% 50%, 50% 100%)", ##"<path d="M2 1L6 2L4 3"/>"##), ("circle(1px 1px)", ##"<rect width="6" height="4"/>"##), ("ellipse(1px)", ##"<rect width="6" height="4"/>"##), ("polygon(0 0, 100%, 50% 100%)", ##"<rect width="6" height="4"/>"##)] {
            XCTAssertEqual(try colors(box + " style=\"clip-path: \(shape)\"/>"), try colors("<clipPath id=\"c\">\(path)</clipPath>" + box + " clip-path=\"url(#c)\"/>"), shape)
        }
        for shape in ["bogus(1)", "circle(-1px)", "polygon(1px)", "inset()", "none", "circle", "path('M0 0')"] { try check(shape, [String](repeating: "RRRRRR", count: 4)) }
    }

    func testBlendModesOfGroups() throws {
        let red = ##"<rect width="6" height="4" fill="red"/>"##
        try check(red + ##"<rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/><rect x="2" width="2" height="4" fill="lime" style="mix-blend-mode:screen"/>"##, [String](repeating: "KK<ffff00ff><ffff00ff>RR", count: 4))
        for group in ["style=\"isolation:isolate\"", "style=\"clip-path:inset(0)\"", "clip-path=\"url(#c)\""] {
            try check(red + "<clipPath id=\"c\"><rect width=\"2\" height=\"4\"/></clipPath><g \(group)>" + ##"<rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/></g>"##, [String](repeating: "GGRRRR", count: 4))
        }
        XCTAssertEqual(try colors(red + ##"<g opacity=".5"><rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/></g>"##), try colors(red + ##"<g opacity=".5"><rect width="2" height="4" fill="lime"/></g>"##))
        try check(red + ##"<g><rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/></g>"##, [String](repeating: "KKRRRR", count: 4))
        try check(red + ##"<g style="mix-blend-mode:difference"><rect width="3" height="4" fill="blue"/><rect width="2" height="4" fill="red"/></g>"##, [String](repeating: "KK<ff00ffff>RRR", count: 4))
        try check(##"<rect width="2" height="4" fill="lime" style="mix-blend-mode:multiply"/>"##, [String](repeating: "GG....", count: 4))
        try check(red + ##"<rect width="2" height="4" fill="lime" style="mix-blend-mode:screen;mix-blend-mode:bogus"/>"##, [String](repeating: "<ffff00ff><ffff00ff>RRRR", count: 4))
    }

    func testTextHasFilters() throws {
        func text(_ body: String, _ attributes: String) -> String { "<text font-size=\"1\" fill=\"red\" \(attributes)>\(body)</text>" }
        let move = filter(##"<feOffset dx="1" dy="1"/>"##), none = "......"
        try check(move + text("a b", ##"x="1" y="2" filter="url(#f)""##), [none, none, "..R.R.", none])
        try check(move + ##"<g filter="url(#f)"><rect width="1" height="1" fill="blue"/>"## + text("a", ##"x="2" y="1""##) + "</g>", [none, ".B.R..", none, none])
        try check(filter(##"<feOffset dx="1"/>"##, ##"x="0" y="0" width="1" height="1""##) + text("ab", ##"x="1" y="2" filter="url(#f)""##), [none, "..R...", none, none])
        try check(text("a b", ##"y="1" filter="drop-shadow(1px 1px blue)""##), ["R.R...", ".B.B..", none, none])
        try check(text("a", ##"x="-3" y="1" filter="drop-shadow(5px 1px blue)""##), [none, "..B...", none, none])
        try check(text("\u{1EBF}", ##"x="1" y="3" filter="drop-shadow(1px 1px blue)""##), [none, ".R....", ".RB...", "..B..."])
        try check(text("a", ##"x="3" y="2" rotate="180" filter="drop-shadow(-1px 1px blue)""##), [none, none, "..R...", ".B...."])
        try check(text("a", ##"x="1" y="3" stroke="red" stroke-width="2" filter="drop-shadow(2px 0 blue)""##), [none, "RRRBB.", "RRRBB.", "RRRBB."])
        try check(##"<g filter="drop-shadow(0 2px lime)">"## + text("a", ##"y="1" filter="drop-shadow(1px 0 blue)""##) + "</g>", ["RB....", none, "GG....", none])
        try check("<defs>" + text("a", ##"id="t" y="1""##) + ##"</defs><use href="#t" x="1" filter="drop-shadow(1px 1px blue)"/>"##, [".R....", "..B...", none, none])
        try check(##"<g transform="rotate(90)">"## + text("a", ##"x="1" y="-1" filter="drop-shadow(1px 1px blue)""##) + "</g>", [none, ".R....", "B.....", none])
        try check(filter(##"<feFlood flood-color="red"/>"##) + text("", ##"filter="url(#f)""##) + text("\u{5D0}", ##"y="1" filter="url(#f)""##), [String](repeating: none, count: 4))
    }

    func testMarkersHaveFilters() throws {
        func marker(_ body: String = "<rect width=\"9\" height=\"9\" fill=\"red\"/>", _ attributes: String = "") -> String { "<marker id=\"m\" markerWidth=\"2\" markerHeight=\"1\" markerUnits=\"userSpaceOnUse\" \(attributes)>\(body)</marker>" }
        let none = "......", shadow = ##"<path d="M1 1h1" marker-end="url(#m)" filter="drop-shadow(1px 1px blue)"/>"##
        try check(marker() + filter(##"<feOffset dx="1" dy="1"/>"##) + ##"<g filter="url(#f)"><path d="M0 0h2" marker-end="url(#m)"/></g>"##, [none, "...RR.", none, none])
        try check(marker() + shadow, [none, "..RR..", "...BB.", none])
        try check(marker("<rect x=\"1\" width=\"2\" height=\"1\" fill=\"red\"/>", "overflow=\"visible\"") + shadow, [none, "...RR.", "....BB", none])
        try check(marker("<rect width=\"1\" height=\"1\" fill=\"red\" filter=\"drop-shadow(1px 0 lime)\"/>") + shadow, [none, "..RG..", "...BB.", none])
        try check(marker(##"<text y="1" font-size="1" fill="red">a</text>"##, ##"orient="90""##) + ##"<path d="M3 1h1" marker-start="url(#m)" filter="drop-shadow(1px 1px blue)"/>"##, [none, "..R...", "...B..", none])
    }

    func testPaintServersOfTextAndMarkers() throws {
        let none = "......", stripes = ##"<rect width="1" height="9" fill="red"/><rect x="1" width="1" height="9" fill="blue"/></pattern>"##, boxes = ##"<pattern id="p" width=".5" height="1">"## + stripes, plain = ##"<pattern id="p" width="2" height="4" patternUnits="userSpaceOnUse">"## + stripes
        try check(boxes + ##"<text y="1" font-size="1" fill="url(#p)">ab c</text>"##, ["RB.B..", none, none, none])
        try check(boxes + ##"<text y="1" font-size="1" fill="lime">ab<tspan fill="url(#p)">cd</tspan></text>"##, ["GGRB..", none, none, none])
        try check(plain + ##"<text x="1" y="3" font-size="1" fill="none" stroke="url(#p)" stroke-width="2">a</text>"##, [none, "RBR...", "RBR...", "RBR..."])
        try check(plain + ##"<text y="1" font-size="1" fill="url(#p)" opacity=".5">ab</text><text y="2" font-size="1" fill="url(#none) lime">a</text>"##, ["rb....", "G.....", none, none])
        try check(plain + ##"<text x="1" y="1" font-size="1" fill="url(#p)" filter="drop-shadow(0 2px lime)">ab</text>"##, [".BR...", none, ".GG...", none])
        try check(##"<pattern id="p" width="2" height="2" patternUnits="userSpaceOnUse"><text y="1" font-size="1" fill="red">a</text></pattern><rect width="6" height="4" fill="url(#p)"/>"##, ["R.R.R.", none, "R.R.R.", none])
        let ramp = ##"<linearGradient id="g" x2="6" gradientUnits="userSpaceOnUse"><stop offset=".5" stop-color="red"/><stop offset=".5" stop-color="blue"/></linearGradient>"##
        for (paint, server) in [("fill", plain), ("stroke", plain), ("fill", ramp), ("stroke", ramp)] {
            let marker = "<marker id=\"m\" markerWidth=\"2\" markerHeight=\"1\" markerUnits=\"userSpaceOnUse\"><rect width=\"9\" height=\"9\" fill=\"context-\(paint)\"/></marker>"
            let line = "<path d=\"M1 1h1\" style=\"fill:none;\(paint):url(#\(server == plain ? "p" : "g"))\" stroke-width=\"0\" marker-end=\"url(#m)\""
            try check(server + marker + line + "/>", [none, "..RB..", none, none])
            try check(server + marker + line + " filter=\"drop-shadow(0 1px lime)\"/>", [none, "..RB..", "..GG..", none])
            try check(server + marker.replacingOccurrences(of: "<rect width=\"9\" height=\"9\"", with: "<rect width=\"2\" height=\"1\" filter=\"drop-shadow(0 1px lime)\"").replacingOccurrences(of: " id", with: " overflow=\"visible\" id") + line + "/>", [none, "..RB..", "..GG..", none])
        }
    }

    func testTextHasBlendModesMasksAndClipShapes() throws {
        let none = "......", red = "RRRRRR", field = ##"<rect width="6" height="4" fill="red"/>"##, white = ##"<rect width="6" height="4" fill="#fff"/>"##
        try check(field + ##"<text y="1" font-size="1" fill="lime" style="mix-blend-mode:multiply">ab</text><text y="2" font-size="1" fill="lime" style="mix-blend-mode:screen">a<tspan fill="blue">b</tspan></text>"##, ["KKRRRR", "<ffff00ff><ff00ffff>RRRR", red, red])
        try check(field + ##"<g style="isolation:isolate"><text y="1" font-size="1" fill="lime" style="mix-blend-mode:multiply">ab</text></g>"##, ["GGRRRR", red, red, red])
        try check(field + ##"<marker id="m" markerWidth="2" markerHeight="1" markerUnits="userSpaceOnUse"><rect width="9" height="9" fill="lime"/></marker><path d="M0 0h2" marker-end="url(#m)" style="mix-blend-mode:multiply"/>"##, ["RRKKRR", red, red, red])
        try check(##"<mask id="m" maskUnits="userSpaceOnUse" x="1" y="0" width="2" height="4"><text y="1" font-size="1" fill="#fff">abcd</text></mask><rect width="6" height="4" fill="red" mask="url(#m)"/>"##, [".RR...", none, none, none])
        try check("<mask id=\"m\" x=\".5\" y=\"0\" width=\".5\" height=\"1\">\(white)</mask>" + ##"<text y="1" font-size="1" fill="red" mask="url(#m)">abcd</text>"##, ["..RR..", none, none, none])
        try check(##"<text y="1" font-size="1" fill="red" style="clip-path:inset(0 50% 0 0)">abcd</text>"##, ["RR....", none, none, none])
        try check(##"<text x="1" y="3" font-size="1" fill="red" stroke="red" stroke-width="2" style="clip-path:inset(0 2px 0 0)" filter="drop-shadow(3px 0 blue)">ab</text>"##, [none, "RRR...", "RRR...", "RRR..."])
    }

    func testTextAndEffectsKeepTheirOwnLimits() throws {
        func image(_ body: String, work: Int = 1 << 18, bytes: Int = 1 << 28, line: UInt = #line) throws -> (rows: [[UInt8]], store: SvgStore) {
            let picture = try XCTUnwrap(SvgColorPicture(file("<g font-size=\"1\">\(body)</g>"), fonts: { _ in [BlockFont()] }), line: line), canvas = try XCTUnwrap(SvgRasterCanvas(size: picture.size, scale: 1, mostWork: work, mostBytes: bytes), line: line)
            let pixels = try XCTUnwrap(picture.image(on: canvas, scale: 1), line: line).pixels
            return ((0 ..< 4).map { Array(pixels[($0 * 24) ..< ($0 * 24 + 4)]) }, canvas.store)
        }
        let (red, blue, empty): ([UInt8], [UInt8], [UInt8]) = ([0, 0, 255, 255], [255, 0, 0, 255], [0, 0, 0, 0]), shadow = ##"filter="drop-shadow(0 1px blue)""##
        let text = "<g \(shadow)><text y=\"1\" fill=\"red\">a</text></g>", plain = ##"<text y="3" fill="red">a</text>"##, long = "<text x=\"9\" y=\"1\">\(String(repeating: "abcdef ", count: 2000))</text>", blurs = filter(String(repeating: "<feGaussianBlur stdDeviation=\"2\"/>", count: 20), ##"filterUnits="userSpaceOnUse" x="3" y="0" width="3" height="4""##) + String(repeating: "<rect x=\"3\" width=\"3\" height=\"4\" filter=\"url(#f)\"/>", count: 400)
        let both = try image(text + plain)
        XCTAssertEqual(both.rows, [red, blue, red, empty])
        XCTAssertGreaterThan(both.store.effects, 0)
        XCTAssertEqual(try image(text).store.aside, 0)
        XCTAssertEqual(try image(plain).store.effects, 0)
        let small = try image(text + plain, bytes: 0)
        XCTAssertEqual(small.rows, [red, empty, red, empty])
        XCTAssertGreaterThan(small.store.aside, both.store.aside)
        let afterText = try image(long + long + text + plain)
        XCTAssertEqual(afterText.rows, [red, blue, empty, empty])
        XCTAssertFalse(afterText.store.hasRoomAside)
        let afterEffects = try image(blurs + text + plain)
        XCTAssertEqual(afterEffects.rows, [red, empty, red, empty])
        XCTAssertFalse(afterEffects.store.hasEffects)
    }

    func testTheDeepestEffectsNeedLittleStack() {
        func nested(_ open: String, _ inner: String, _ close: String, _ count: Int = 60) -> String { String(repeating: open, count: count) + inner + String(repeating: close, count: count) }
        func chain(_ count: Int = 30, _ link: (Int) -> String) -> String { (0 ..< count).map(link).joined() }
        func patterns(_ count: Int) -> String {
            chain(count + 1) { "<pattern id=\"p\($0)\" width=\"2\" height=\"2\" patternUnits=\"userSpaceOnUse\"><rect width=\"2\" height=\"2\" " + ($0 == count ? "fill=\"red\"/></pattern>" : "fill=\"url(#p\($0 + 1))\" stroke=\"url(#p\($0 + 1))\" \(shadow)/></pattern>") }
        }
        let shadow = "filter=\"drop-shadow(0 0 red)\"", part = "<rect width=\"6\" height=\"4\" fill=\"red\"/>"
        let bodies = [
            nested("<svg width=\"6\" height=\"4\" style=\"mix-blend-mode:multiply;clip-path:circle(9px)\" \(shadow)>", part, "</svg>"),
            patterns(30) + "<rect width=\"6\" height=\"4\" fill=\"url(#p0)\"/>",
            chain { "<mask id=\"a\($0)\" x=\"0\" width=\".9\"><rect width=\"6\" height=\"4\" fill=\"#fff\" mask=\"url(#a\($0 + 1))\" \(shadow)/></mask>" } + "<rect width=\"6\" height=\"4\" fill=\"red\" mask=\"url(#a0)\"/>",
            chain { "<marker id=\"a\($0)\"><path d=\"M0 .5h1\" stroke=\"context-stroke\" marker-start=\"url(#a\($0 + 1))\" \(shadow)/></marker>" } + "<path d=\"M0 .5h6\" stroke=\"red\" marker-start=\"url(#a0)\"/>",
            patterns(24) + "<marker id=\"m\" markerWidth=\"9\" markerHeight=\"9\" fill=\"url(#p0)\"><rect width=\"6\" height=\"4\"/><text y=\"1\" font-size=\"1\">a</text></marker>" + nested("<g style=\"mix-blend-mode:multiply\" \(shadow)>", "<path d=\"M0 0h1\" stroke=\"red\" marker-start=\"url(#m)\"/>", "</g>", 9),
        ]
        let files = bodies.map { file($0) }, done = expectation(description: "drawn")
        let thread = Thread {
            for (index, data) in files.enumerated() { XCTAssertEqual(SvgColorPicture(data, fonts: { _ in [BlockFont()] })?.image(scale: 1)?.pixels.prefix(4), [0, 0, 255, 255], "\(index)") }
            done.fulfill()
        }
        thread.stackSize = 1 << 19
        thread.start()
        wait(for: [done], timeout: 60)
    }

    func testAPictureNeverGetsLostBecauseOfItsEffects() throws {
        func image(_ body: String, _ frame: String, work: Int = 1 << 24, bytes: Int = 1 << 28, reader: SvgPictureReader? = nil, line: UInt = #line) throws -> (levels: [UInt8], effects: Int) {
            let picture = try XCTUnwrap(SvgColorPicture(file(body, frame), reader: reader), line: line), canvas = try XCTUnwrap(SvgRasterCanvas(size: picture.size, scale: 1, mostWork: work, mostBytes: bytes), line: line)
            return try (XCTUnwrap(picture.image(on: canvas, scale: 1), line: line).pixels, canvas.store.effects)
        }
        let shadow = ##" fill="lime" style="filter:drop-shadow(4px 4px red)"/>"##, cards = (0 ..< 400).map { "<rect x=\"\($0 % 20 * 10)\" y=\"\($0 / 20 * 10)\" width=\"6\" height=\"6\"\(shadow)" }.joined()
        func alpha(_ levels: [UInt8], _ x: Int, _ y: Int, _ width: Int) -> [UInt8] { Array(levels[((y * width + x) * 4) ..< ((y * width + x) * 4 + 4)]) }
        let (lime, red, empty): ([UInt8], [UInt8], [UInt8]) = ([0, 255, 0, 255], [0, 0, 255, 255], [0, 0, 0, 0])
        for (work, last) in [(1 << 24, red), (1 << 16, empty)] {
            let (levels, effects) = try image(cards, "viewBox=\"0 0 200 200\"", work: work)
            XCTAssertEqual([alpha(levels, 2, 2, 200), alpha(levels, 7, 7, 200), alpha(levels, 192, 192, 200), alpha(levels, 197, 197, 200)], [lime, red, lime, last])
            XCTAssertLessThan(effects, 400_000)
        }
        let card = ##"<rect x="20" y="20" width="60" height="60""## + shadow
        for (bytes, isShown) in [(1 << 28, true), (120_000, true), (20000, false), (0, false)] {
            let levels = try image(card, "viewBox=\"0 0 100 100\"", bytes: bytes).levels
            XCTAssertEqual([alpha(levels, 50, 50, 100), alpha(levels, 81, 81, 100), alpha(levels, 90, 90, 100)], [lime, isShown ? red : empty, empty], "\(bytes)")
        }
        for body in [##"<pattern id="p" width="9" height="9" patternUnits="userSpaceOnUse"><rect width="9" height="9" fill="red"/></pattern><rect width="100" height="100" fill="url(#p) lime"/>"##, ##"<g style="mix-blend-mode:multiply"><rect width="100" height="100" fill="lime"/></g>"##, ##"<rect width="100" height="100" fill="lime" style="clip-path:circle(1px)"/>"##, ##"<mask id="m" x="0" y="0" width=".95" height="1"><rect width="100" height="100" fill="#fff"/></mask><rect width="100" height="100" fill="lime" mask="url(#m)"/>"##] {
            XCTAssertEqual(try alpha(image(body, "viewBox=\"0 0 100 100\"", bytes: 0).levels, 90, 90, 100), lime, body)
        }
        let step = "<filter id=\"f\"\(Self.plain)><feColorMatrix type=\"saturate\"/></filter>"
        let page = try image(step + ##"<rect x="-30" y="-30" width="200" height="200" fill="red" filter="url(#f)"/>"##, "viewBox=\"0 0 101 101\"", bytes: 100_000).levels
        XCTAssertEqual([alpha(page, 50, 50, 101), alpha(page, 100, 50, 101), alpha(page, 50, 100, 101)], [red, red, red])
        let square: SvgPictureReader = { _, allows in allows(1600) ? SvgRasterImage(width: 40, height: 40, bytesPerRow: 160, pixels: [UInt8](repeating: 255, count: 6400)) : nil }
        let group = try image(step + ##"<g filter="url(#f)"><rect width="100" height="50" fill="red"/><image y="50" width="100" height="50" preserveAspectRatio="none" href="data:,"/></g>"##, "viewBox=\"0 0 100 100\"", bytes: 50_000, reader: square).levels
        XCTAssertEqual([alpha(group, 50, 25, 100), alpha(group, 50, 75, 100)], [red, [255, 255, 255, 255]])
        let area = ##"width="100" height="100" patternUnits="userSpaceOnUse"><rect width="100" height="100" fill="red"/></pattern>"##, two = "<pattern id=\"p\" \(area)<pattern id=\"q\" \(area)" + ##"<rect width="100" height="50" fill="url(#p)"/><rect y="50" width="100" height="50" fill="url(#q)"/>"##
        XCTAssertEqual(try [2, 90].map { alpha(try image(two, "viewBox=\"0 0 100 100\"", bytes: 100_000).levels, 2, $0, 100) }, [red, red])
        let narrow = "<filter id=\"f\">" + String(repeating: "<feMorphology radius=\".5\"/>", count: 20) + ##"</filter><rect width="100" height="100" fill="red" filter="url(#f)"/>"##
        XCTAssertEqual(try alpha(image(narrow, "viewBox=\"0 0 100 100\"", bytes: 450_000).levels, 2, 50, 100), empty)
        let photo: SvgPictureReader = { _, _ in SvgRasterImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 255, 255]) }, photos = String(repeating: ##"<image width="60" height="40" preserveAspectRatio="none" href="data:,"/>"##, count: 6)
        for work in stride(from: 500, through: 6000, by: 250) {
            for (body, colors) in [(##"<rect width="60" height="40" fill="lime"/><g opacity=".5">"## + photos + "</g>", [lime, [0, 128, 128, 255]]), (##"<pattern id="p" width="2.5" height="2" patternUnits="userSpaceOnUse"><rect width="3" height="2" fill="red"/></pattern><rect width="60" height="40" fill="url(#p)"/>"##, [empty, red])] {
                let canvas = try XCTUnwrap(SvgRasterCanvas(size: CGSize(width: 60, height: 40), scale: 1, mostWork: work)), levels = try XCTUnwrap(SvgColorPicture(file(body, "viewBox=\"0 0 60 40\""), reader: photo)?.image(on: canvas, scale: 1)).pixels
                XCTAssertTrue(colors.contains(Array(levels.prefix(4))) && levels.prefix(4) == levels.suffix(4), "\(work) \(levels.prefix(4)) \(levels.suffix(4))")
            }
        }
    }

    func testHostileEffectsStayWithinTheirLimits() throws {
        func chain(_ count: Int, _ link: (Int) -> String) -> String { (0 ..< count).map(link).joined() }
        let shape = ##"<rect width="6" height="4" fill="red" filter="url(#f)"/>"##, red = [String](repeating: "RRRRRR", count: 4), units = ##"width="2" height="2" patternUnits="userSpaceOnUse""##
        let plain = [
            filter(String(repeating: "<feGaussianBlur stdDeviation=\"2\"/>", count: 9000)) + shape,
            filter("<feMerge>" + String(repeating: "<feMergeNode in=\"SourceGraphic\"/>", count: 40000) + "</feMerge>") + shape,
            filter("<feComponentTransfer><feFuncR type=\"table\" tableValues=\"" + String(repeating: "0 1 ", count: 200_000) + "\"/></feComponentTransfer>") + String(repeating: shape, count: 20),
            "<g filter=\"" + String(repeating: "drop-shadow(1px 1px 9px red) ", count: 64) + "\">" + String(repeating: "<g/>", count: 9) + "</g>" + shape,
            "<pattern id=\"p\" \(units)>" + String(repeating: "<path d=\"M0 0h1v1z\"/>", count: 9000) + "</pattern><rect width=\"6\" height=\"4\" fill=\"url(#p) red\"/>",
            chain(99) { "<pattern id=\"p\($0)\" href=\"#p\($0 + 1)\"/>" } + String(repeating: "<path d=\"M0 0h1v1z\" fill=\"url(#p0) red\"/>", count: 900) + shape,
            String(repeating: "<g style=\"isolation:isolate\"><path d=\"M0 0h1v1z\"/></g>", count: 1500) + shape,
        ]
        for body in plain {
            let canvas = try XCTUnwrap(SvgRasterCanvas(size: CGSize(width: 6, height: 4), scale: 1, mostWork: 1 << 18)), image = SvgColorPicture(file(body))?.image(on: canvas, scale: 1)
            XCTAssertEqual(image?.pixels, [[UInt8]](repeating: [0, 0, 255, 255], count: 24).flatMap { $0 }, String(body.prefix(120)))
        }
        let small = ##"<rect width="6" height="4" fill="red"/>"##
        try check(chain(25) { "<pattern id=\"p\($0)\" \(units)><rect width=\"2\" height=\"2\" fill=\"url(#p\($0 + 1))\"/><rect width=\"2\" height=\"2\" fill=\"url(#p\($0 + 1))\"/></pattern>" } + "<pattern id=\"p25\" \(units)><rect width=\"2\" height=\"2\" fill=\"red\"/></pattern><rect width=\"6\" height=\"4\" fill=\"url(#p0)\"/>", red)
        try check("<pattern id=\"p\" \(units)><rect width=\"2\" height=\"2\" fill=\"url(#q)\"/></pattern><pattern id=\"q\" \(units)><rect width=\"2\" height=\"2\" fill=\"url(#p) red\"/></pattern><rect width=\"6\" height=\"4\" fill=\"url(#p)\"/>", red)
        for size in ["1e38", "-1e38", "nan", "1e999", "99999999999999999999", "1e-45"] {
            for step in ["<feGaussianBlur stdDeviation=\"\(size)\"/>", "<feOffset dx=\"\(size)\" dy=\"\(size)\"/>", "<feMorphology operator=\"dilate\" radius=\"\(size)\"/>", "<feFlood x=\"\(size)\" width=\"\(size)\"/><feTile/>", "<feComposite in2=\"SourceGraphic\" operator=\"arithmetic\" k1=\"\(size)\" k4=\"\(size)\"/>", "<feColorMatrix values=\"\(String(repeating: size + " ", count: 20))\"/>", "<feDropShadow dx=\"\(size)\" stdDeviation=\"\(size)\"/>"] {
                for units in ["", "primitiveUnits=\"objectBoundingBox\"", "filterUnits=\"userSpaceOnUse\" x=\"\(size)\" width=\"\(size)\""] { try check(filter(step, units) + shape + small, red) }
                let canvas = try XCTUnwrap(SvgRasterCanvas(size: CGSize(width: 6, height: 4), scale: 1, mostWork: 1 << 16))
                _ = SvgColorPicture(file(filter(step, "x=\"-1e30\" y=\"-1e30\" width=\"1e38\" height=\"1e38\"") + shape + shape.replacingOccurrences(of: "url(#f)", with: "blur(\(size))")))?.image(on: canvas, scale: 1)
            }
            try check("<pattern id=\"p\" x=\"\(size)\" width=\"\(size)\" height=\"\(size)\" patternTransform=\"scale(\(size))\"><rect width=\"2\" height=\"2\"/></pattern><rect width=\"6\" height=\"4\" fill=\"url(#p)\"/><mask id=\"m\" x=\"\(size)\" width=\"\(size)\">\(small)</mask><rect width=\"6\" height=\"4\" mask=\"url(#m)\"/><rect width=\"6\" height=\"4\" style=\"clip-path:circle(\(size) at \(size) 0)\" filter=\"drop-shadow(\(size) \(size) red)\"/>" + small, red)
        }
    }
}
