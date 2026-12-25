import Foundation
@testable import Svg
import SvgPlayback
import XCTest

final class SvgTests: XCTestCase {
    private func svg(_ body: String, _ frame: String = "viewBox=\"0 0 100 100\"") -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" \(frame)>\(body)</svg>".utf8)
    }

    private func pixels(_ image: SvgImage) throws -> [UInt8] {
        #if canImport(PlatformRasterMac)
        return [UInt8](try XCTUnwrap(image.dataProvider?.data) as Data)
        #else
        return image.pixels
        #endif
    }

    private func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) throws -> SvgColor {
        #if canImport(PlatformRasterMac)
        return try XCTUnwrap(CGColor(colorSpace: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), components: [red, green, blue, 1]))
        #else
        return SvgColor(red: red, green: green, blue: blue, alpha: 1)
        #endif
    }

    private func alpha(_ image: SvgImage?) throws -> [UInt8] {
        let bytes = try pixels(XCTUnwrap(image))
        return stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    }

    private func drawn(_ image: SvgImage?) throws -> CGRect {
        let image = try XCTUnwrap(image), values = try alpha(image), width = image.width
        let columns = (0 ..< width).filter { x in stride(from: x, to: values.count, by: width).contains { values[$0] > 127 } }
        let rows = (0 ..< image.height).filter { y in values[y * width ..< (y + 1) * width].contains { $0 > 127 } }
        guard let left = columns.first, let right = columns.last, let top = rows.first, let bottom = rows.last else { return .zero }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    func testPreparedCommandsAreThoseOfNanosvg() throws {
        let documents: [(name: String, text: String, count: Int, hash: UInt64, usesAngles: Bool)] = [
            ("lines and curves", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path d="M10 10L60 12h5v7H20V40l-4-4C1 2 3 4 5 6s7 8 9 10q3-4 8 2t6 6S70 60 80 20T90 30z"/></svg>"##, 330, 0xd369a42c9213382b, false),
            ("several parts", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path fill-rule="evenodd" d="M10 10h50v50H10zM20 20h30v30H20zm5 5 10 0 0 10"/></svg>"##, 248, 0xa206609a38e148cd, false),
            ("arcs", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path d="M10 40A30 20 30 0 1 70 40A30 20 -15 1 0 10 40a5 5 0 1 1 9 3a200 1 0 0 0 4 4a0 5 0 0 1 3 3"/></svg>"##, 321, 0x82573a1dae029ccc, true),
            ("numbers", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path d="M1e1.5-.25-3L+4 5.e0,6.25 7.123456789 1E-1l99999999999999999999 0 0.00000000000000000001 1"/></svg>"##, 146, 0x4bba5a82e1322201, false),
            ("commands with too few numbers", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><path d="M1 L 2 3 4 C1 2 3 L 9 9 b 5 6 e 7 z 3 4 L 5 6"/></svg>"##, 46, 0x842dc75dcef3a5bc, false),
            ("rounded rectangles", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><rect x="5" y="6" width="40" height="30" rx="9"/><rect width="20" height="20" ry="50" x="60"/><rect x="1" width="0" height="4"/></svg>"##, 452, 0x75c3ebfc753b4ca3, false),
            ("round shapes", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><circle cx="20" cy="20" r="12.5"/><ellipse cx="60" cy="40" rx="9" ry="20"/><circle r="-3"/></svg>"##, 374, 0x332dfc2f42b0d15b, false),
            ("lines and polygons", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><line x1="1" y1="2" x2="30" y2="40" stroke="red"/><polyline points="1,2 3,4 5,6 " stroke="#000" fill="none"/><polygon points="10 10 50 10 30 40 7"/></svg>"##, 239, 0x0e4b84e6ea01c825, false),
            ("transforms", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><g transform="translate(5) scale(1.5 0.5)"><path transform="rotate(30 10 20) skewX(10)" d="M0 0h10v10"/></g><g transform="matrix(1 .2 .3 1 4 5),skewY(5) rotate(-20)"><path d="M0 0h10v10z"/></g></svg>"##, 143, 0x7ac8d2402cf7e504, true),
            ("transform on a shape", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><rect x="1" width="5" height="5" transform="translate(1 0)"/></svg>"##, 105, 0x5330fd2dc129c886, false),
            ("styles", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><g style="fill:none; stroke : #123;stroke-width:3px"><path style="stroke-linecap:round;stroke-linejoin:bevel;stroke-miterlimit:2" d="M1 1h9"/></g><path opacity=".5" display="none" d="M1 1h9v9"/><path style="fill;opacity:0.3" d="M1 1h9v9"/></svg>"##, 119, 0x9c6b8693fd0cfc5b, false),
            ("units", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="50mm" height="40mm" viewBox="0 0 200 100"><g font-size="10"><rect x="1mm" y="1cm" width="10%" height="1in"/><rect x="2pt" y="1pc" width="2em" height="3ex"/></g></svg>"##, 202, 0xf3752e83e2b417bb, false),
            ("view box", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80" viewBox="5 6 50 20"><path d="M0 0h10v10z" stroke="#000"/></svg>"##, 154, 0xfa533f47b3266cdd, false),
            ("view box kept in proportion", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80" viewBox="5 6 50 20" preserveAspectRatio="xMidYMax meet"><path d="M0 0h10v10z" stroke="#000"/></svg>"##, 154, 0xebf8ea6bbff9dd69, false),
            ("view box that fills", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80" viewBox="5 6 50 20" preserveAspectRatio="xMaxYMid slice"><path d="M0 0h10v10z"/></svg>"##, 80, 0x8e613cffa3c18677, false),
            ("no size", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" ><path d="M5 5C5 50 90 60 40 2z"/><circle cx="50" cy="60" r="7"/></svg>"##, 177, 0x0bc0362ef7719d04, false),
            ("view box without a size", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0,0,33.5,21.25"><path d="M5 5h20v9z"/></svg>"##, 80, 0x27d5cd1008cef23e, false),
            ("gradients", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><defs><linearGradient id="a"><stop offset="0"/><stop offset="1"/></linearGradient><radialGradient id="b" xlink:href="#a"/><linearGradient id="empty"/></defs><rect width="9" height="9" fill="url(#b)" stroke="url(#missing)"/><rect width="8" height="8" fill="url(#empty)" stroke="url(#a)"/></svg>"##, 204, 0x6473131917cd5a4d, false),
            ("attributes in one quote and a comment", ##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="80"><!-- <rect/> --><title>a</title><path d='M1 1h5v5' fill = '#fff'/></svg>"##, 71, 0x4d9487a435ff2176, false),
        ]
        for document in documents {
            let bytes = try XCTUnwrap(prepareSvgImage(Data(document.text.utf8)), document.name)
            XCTAssertEqual(bytes.count, document.count, document.name)
            #if !os(Linux)
            if document.usesAngles { continue }
            #endif
            XCTAssertEqual(bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }, document.hash, document.name)
        }
    }

    func testDeepAndLongDocumentsFitASmallStack() {
        let count = 200_000, line = String(repeating: "l1 1", count: count)
        let texts = [String(repeating: "<g opacity=\".5\">", count: count) + "<path d=\"M0 0h9v9\"/>", "<path style=\"" + String(repeating: "style:", count: count) + "\" d=\"M0 0\(line)\"/>",
                     (0 ..< 2000).map { "<linearGradient id=\"g\($0)\"><stop stop-color=\"#000\"/></linearGradient><path fill=\"url(#g\($0))\" d=\"M0 0h9v9\"/>" }.joined(),
                     "<path transform=\"" + String(repeating: "translate(1 2) ", count: count) + "\" d=\"M0 0h9v9\"/>"]
        let done = expectation(description: "parsed")
        let thread = Thread {
            for text in texts { XCTAssertEqual(SvgDocument(Array("<svg viewBox=\"0 0 9 9\">\(text)</svg>".utf8)).width, 9) }
            done.fulfill()
        }
        thread.stackSize = 2 << 20
        thread.start()
        wait(for: [done], timeout: 60)
    }

    func testPatternsCoverTheCanvasAndStayCentred() throws {
        let canvas = CGSize(width: 200, height: 400)
        for (width, height) in [(1440, 2960), (512, 512), (100, 100), (100, 50), (3000, 1000)] {
            let side = min(width, height) / 5, frame = "viewBox=\"0 0 \(width) \(height)\""
            let full = svg("<rect width=\"\(width)\" height=\"\(height)\"/>", frame)
            let mark = svg("<rect x=\"\((width - side) / 2)\" y=\"\((height - side) / 2)\" width=\"\(side)\" height=\"\(side)\"/>", frame)
            let renderers: [(String, CGFloat, (Data) -> SvgImage?)] = [
                ("pattern", 1, { createSvgImageNano($0, canvas, nil) }), ("pattern at 2x", 2, { createSvgImageNanoAtScale($0, canvas, nil, 2) }),
                ("prepared", 1, { prepareSvgImage($0).flatMap { createPreparedSvgImage($0, canvas, nil, 1) } }), ("tinted", 1, { createSvgImage($0, canvas, nil, nil, 1, false) }),
            ]
            for (name, scale, render) in renderers {
                let label = "\(name) \(width)x\(height)"
                XCTAssertEqual(try drawn(render(full)), CGRect(x: 0, y: 0, width: 200 * scale, height: 400 * scale), label)
                let rect = try drawn(render(mark))
                XCTAssertEqual(rect.midX, 100 * scale, accuracy: 1.5 * scale, label)
                XCTAssertEqual(rect.midY, 200 * scale, accuracy: 1.5 * scale, label)
            }
        }
    }

    func testAPatternIsUprightAndTheOthersAreTurnedOver() throws {
        let data = svg("<rect width=\"100\" height=\"25\"/>"), size = CGSize(width: 100, height: 100), top = CGRect(x: 0, y: 0, width: 100, height: 25), bottom = CGRect(x: 0, y: 75, width: 100, height: 25)
        XCTAssertEqual(try drawn(createSvgImageNano(data, size, nil)), top)
        XCTAssertEqual(try drawn(createSvgImage(data, size, nil, nil, 1, false)), bottom)
        XCTAssertEqual(try drawn(createPreparedSvgImage(XCTUnwrap(prepareSvgImage(data)), size, nil, 1)), bottom)
        XCTAssertEqual(try drawn(createSvgImage(data, .zero, nil, nil, 2, false)), CGRect(x: 0, y: 150, width: 200, height: 50))
    }

    func testColorsAndOpacity() throws {
        let data = svg("<rect width=\"50\" height=\"100\" opacity=\"0.5\"/>"), size = CGSize(width: 4, height: 4)
        let red = try color(1, 0, 0), blue = try color(0, 0, 1)
        func edges(_ image: SvgImage?) throws -> [[Int]] {
            let bytes = try pixels(XCTUnwrap(image))
            return [0, 12].map { start in (start ..< start + 4).map { Int(bytes[$0]) } }
        }
        func check(_ image: SvgImage?, _ expected: [[Int]], line: UInt = #line) throws {
            for (shown, wanted) in zip(try edges(image).joined(), expected.joined()) { XCTAssertEqual(Double(shown), Double(wanted), accuracy: 1, line: line) }
        }
        try check(createSvgImage(data, size, nil, nil, 1, false), [[0, 0, 0, 128], [0, 0, 0, 0]])
        try check(createSvgImage(data, size, red, blue, 1, true), [[128, 0, 128, 255], [0, 0, 255, 255]])
        try check(createSvgImageNano(data, size, nil), [[0, 0, 0, 128], [0, 0, 0, 0]])
        try check(createPreparedSvgImage(XCTUnwrap(prepareSvgImage(data)), size, nil, 1), [[127, 127, 127, 127], [0, 0, 0, 0]])
        try check(createPreparedSvgImage(XCTUnwrap(prepareSvgImage(data)), size, blue, 1), [[255, 127, 127, 255], [255, 0, 0, 255]])
    }

    func testClassesOfAStyleSheetAreApplied() throws {
        let outline = "fill:none;stroke:#000;stroke-width:4", size = CGSize(width: 100, height: 100)
        func image(_ css: String, _ attribute: String) throws -> [UInt8] { try pixels(XCTUnwrap(createSvgImage(svg("<style>\(css)</style><rect \(attribute) x=\"20\" y=\"30\" width=\"50\" height=\"40\"/>"), size, nil, nil, 1, false))) }
        let expected = try image("", "style=\"\(outline)\"")
        for (css, name) in [(".st0{\(outline)}", "st0"), ("\n .cls-1 {\n fill: none;\n stroke: #000;\n stroke-width: 4;\n }\n", "cls-1"), (".st0,.st1{\(outline)}", "st1"), (".cls-1, .cls-2 { \(outline) }", "cls-2"),
                            (".a,.b{fill:none}.a{stroke:#000;stroke-width:4}", "a"), (".st0{fill:red}.st0{\(outline)}", "st0"), ("/* v1.2 */ .st0{\(outline)}", "st0"), ("rect.st0{\(outline)}", "st0"), ("<![CDATA[.st0{\(outline)}]]>", "st0")] {
            XCTAssertTrue(try image(css, "class=\"\(name)\"") == expected, css)
        }
        XCTAssertFalse(try image(".other{\(outline)}", "class=\"st0\"") == expected)
    }

    func testPreparedLinesKeepTheirCapsAndJoins() throws {
        let size = CGSize(width: 100, height: 100)
        var seen = Set<[UInt8]>()
        for cap in ["butt", "round", "square"] {
            for join in ["miter", "round", "bevel"] {
                let data = svg("<path d=\"M30 80V30H80\" fill=\"none\" stroke=\"#000\" stroke-width=\"20\" stroke-linecap=\"\(cap)\" stroke-linejoin=\"\(join)\"/>")
                let shown = try alpha(createSvgImage(data, size, nil, nil, 1, false))
                XCTAssertTrue(try alpha(createPreparedSvgImage(XCTUnwrap(prepareSvgImage(data)), size, nil, 1)) == shown, "\(cap) \(join)")
                XCTAssertTrue(seen.insert(shown).inserted, "\(cap) \(join)")
            }
        }
    }

    func testGiftsStandInTheirSlots() throws {
        let slots = (0 ..< 9).map { "<rect x=\"\($0 % 3 * 30 + 10)\" y=\"\($0 / 3 * 30 + 10)\" width=\"20\" height=\"20\" fill=\"#FF00FF\"/>" }.joined()
        let data = svg("<g id=\"GiftPatterns\">\(slots)</g>"), size = CGSize(width: 100, height: 100)
        let picture = try XCTUnwrap(createSvgImage(svg("<rect width=\"100\" height=\"100\"/>"), CGSize(width: 8, height: 8), nil, color(1, 0, 0), 1, false))
        let places = try XCTUnwrap(svgSlotsDataFromSVG(data, size)), neat = try XCTUnwrap(places["neatSpot"] as? Int), first = try XCTUnwrap((places["slots"] as? [[String: Any]])?.first?["pixel"] as? [String: Double])
        XCTAssertEqual(first, ["x": 10, "y": 70, "w": 20, "h": 20])
        XCTAssertTrue((0 ... 6).contains(neat))
        XCTAssertNil(svgSlotsDataFromSVG(svg("<rect fill=\"#f0f\" width=\"5\" height=\"5\"/>"), size))
        XCTAssertEqual(try drawn(createSvgImageNano(data, size, nil)), .zero)
        for isPattern in [false, true] {
            let bytes = try pixels(XCTUnwrap(createSvgImageNano(data, size, [SvgSlotImage(picture, isPattern: isPattern)])))
            for slot in 0 ..< 9 {
                let middle = ((slot / 3 * 30 + 20) * 100 + slot % 3 * 30 + 20) * 4
                XCTAssertEqual(bytes[middle + 3], slot == neat ? 0 : 255, "\(slot)")
                XCTAssertEqual(bytes[middle + 2], slot == neat || isPattern ? 0 : 255, "\(slot)")
            }
            XCTAssertTrue((0 ..< 100).allSatisfy { bytes[(5 * 100 + $0) * 4 + 3] == 0 && bytes[($0 * 100 + 35) * 4 + 3] == 0 })
        }
    }

    func testGroupsAndColorsOfTheSlotsAreFoundInAnyCase() throws {
        let size = CGSize(width: 100, height: 100), mark = "<rect width=\"100\" height=\"100\" FILL=\"#Ff00fF\" fill=\"#F0f\"/>"
        for name in ["GiftPatterns", "giftpatterns"] { XCTAssertEqual(try drawn(createSvgImageNano(svg("<g id=\"\(name)\">\(mark)</g>"), size, nil)), .zero) }
        XCTAssertEqual(try drawn(createSvgImageNano(svg("<g id=\"other\">\(mark)</g>"), size, nil)), CGRect(origin: .zero, size: size))
        let slots = { (count: Int) in self.svg("<g id=\"GiftPatterns\">\(String(repeating: mark, count: count))</g>") }
        XCTAssertNotNil(svgSlotsDataFromSVG(slots(4096), size))
        XCTAssertNil(svgSlotsDataFromSVG(slots(4097), size))
        XCTAssertNil(createSvgImageNano(slots(4097), size, nil))
    }

    func testAbsurdSizesStayBounded() throws {
        let sizes = ["0", "-1", "0.001", "1e-30", "1e9", "1e30", "3e38", "1e300", "nan", "inf", ""], canvas = CGSize(width: 40, height: 80)
        for width in sizes {
            for height in sizes + ["80"] {
                let data = svg("<g id=\"GiftPatterns\"><rect width=\"10\" height=\"10\" fill=\"#f0f\"/></g><path d=\"M0 0L1e30 1e39 40 80\" stroke=\"#000\" stroke-width=\"1e30\"/>", "viewBox=\"0 0 \(width) \(height)\"")
                for image in [createSvgImageNano(data, canvas, nil), createSvgImage(data, canvas, nil, nil, 1, false), prepareSvgImage(data).flatMap { createPreparedSvgImage($0, canvas, nil, 1) }] {
                    if let image { XCTAssertEqual([image.width, image.height], [40, 80]) }
                }
                _ = svgSlotsDataFromSVG(data, canvas)
            }
        }
        let shape = svg("<rect width=\"9\" height=\"9\"/>")
        for size in [CGSize(width: 0, height: 5), CGSize(width: -3, height: 5), CGSize(width: 20000, height: 1), CGSize(width: 5000, height: 5000), CGSize(width: CGFloat.nan, height: 5), CGSize(width: CGFloat.infinity, height: 5)] {
            XCTAssertNil(createSvgImageNano(shape, size, nil), "\(size)")
        }
        XCTAssertNil(createSvgImageNano(Data("<svg><rect></svg>".utf8), canvas, nil))
        XCTAssertNil(createSvgImageNano(Data([60, 0xFF, 62]), canvas, nil))
    }

    func testOnlyWellFormedDocumentsAreRead() {
        let root = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 9 9\">"
        func isRead(_ text: String) -> Bool { createSvgImage(Data(text.utf8), CGSize(width: 9, height: 9), nil, nil, 1, false) != nil }
        let deep = { (count: Int) in String(repeating: "<g>", count: count) + String(repeating: "</g>", count: count) }
        for text in ["\(root)</svg>", "\u{FEFF}<?xml version='1.0' encoding=\"utf-8\" standalone='no'?><!-- a --><!DOCTYPE svg>\(root)</svg>\n<!-- b --><?end?>", "\(root)<a b='&lt;&#x41;&#0000000065;&amp;'/><![CDATA[ <b> ]]></svg >", "\(root)\(deep(256))</svg>"] {
            XCTAssertTrue(isRead(text), text)
        }
        for text in ["", root, "\(root)</svg></svg>", "\(root)</svg><g/>", "\(root)</svg>a", "\(root)<g></a></svg>", "\(root)<g a=1/></svg>", "\(root)<g a='1' a='1'/></svg>", "\(root)<g a='1'b='1'/></svg>", "\(root)<g a='<'/></svg>", "\(root)&unknown;</svg>",
                     "\(root)& </svg>", "\(root)&#0;</svg>", "\(root)]]></svg>", "\(root)<!-- a -- b --></svg>", "\(root)<!-- </svg>", "\(root)<![CDATA[ </svg>", " <?xml version='1.0'?>\(root)</svg>", "<?xml?>\(root)</svg>", "\(root)\u{1}</svg>", "\(root)\(deep(257))</svg>"] {
            XCTAssertFalse(isRead(text), text)
        }
    }

    func testPathNumbersReadTheSameInOnePass() {
        let whole = ["", "0", "7", "00012", "1440", "9007199254740993", "12345678901234567", "123456789012345678", "99999999999999999999"]
        let parts = ["", ".", ".5", ".10", ".000196", ".0000000000000001", ".12345678901234567", ".123456789012345678901234"]
        for sign in ["", "-", "+"] {
            for whole in whole {
                for part in parts {
                    for end in ["", " 3", ",3", "-3", ".3", "e2", "E-3", "e", "em", "Z"] {
                        let text = Array("x\(sign)\(whole)\(part)\(end)".utf8)[1...]
                        var one = text.startIndex, two = one
                        XCTAssertEqual(text.nextValue(&one).bitPattern, text.nextNumber(&two).number.bitPattern, String(decoding: text, as: UTF8.self))
                        XCTAssertEqual(one, two, String(decoding: text, as: UTF8.self))
                    }
                }
            }
        }
    }

    func testTheWorkingMemoryLimitHolds() throws {
        let shapes = String(repeating: "<rect class=\"a\" width=\"40\" height=\"80\"/>", count: 20)
        let data = svg("<style>.a{\(String(repeating: "fill:none;", count: 30))}</style>\(shapes)")
        defer { SvgSetWorkingMemoryLimit(0) }
        for (limit, fits) in [(UInt(32 * 1024), false), (1024 * 1024, true)] {
            SvgSetWorkingMemoryLimit(limit)
            XCTAssertEqual(createSvgImage(data, CGSize(width: 40, height: 80), nil, nil, 1, false) != nil, fits)
            XCTAssertEqual(SvgWorkingMemoryLimitExceeded(), !fits)
        }
        SvgSetWorkingMemoryLimit(0)
        let plain = (0 ..< 100).map { svg("<path class=\"a\" d=\"M\($0) 0L50 90 9 \($0)\"/>") }
        func shown() throws -> [[UInt8]] { try plain.map { try alpha(createSvgImage($0, CGSize(width: 40, height: 80), nil, nil, 1, false)) } }
        let before = try shown()
        XCTAssertFalse(SvgWorkingMemory.ofPicture.allows(text: 1 << 27))
        XCTAssertFalse(SvgWorkingMemoryLimitExceeded())
        XCTAssertEqual(try shown(), before)
        SvgSetWorkingMemoryLimit(200 * 1024)
        XCTAssertNil(createSvgImage(svg("<path d=\"M0 0\(String(repeating: "h1", count: 3000))\"/>"), CGSize(width: 40, height: 80), nil, nil, 1, false))
        XCTAssertTrue(SvgWorkingMemoryLimitExceeded())
    }

    #if !canImport(PlatformRasterMac)
    func testCoverageIsTheAreaOfTheShape() throws {
        func area(_ body: String) throws -> Double { try alpha(createSvgImageNano(svg(body), CGSize(width: 100, height: 100), nil)).reduce(0) { $0 + Double($1) / 255 } }
        let line = { (d: String, more: String) in "<path fill=\"none\" stroke=\"#000\" stroke-width=\"10\" \(more) d=\"\(d)\"/>" }
        let expected: [(String, Double)] = [
            ("<rect x=\"10.25\" y=\"10.5\" width=\"30.5\" height=\"20.25\"/>", 617.625), ("<circle cx=\"50\" cy=\"50\" r=\"30\"/>", 2827.4), ("<path d=\"M10 10h80L50 90z\"/>", 3200),
            ("<path d=\"M10 10h60v60H10zM30 30h60v60H30z\"/>", 5600), ("<path fill-rule=\"evenodd\" d=\"M10 10h60v60H10zM30 30h60v60H30z\"/>", 4000), ("<path d=\"M10 10h60v60H10zM20 60h40V20H20z\"/>", 2000),
            (line("M20 50h60", ""), 600), (line("M20 50h60", "stroke-linecap=\"square\""), 700), (line("M20 50h60", "stroke-linecap=\"round\""), 678.5),
            (line("M20 20h40v40", ""), 800), (line("M20 20h40v40", "stroke-linejoin=\"round\""), 794.6), (line("M20 20h40v40", "stroke-linejoin=\"bevel\""), 787.5), (line("M20 20h40v40h-40z", ""), 1600),
            (line("M20 80L50 20L80 80", "stroke-miterlimit=\"1\""), 1301.6), (line("M50 20a30 30 0 1 1-0.1 0z", ""), 1885), (line("M50 50h0", "stroke-linecap=\"round\""), 78.5), (line("M50 50h0", ""), 0), ("<path d=\"M0 0L1e9 5e8V1e9H0z\"/>", 7500),
            (line("M20 50h60z", "stroke-linecap=\"square\""), 600), (line("M20 50h60z", "stroke-linejoin=\"round\""), 678.5), (line("M50 50a2 2 0 1 1-0.1 0z", "stroke-linejoin=\"bevel\""), 153.9),
            ("<path d=\"M0 50L100 51V50L0 51z\"/>", 50),
        ]
        for (body, value) in expected { XCTAssertEqual(try area(body), value, accuracy: max(1.5, value * 0.004), body) }
        let crossed = svg("<path d=\"M0 0L9 9H0L9 0z\"/>", "viewBox=\"0 0 9 9\"")
        XCTAssertEqual(try alpha(createSvgImageNano(crossed, CGSize(width: 9, height: 9), nil))[40], 128)
    }

    func testAShapeFarBeyondTheCanvasCoversIt() throws {
        let size = CGSize(width: 20, height: 20), path = "M-1e9 -1e9H1e9V1e9H-1e9Z"
        for shape in ["<path d=\"\(path)\"/>", "<path d=\"M-1e9 10H1e9\" stroke=\"#000\" stroke-width=\"1e6\"/>"] {
            XCTAssertTrue(try alpha(createSvgImage(svg(shape, "viewBox=\"0 0 20 20\""), size, nil, nil, 1, false)).allSatisfy { $0 == 255 }, shape)
        }
    }

    func testHugeNumbersDoNotStopTheCanvas() throws {
        let size = CGSize(width: 40, height: 80), ends = ["butt", "round", "square"], corners = ["miter", "round", "bevel"]
        for shape in ["<path d=\"M0 0C3e38 0 0 0 1 1\"/>", "<path d=\"M-3e38 3e38C3e38 -3e38 3e38 3e38 0 0\"/>", "<circle r=\"3e38\"/>", "<path d=\"M0 0h1e-30\"/>"] {
            for (index, width) in ["1e-30", "1e16", "3e38"].enumerated() {
                let line = shape.replacingOccurrences(of: "/>", with: " stroke=\"#000\" stroke-width=\"\(width)\" stroke-linecap=\"\(ends[index])\" stroke-linejoin=\"\(corners[index])\"/>")
                for body in [shape, line] {
                    let image = try XCTUnwrap(createSvgImage(svg(body), size, nil, nil, 1, false), body)
                    XCTAssertEqual([image.width, image.height], [40, 80])
                }
            }
        }
        let gift = try XCTUnwrap(createSvgImage(svg("<rect width=\"9\" height=\"9\"/>"), CGSize(width: 8, height: 8), nil, nil, 1, false))
        for slot in ["y=\"-1e300\" width=\"9\" height=\"1.5e301\"", "x=\"-1e300\" width=\"1.5e301\" height=\"9\"", "width=\"1e-300\" height=\"9\"", "width=\"1e300\" height=\"1e300\"", "x=\"1e999\" width=\"9\" height=\"9\"", "width=\"-9\" height=\"9\"", "width=\"nan\" height=\"9\""] {
            let data = svg("<g id=\"GiftPatterns\">\(String(repeating: "<rect fill=\"#f0f\" \(slot)/>", count: 9))</g>")
            XCTAssertNotNil(createSvgImageNano(data, size, [SvgSlotImage(gift, isPattern: false)]), slot)
        }
    }

    func testAPictureThatNeedsTooMuchWorkIsRefused() throws {
        let size = CGSize(width: 100, height: 100), gift = try XCTUnwrap(SvgImage(width: 1, height: 1, bytesPerRow: 4, pixels: [255, 255, 255, 255]))
        func work(_ mostWork: Int, _ draw: (SvgCanvas) -> Void) throws -> Int? {
            let canvas = try XCTUnwrap(SvgCanvas(size: size, scale: 1, mostWork: mostWork))
            draw(canvas)
            return canvas.image() == nil ? nil : canvas.work
        }
        func shape(_ body: String) throws -> (SvgCanvas) -> Void {
            let picture = try XCTUnwrap(SvgPicture(svg(body)))
            return { canvas in picture.draw(on: canvas) { canvas.setInk(white: 0, alpha: $0, isStroke: $1) } }
        }
        let drawings: [(String, Int, (SvgCanvas) -> Void)] = [
            ("points", 16 * 400, try shape("<path d=\"M0 -9\(String(repeating: "h1", count: 400))\"/>")),
            ("curves", 16 * 50, try shape("<path d=\"M0 -900C400 -100 900 -100 900 -900\"/>")),
            ("round corners", 16 * 400, try shape("<path d=\"M0 -900\(String(repeating: "h9v-9", count: 20))\" fill=\"none\" stroke=\"#000\" stroke-width=\"90\" stroke-linejoin=\"round\"/>")),
            ("rows of edges", 100 * 40, try shape("<path d=\"M-99 0\(String(repeating: "v100v-100", count: 20))\"/>")),
            ("painted pixels", 20 * 625, try shape(String(repeating: "<rect width=\"100\" height=\"100\"/>", count: 20))),
            ("gifts", 20 * 625, { canvas in for _ in 0 ..< 20 { canvas.stamp(gift, in: CGRect(origin: .zero, size: size), angle: 0, isPattern: false) } }),
        ]
        for (name, least, draw) in drawings {
            let needed = try XCTUnwrap(work(1 << 24, draw), name)
            XCTAssertGreaterThanOrEqual(needed, least, name)
            XCTAssertEqual(try work(needed, draw), needed, name)
            XCTAssertNil(try work(needed - 1, draw), name)
        }
    }
    #endif

    func testUtf8ValidationAndDuplicateAttributeSpillPaths() {
        let validSamples: [[UInt8]] = [
            Array("hello world 123".utf8),
            Array("caf\u{00E9} \u{4E2D}\u{6587} \u{1F600}\u{1F680}".utf8),
            [0xEF, 0xBB, 0xBF] + Array("<svg viewBox=\"0 0 9 9\"/>".utf8),
            [0xC2, 0x80, 0xDF, 0xBF, 0xE0, 0xA0, 0x80, 0xED, 0x9F, 0xBF, 0xEE, 0x80, 0x80, 0xF0, 0x90, 0x80, 0x80, 0xF4, 0x8F, 0xBF, 0xBF],
        ]
        for sample in validSamples {
            let expected = sample.reduce(0) { $0 + ($1 & 0xC0 == 0x80 ? 0 : $1 >= 0xF0 ? 2 : 1) }
            XCTAssertNotNil(String(data: Data(sample), encoding: .utf8))
            XCTAssertEqual(svgUtf16Units(sample), expected)
        }
        let invalidSamples: [[UInt8]] = [
            [0x80], [0xC0, 0xAF], [0xC1, 0xBF], [0xC2], [0xE0, 0x9F, 0x80], [0xED, 0xA0, 0x80], [0xED, 0xBF, 0xBF],
            [0xF0, 0x8F, 0x80, 0x80], [0xF4, 0x90, 0x80, 0x80], [0xF5, 0x80, 0x80, 0x80], [0xFE], [0xFF], [0xE2, 0x82], [0xF0, 0x9F, 0x98],
        ]
        for bad in invalidSamples {
            XCTAssertNil(svgUtf16Units(bad))
            let inAttr = Array("<svg viewBox=\"0 0 9 9\"><path id=\"".utf8) + bad + Array("\" d=\"M0 0h5v5\"/></svg>".utf8)
            let inComment = Array("<svg viewBox=\"0 0 9 9\"><!-- ".utf8) + bad + Array(" --><rect width=\"5\" height=\"5\"/></svg>".utf8)
            let inText = Array("<svg viewBox=\"0 0 9 9\"><title>".utf8) + bad + Array("</title></svg>".utf8)
            for doc in [inAttr, inComment, inText] {
                XCTAssertNil(prepareSvgImage(Data(doc)))
            }
        }
        let nonAsciiDoc = svg("<title>Hi \u{1F600}</title><path data-label=\"caf\u{00E9}\" d=\"M0 0h8v8z\"/>")
        XCTAssertNotNil(prepareSvgImage(nonAsciiDoc))
        for count in [2, 7, 8, 9, 14] {
            let unique = (0 ..< count).map { "a\($0)=\"1\"" }.joined(separator: " ")
            XCTAssertNotNil(prepareSvgImage(svg("<rect \(unique) width=\"5\" height=\"5\"/>")))
            let dup = unique + " a0=\"2\""
            XCTAssertNil(prepareSvgImage(svg("<rect \(dup) width=\"5\" height=\"5\"/>")))
            let dupLast = unique + " a\(count - 1)=\"2\""
            XCTAssertNil(prepareSvgImage(svg("<rect \(dupLast) width=\"5\" height=\"5\"/>")))
        }
        let styledSlots = svg("<style>.a{fill:#000}</style><g id=\"GiftPatterns\"><rect x=\"2\" y=\"3\" width=\"8\" height=\"8\" fill=\"#ff00ff\"/></g><rect x=\"1\" y=\"1\" width=\"12\" height=\"12\"/>")
        let slotPicture = SvgPicture(styledSlots, hidesSlots: false, needsSlots: true)
        XCTAssertEqual(slotPicture?.slots, [CGRect(x: 2, y: 3, width: 8, height: 8)])
        XCTAssertEqual(slotPicture?.recorded(width: 40, height: 80), SvgPicture(svg("<g id=\"GiftPatterns\"><rect x=\"2\" y=\"3\" width=\"8\" height=\"8\" fill=\"#ff00ff\"/></g><rect x=\"1\" y=\"1\" width=\"12\" height=\"12\"/>"), hidesSlots: false, needsSlots: true)?.recorded(width: 40, height: 80))
        let upperIdSlots = svg("<g ID=\"giftpatterns\"><rect x=\"0\" y=\"0\" width=\"40\" height=\"80\" fill=\"#f0f\"/></g>")
        XCTAssertEqual(SvgPicture(upperIdSlots, hidesSlots: true)?.recorded(width: 40, height: 80), SvgPicture(svg("<g ID=\"giftpatterns\"><rect x=\"0\" y=\"0\" width=\"40\" height=\"80\" fill=\"none\"/></g>"))?.recorded(width: 40, height: 80))
    }

    func testMutatedAndMalformedInputsStaySafe() {
        let seeds: [Data] = [
            svg("<path d=\"M0 0C10 20 30 40 50 60S70 80 90 10Q5 5 15 25T35 15A10 20 30 1 0 50 50Z\"/>"),
            svg("<style>.a{fill:#f0f;stroke:#123456;stroke-width:2}</style><g class=\"a\" transform=\"translate(1 2) rotate(30) scale(2)\"><rect width=\"10\" height=\"10\" rx=\"2\"/></g>"),
            svg("<g id=\"GiftPatterns\"><rect x=\"1\" y=\"2\" width=\"9\" height=\"9\" fill=\"#ff00ff\"/><rect x=\"20\" y=\"2\" width=\"9\" height=\"9\" fill=\"#f0f\"/></g>"),
        ]
        var state: UInt64 = 0x5EED_CAFE_BABE_1234
        func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        let size = CGSize(width: 16, height: 16)
        for index in 0 ..< 1000 {
            var bytes = [UInt8](seeds[index % seeds.count])
            let mutations = Int(next() % 5) + 1
            for _ in 0 ..< mutations where !bytes.isEmpty {
                let kind = next() % 4
                let at = Int(next() % UInt64(bytes.count))
                if kind == 0 {
                    bytes[at] = UInt8(truncatingIfNeeded: next())
                } else if kind == 1 {
                    bytes.removeSubrange(at ..< min(bytes.count, at + Int(next() % 8) + 1))
                } else if kind == 2 {
                    bytes.insert(UInt8(truncatingIfNeeded: next()), at: at)
                } else {
                    bytes = Array(bytes.prefix(at))
                }
            }
            let data = Data(bytes)
            if let prepared = prepareSvgImage(data) {
                _ = validatePreparedSvg(prepared) { $0 > 0 && $1 > 0 && $0 <= 1024 && $1 <= 1024 }
                _ = createPreparedSvgImage(prepared, size, nil, 1)
            }
            _ = createSvgImage(data, size, nil, nil, 1, false)
            _ = createSvgImageNano(data, size, nil)
            _ = svgSlotsDataFromSVG(data, size)
        }
    }
}
