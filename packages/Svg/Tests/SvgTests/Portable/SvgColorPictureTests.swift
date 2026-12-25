import Foundation
@testable import Svg
import XCTest

final class SvgColorPictureTests: XCTestCase {
    private static let letters = ["00000000": ".", "ff0000ff": "R", "00ff00ff": "G", "0000ffff": "B", "000000ff": "K", "ffffffff": "W", "80000080": "r", "00008080": "b", "00000080": "k"]

    private func file(_ body: String, _ frame: String = "viewBox=\"0 0 6 4\"") -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" \(frame)>\(body)</svg>".utf8)
    }

    private func colors(_ image: SvgImage?) throws -> [[String]] {
        let image = try XCTUnwrap(image)
        return (0 ..< image.height).map { row in
            (0 ..< image.width).map { column in
                let start = row * image.bytesPerRow + column * 4
                return [2, 1, 0, 3].map { String(Int(image.pixels[start + $0]) + 256, radix: 16).dropFirst() }.joined()
            }
        }
    }

    private func check(_ body: String, _ rows: [String], frame: String = "viewBox=\"0 0 6 4\"", line: UInt = #line) throws {
        try check(file(body, frame), rows, line: line)
    }

    private func check(_ data: Data, _ rows: [String], line: UInt = #line) throws {
        let drawn = try colors(SvgColorPicture(data)?.image(scale: 1)).map { $0.map { Self.letters[$0] ?? "<\($0)>" }.joined() }
        XCTAssertEqual(drawn, rows, String(decoding: data.prefix(400), as: UTF8.self), line: line)
    }

    private func levels(_ body: String, row: Int = 0, frame: String = "viewBox=\"0 0 10 2\"") throws -> [Int] {
        try colors(SvgColorPicture(file(body, frame))?.image(scale: 1))[row].compactMap { Int($0.prefix(2), radix: 16) }
    }

    func testShapesHaveExactPixels() throws {
        try check(##"<rect x="1" y="1" width="3" height="2" fill="red"/><path d="M5 0h1v4h-1z" fill="#00f"/>"##, [".....B", ".RRR.B", ".RRR.B", ".....B"])
        try check(##"<rect width="6" height="4" fill="lime"/><rect x=".5" width="1" height="1"/><polygon points="3,2 6,2 6,4 3,4" fill="#fff"/>"##, ["<008000ff><008000ff>GGGG", "GGGGGG", "GGGWWW", "GGGWWW"])
        try check(##"<path fill-rule="evenodd" d="M0 0h6v4H0zM1 1h4v2H1z"/>"##, ["KKKKKK", "K....K", "K....K", "KKKKKK"])
        try check(##"<path d="M0 0h6v4H0zM1 1h4v2H1z"/>"##, [String](repeating: "KKKKKK", count: 4))
        try check(##"<circle cx="3" cy="2" r="9" fill="blue"/><ellipse r="4"/><rect width="0" height="4" fill="red"/><path d=""/>"##, [String](repeating: "BBBBBB", count: 4))
        try check(##"<path d="M-9 2a10 10 0 1120 0 10 10 0 01-20 0"/>"##, [String](repeating: "KKKKKK", count: 4))
        try check(##"<g transform="translate(1 1) scale(2)"><rect width="1" height=".5" fill="red"/></g><rect transform="rotate(90)" x="3" y="-2" width="1" height="2"/>"##, ["......", ".RR...", "......", "KK...."])
        try check(##"<rect x="50%" y="25%" width="50%" height="50%"/>"##, ["......", "...KKK", "...KKK", "......"])
        try check(##"<rect x="5" width="-4" height="4"/><rect y="4" width="6" height="-4"/><circle r="-9"/><ellipse rx="-9" ry="-9"/><ellipse rx="0" ry="9"/>"##, [String](repeating: "......", count: 4))
        try check(##"<ellipse cx="3" cy="2" rx="9" fill="blue"/><rect width="2" height="4" rx="-1" fill="red"/>"##, [String](repeating: "RRBBBB", count: 4))
        for path in ["M3 4C3 9 3 9 3 2T6 2V4z", "M3 4Q3 9 3 2S6 2 6 2V4z"] { try check("<path d=\"\(path)\"/>", ["......", "......", "...KKK", "...KKK"]) }
    }

    func testStrokesHaveCapsJoinsAndDashes() throws {
        try check(##"<path d="M1 2h4" stroke="#00f" stroke-width="2"/>"##, ["......", ".BBBB.", ".BBBB.", "......"])
        try check(##"<line x1="2" y1="2" x2="4" y2="2" stroke="blue" stroke-width="2" stroke-linecap="square"/>"##, ["......", ".BBBB.", ".BBBB.", "......"])
        try check(##"<polyline points="1,4 1,1 6,1" fill="none" stroke="blue" stroke-width="2"/>"##, ["BBBBBB", "BBBBBB", "BB....", "BB...."])
        try check(##"<polyline points="1,4 1,1 6,1" fill="none" stroke="blue" stroke-width="2" stroke-linejoin="bevel"/>"##, ["bBBBBB", "BBBBBB", "BB....", "BB...."])
        try check(##"<polyline points="1,4 1,1 6,1" fill="none" stroke="blue" stroke-width="2" stroke-miterlimit="1"/>"##, ["bBBBBB", "BBBBBB", "BB....", "BB...."])
        for (dashes, offset, row) in [("2 1", "0", "BB.BB."), ("2,1", "1", "B.BB.B"), ("2 1", "-1", ".BB.BB"), ("1", "0", "B.B.B."), ("1 2 1", "0", "B..B.B"), ("none", "0", "BBBBBB"), ("0", "0", "BBBBBB"), ("2 -1", "0", "BBBBBB")] {
            let drawn = try colors(SvgColorPicture(file("<path d=\"M0 1h6\" stroke=\"blue\" stroke-width=\"2\" stroke-dasharray=\"\(dashes)\" stroke-dashoffset=\"\(offset)\"/>"))?.image(scale: 1))[1].map { Self.letters[$0] ?? "?" }.joined()
            XCTAssertEqual(drawn, row, dashes + " " + offset)
        }
        for (count, row) in [(1024, "B.B.B."), (1025, "BBBBBB")] {
            try check("<path d=\"M0 2h6\" stroke=\"blue\" stroke-width=\"4\" stroke-dasharray=\"" + String(repeating: "1 ", count: count) + "\"/>", [String](repeating: row, count: 4))
        }
        try check(##"<rect x="1" y="1" width="4" height="2" fill="none" stroke="red" stroke-width="2" stroke-dasharray="4 2"/>"##, [String](repeating: ".RRRR.", count: 4))
        try check(##"<g transform="scale(2 1)"><path d="M.5 0v4" stroke="red"/></g>"##, [String](repeating: "RR....", count: 4))
    }

    func testOpacityOfAGroupIsAppliedOnce() throws {
        try check(##"<g opacity=".5"><rect width="4" height="2" fill="red"/><rect x="2" width="4" height="2" fill="blue"/></g>"##, ["rrbbbb", "rrbbbb", "......", "......"])
        try check(##"<g opacity="50%"><rect width="4" height="2" fill="red"/></g><rect y="2" width="6" height="2" fill-opacity=".5"/>"##, ["rrrr..", "rrrr..", "kkkkkk", "kkkkkk"])
        try check(##"<rect x="1" y="1" width="4" height="2" fill="red" stroke="blue" stroke-width="2" opacity=".5"/>"##, ["bbbbbb", "bbbbbb", "bbbbbb", "bbbbbb"])
        try check(##"<rect width="6" height="4" fill="red" opacity="0"/><path d="M0 1h6" stroke="blue" stroke-width="2" stroke-opacity=".5"/>"##, ["bbbbbb", "bbbbbb", "......", "......"])
        try check(##"<rect width="6" height="4" fill="#ff000080"/>"##, [String](repeating: "rrrrrr", count: 4))
    }

    func testClipsAndMasksCutAwayPixels() throws {
        let clip = ##"<clipPath id="a"><rect x="1" y="1" width="3" height="2"/></clipPath><clipPath id="b"><path clip-rule="evenodd" d="M0 0h6v4H0zM1 1h4v2H1z"/></clipPath>"##
        try check(clip + ##"<rect width="6" height="4" fill="red" clip-path="url(#a)"/>"##, ["......", ".RRR..", ".RRR..", "......"])
        try check(clip + ##"<g clip-path="url('#b')"><g clip-path="url(#a)"><rect width="6" height="4"/></g><rect x="4" width="2" height="4" fill="red"/></g>"##, ["....RR", ".....R", ".....R", "....RR"])
        try check(clip + ##"<rect width="6" height="4" fill="red" clip-path="url(#missing)"/>"##, [String](repeating: "RRRRRR", count: 4))
        try check(##"<clipPath id="a"/><rect width="6" height="4" clip-path="url(#a)"/>"##, [String](repeating: "......", count: 4))
        try check(##"<defs><rect id="r" width="2" height="4"/><clipPath id="a"><use href="#r" x="1"/><rect x="5" width="1" height="1"/></clipPath></defs><rect width="6" height="4" fill="red" clip-path="url(#a)"/>"##, [".RR..R", ".RR...", ".RR...", ".RR..."])
        try check(##"<clipPath id="a" clipPathUnits="objectBoundingBox"><rect width=".5" height="1"/></clipPath><g clip-path="url(#a)"><rect x="2" width="1" height="2"/><rect x="4" width="2" height="4" fill="red"/></g>"##, ["..K...", "..K...", "......", "......"])
        try check(##"<clipPath id="a" style="display:none"><rect x="1" y="1" width="3" height="2"/><rect width="6" height="4" display="none"/></clipPath><rect width="6" height="4" fill="red" clip-path="url(#a)"/>"##, ["......", ".RRR..", ".RRR..", "......"])
        try check(##"<mask id="a" display="none" transform="scale(9)"><rect width="2" height="4" fill="#fff"/></mask><rect width="6" height="4" fill="red" mask="url(#a)"/>"##, [String](repeating: "RR....", count: 4))
        let mask = ##"<mask id="m"><rect width="2" height="4" fill="#fff"/><rect x="2" width="2" height="4" fill="#fff" fill-opacity=".5"/><rect x="4" width="2" height="4"/></mask>"##
        try check(mask + ##"<rect width="6" height="4" fill="red" mask="url(#m)"/>"##, [String](repeating: "RRrr..", count: 4))
        try check(mask + ##"<g mask="url(#m)"><rect width="6" height="4" fill="red"/><rect width="6" height="4" fill="blue"/></g>"##, [String](repeating: "BBbb..", count: 4))
        try check(mask.replacingOccurrences(of: "\"m\"", with: "\"m\" style=\"mask-type:alpha\"") + ##"<rect width="6" height="4" fill="red" mask="url(#m)"/>"##, [String](repeating: "RRrrRR", count: 4))
    }

    func testReusedAndNestedPictures() throws {
        try check(##"<defs><path id="p" d="M0 0h1v1H0z"/></defs><use href="#p" x="1" y="1" fill="red"/><use xlink:href="#p" transform="translate(3 2) scale(2)" fill="blue"/><use href="#none"/>"##, ["......", ".R....", "...BB.", "...BB."])
        try check(##"<symbol id="s" viewBox="0 0 1 1"><rect width="9" height="9" fill="red"/></symbol><use href="#s" x="1" y="1" width="2" height="2"/>"##, ["......", ".RR...", ".RR...", "......"])
        try check(##"<symbol id="s" x="1" y="1" width="2" height="2" viewBox="0 0 1 1"><rect width="9" height="9" fill="red"/></symbol><use href="#s"/>"##, ["......", ".RR...", ".RR...", "......"])
        try check(##"<svg x="1" y="1" width="2" height="2" viewBox="0 0 1 1"><rect width="9" height="1"/></svg><svg x="4" width="1" height="1" overflow="visible"><rect width="2" height="4" fill="red"/></svg>"##, ["....RR", ".KK.RR", ".KK.RR", "....RR"])
        try check(##"<switch><foreignObject requiredExtensions="x"/><rect width="1" height="4" systemLanguage="xx"/><a><rect width="6" height="1" fill="red"/></a><rect width="6" height="4"/></switch>"##, ["RRRRRR", "......", "......", "......"])
        try check(##"<g display="none"><rect width="6" height="4"/></g><g visibility="hidden"><rect width="6" height="4"/><rect width="2" height="1" fill="red" visibility="visible"/></g><text x="1" y="3">Text</text>"##, ["RR....", "......", "......", "......"])
    }

    func testTheFrameFollowsTheViewBox() throws {
        let square = ##"<rect width="2" height="2" fill="red"/>"##, frame = "width=\"6\" height=\"4\" viewBox=\"0 0 2 2\""
        try check(square, [String](repeating: ".RRRR.", count: 4), frame: frame)
        try check(square, [String](repeating: "RRRR..", count: 4), frame: frame + " preserveAspectRatio=\"xMinYMin\"")
        try check(square, [String](repeating: "..RRRR", count: 4), frame: frame + " preserveAspectRatio=\"xMaxYMax meet\"")
        try check(square, [String](repeating: "RRRRRR", count: 4), frame: frame + " preserveAspectRatio=\"none\"")
        try check(##"<rect width="2" height="1" fill="red"/>"##, ["RRRRRR", "RRRRRR", "......", "......"], frame: frame + " preserveAspectRatio=\"xMidYMid slice\"")
        for (frame, width, height) in [("width=\"20\" height=\"10\"", 20.0, 10.0), ("viewBox=\"5 5 30 15\"", 30, 15), ("width=\"60px\" viewBox=\"0 0 30 15\"", 60, 30), ("height=\"100%\" width=\"100%\" viewBox=\"0,0,8,9\"", 8, 9), ("width=\"1in\" height=\"72pt\"", 96, 96), ("", 5, 3)] {
            let size = try XCTUnwrap(SvgColorPicture(file("<g transform=\"translate(2 2)\"><path d=\"M1 1h5v3\"/></g>", frame)), frame).size
            XCTAssertEqual([size.width, size.height], [width, height], frame)
        }
        XCTAssertEqual(SvgColorPicture(file(square, frame))?.image(scale: 2.1).map { [$0.width, $0.height] }, [13, 9])
    }

    func testStylesFollowTheirOrder() throws {
        let sheet = ##"<style>/* a { */ @media print { rect { fill: blue } } * { fill: blue } rect { fill: lime } .a, .b { fill: #f00 } rect.w { fill: white } #k { fill: #000 } g rect { fill: blue } .u { fill: red !important }</style>"##
        try check(sheet + ##"<rect fill="blue" width="1" height="4"/><rect x="1" class="x a" width="1" height="4"/><rect x="2" class="a w" width="1" height="4"/><rect x="3" id="k" class="a" width="1" height="4"/><rect x="4" id="k" style="fill:blue" width="1" height="4"/><rect x="5" class="u" style="fill:blue" width="1" height="4"/>"##, [String](repeating: "GRWKBR", count: 4))
        try check(##"<g fill="red" color="blue"><rect width="1" height="4"/><rect x="1" fill="currentColor" width="1" height="4"/><rect x="2" fill="inherit" width="1" height="4"/><rect x="3" fill="wrong" width="1" height="4"/><rect x="4" fill="none" width="1" height="4"/><rect x="5" style="fill : #000 ; broken" width="1" height="4"/></g>"##, [String](repeating: "RBRR.K", count: 4))
        try check(##"<rect width="1" height="4" fill="rgb(255, 0, 0)"/><rect x="1" width="1" height="4" fill="rgb(0%,100%,0%)"/><rect x="2" width="1" height="4" fill="hsl(240 100% 50%)"/><rect x="3" width="1" height="4" fill="#F00F"/><rect x="4" width="1" height="4" fill="rgba(0,0,0,.5)"/><rect x="5" width="1" height="4" fill="RebeccaPurple"/>"##, [String](repeating: "RGBRk<663399ff>", count: 4))
        try check(##"<rect width="2" height="4" fill="url(#none) red"/><rect x="2" width="2" height="4" fill="url(#none)"/><rect x="4" width="2" height="4" fill="transparent"/>"##, [String](repeating: "RR....", count: 4))
        try check(Data("<?xml version=\"1.0\"?><!DOCTYPE s:svg><s:svg xmlns:s=\"http://www.w3.org/2000/svg\" xmlns:x=\"x\" viewBox=\"0 0 2 1\"><x:rect width=\"2\" height=\"1\"/><s:rect width=\"1\" height=\"1\" fill=\"&#x72;ed\"/></s:svg>".utf8), ["R."])
    }

    func testGradientsHaveExactLevels() throws {
        let stops = ##"<stop stop-color="#000"/><stop offset="1" stop-color="#fff"/>"##, ramp = [13, 38, 64, 89, 115, 140, 166, 191, 217, 242]
        func linear(_ attributes: String, _ stops: String = stops) throws -> [Int] { try levels("<linearGradient id=\"a\" \(attributes)>\(stops)</linearGradient><rect width=\"10\" height=\"2\" fill=\"url(#a)\"/>") }
        XCTAssertEqual(try linear(""), ramp)
        XCTAssertEqual(try linear("x1=\"1\" x2=\"0\""), ramp.reversed())
        XCTAssertEqual(try linear("gradientUnits=\"userSpaceOnUse\" x2=\"10\""), ramp)
        XCTAssertEqual(try linear("gradientUnits=\"userSpaceOnUse\" x2=\"100%\""), ramp)
        XCTAssertEqual(try linear("gradientTransform=\"scale(.5 1)\""), [26, 77, 128, 179, 230, 255, 255, 255, 255, 255])
        XCTAssertEqual(try linear("x2=\".5\" spreadMethod=\"reflect\""), [26, 77, 128, 179, 230, 230, 179, 128, 77, 26])
        XCTAssertEqual(try linear("x2=\"50%\" spreadMethod=\"repeat\""), [26, 77, 128, 179, 230, 26, 77, 128, 179, 230])
        XCTAssertEqual(try linear("", ##"<stop offset=".5" stop-color="#000"/><stop offset="50%" stop-color="#fff"/>"##), [0, 0, 0, 0, 0, 255, 255, 255, 255, 255])
        XCTAssertEqual(try linear("", ##"<stop offset=".5" style="stop-color:#fff"/>"##), [Int](repeating: 255, count: 10))
        XCTAssertEqual(try linear("x2=\"0\""), [Int](repeating: 255, count: 10))
        XCTAssertEqual(try linear("", ##"<stop stop-color="#fff"/><stop offset="1" stop-color="#fff" stop-opacity="0"/>"##), ramp.reversed())
        XCTAssertEqual(try levels(##"<linearGradient id="b">"## + stops + ##"</linearGradient><linearGradient id="a" xlink:href="#b" x2="0" y2="1"/><path d="M0 1h10" stroke="url(#a)" stroke-width="2"/>"##), [Int](repeating: 0, count: 10))
        let radial = ##"<radialGradient id="a" gradientUnits="userSpaceOnUse" cx="5" cy="0" r="5">"## + stops + ##"</radialGradient><rect width="10" height="2" fill="url(#a)"/>"##
        XCTAssertEqual(try levels(radial), [231, 180, 130, 81, 36, 36, 81, 130, 180, 231])
        try check(radial.replacingOccurrences(of: "r=\"5\"", with: "r=\"2\" fr=\"2\""), ["WWWKKKKWWW", "WWWWKKWWWW"], frame: "viewBox=\"0 0 10 2\"")
        try check(##"<linearGradient id="a">"## + stops + ##"</linearGradient><path d="M0 1h6" stroke="url(#a) blue" stroke-width="2"/>"##, ["BBBBBB", "BBBBBB", "......", "......"])
        let focus = try levels(radial.replacingOccurrences(of: "cx=\"5\"", with: "cx=\"5\" fx=\"2\""))
        XCTAssertEqual(focus.firstIndex(of: focus.min() ?? 0), 2)
    }

    func testNothingOutsideOfTheFileIsLoaded() throws {
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".svg")
        try file(##"<rect id="r" width="6" height="4" fill="red"/>"##).write(to: picture)
        defer { try? FileManager.default.removeItem(at: picture) }
        let link = picture.absoluteString
        try check("<style>@import url(\(link)); rect { fill: url(\(link)#r) }</style><image href=\"\(link)\" width=\"6\" height=\"4\"/><use href=\"\(link)#r\"/><use href=\"\(link)\"/><rect width=\"6\" height=\"4\"/>", [String](repeating: "......", count: 4))
        try check("<rect width=\"6\" height=\"4\" fill=\"lime\" clip-path=\"url(\(link)#r)\" mask=\"url(\(link)#r)\"/>", [String](repeating: "GGGGGG", count: 4))
    }

    func testDamagedFilesHaveNoPicture() {
        let body = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1 1\">"
        for text in ["", " ", "<svg", "<svg>", "text", "<html/>", "<svg/>", body, body + "<g></svg>", body + "</svg><svg/>", body + "<path d=\"M0 0></svg>", "<svg width=\"0\" height=\"5\"/>", "<svg viewBox=\"0 0 0 0\"/>", "<svg viewBox=\"0 0 -1 5\"><g/></svg>", "<svg width=\"-5\" height=\"nan\"/>"] {
            XCTAssertNil(SvgColorPicture(Data(text.utf8)), text)
        }
        XCTAssertNil(SvgColorPicture(Data([0xff, 0xfe, 0x3c, 0])))
        XCTAssertNil(SvgColorPicture(Data(repeating: 32, count: 1 << 23) + file("")))
        XCTAssertNil(SvgColorPicture(file("", "width=\"100000\" height=\"100000\""))?.image(scale: 1))
        for scale in [0, -1, .nan, .infinity] as [CGFloat] { XCTAssertNil(SvgColorPicture(file(""))?.image(scale: scale)) }
    }

    func testHostileFilesStayWithinTheirLimits() throws {
        func chain(_ count: Int, _ link: (Int) -> String) -> String { (0 ..< count).map(link).joined() }
        let small = ##"<rect width="6" height="4" fill="red"/>"##, attributes = chain(2000) { " a\($0)=\"\"" }
        func many(_ count: Int, _ link: String = "") -> String { String(repeating: "<path \(link) d=\"M0 0h1v1\"/>", count: count) }
        let classes = (100 ..< 200).map { String(repeating: "a", count: 1000) + String($0) }
        let refused = [
            String(repeating: "<g>", count: 200) + small + String(repeating: "</g>", count: 200),
            String(repeating: "<g>", count: 5000), String(repeating: "<g/>", count: 1 << 17),
            chain(100) { "<g id=\"a\($0 + 1)\"><use href=\"#a\($0)\"/></g>" } + "<use href=\"#a100\"/><g id=\"a0\"/>",
            chain(40) { "<g id=\"a\($0 + 1)\"><use href=\"#a\($0)\"/><use href=\"#a\($0)\"/></g>" } + "<path id=\"a0\" d=\"M0 0h1v1\"/>",
            "<path d=\"M0 0h6\" stroke=\"red\" stroke-dasharray=\"1e-20\"/>", "<path d=\"M0 0h6\" stroke=\"red\" stroke-dasharray=\"0 0 0 0 1e-30 0\"/>",
            "<path d=\"M0 0" + String(repeating: "l5 4-5-4", count: 20000) + "\"/>", "<style>" + String(repeating: "a,", count: 40000) + "b{fill:red}</style>",
            "<style>" + chain(3000) { ".a\($0){fill:red}" } + "</style>" + String(repeating: "<path class=\"" + chain(3000) { " a\($0)" } + "\"/>", count: 20),
            "<linearGradient id=\"a\" href=\"#b\"\(attributes)/><linearGradient id=\"b\"><stop/><stop offset=\"1\"/></linearGradient>" + many(200, "fill=\"url(#a)\""),
            "<g fill=\"url(#" + String(repeating: "a", count: 20000) + ") red\">" + many(200) + "</g>",
            "<style>*{" + String(repeating: ":;", count: 2000) + "}</style>" + many(200), "<style>*{" + String(repeating: "a:b;", count: 1000) + "}</style>" + many(200),
            "<defs><g id=\"a\"\(attributes)/></defs>" + String(repeating: "<use href=\"#a\"/>", count: 100), "<style>.b{fill:red}</style>" + many(20, "class=\"" + String(repeating: "a ", count: 5000) + "\""),
            "<style>." + classes.joined(separator: ".") + "{fill:red}</style>" + many(2, "class=\"" + classes.reversed().joined(separator: " ") + "\""),
            ##"<clipPath id="a" clipPathUnits="objectBoundingBox"/><defs><path id="b" fill="none" d="M0 0"## + String(repeating: "h1", count: 5000) + "\"/></defs>" + String(repeating: ##"<g clip-path="url(#a)"><use href="#b"/></g>"##, count: 10),
        ]
        for body in refused {
            let picture = SvgColorPicture(file(body)), canvas = try XCTUnwrap(SvgCanvas(size: CGSize(width: 6, height: 4), scale: 1, mostWork: 1 << 18))
            XCTAssertNil(picture?.image(on: canvas, scale: 1), String(body.prefix(120)))
        }
        let start = Date()
        try check("<defs><switch id=\"a\"><path\(chain(60000) { " a\($0)=\"\"" }) systemLanguage=\"a\"/></switch></defs>" + String(repeating: "<use href=\"#a\"/>", count: 10000) + small, [String](repeating: "RRRRRR", count: 4))
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
        let layers = String(repeating: "<g opacity=\".9\">", count: 60) + small + small + String(repeating: small + "</g>", count: 60)
        XCTAssertNotNil(SvgColorPicture(file(layers))?.image(scale: 1))
        XCTAssertNil(SvgColorPicture(file(layers))?.image(scale: 500))
        let red = [String](repeating: "RRRRRR", count: 4)
        try check(##"<g id="a"><use href="#a"/><use href="#b"/></g><g id="b"><use href="#a"/></g>"## + small, red)
        try check(##"<clipPath id="a" clip-path="url(#a)"><rect width="6" height="4" clip-path="url(#a)"/></clipPath><rect width="6" height="4" clip-path="url(#a)"/>"## + small, red)
        try check(##"<mask id="a"><rect width="6" height="4" fill="#fff" mask="url(#a)"/></mask><rect width="6" height="4" mask="url(#a)"/>"## + small, red)
        try check(##"<linearGradient id="a" href="#b"/><linearGradient id="b" href="#a"/><rect width="6" height="4" fill="url(#a)"/>"## + small, red)
        try check(##"<path d="M-1e38-1e38L1e38 1e38H-1e38z" stroke="blue" stroke-width="1e38" transform="scale(1e30)"/><path d="M0 0a1e38 1e38 0 1 1 1 1"/><rect width="1e99" height="nan"/><circle r="-1e38"/><g transform="scale(0)"><circle r="5" stroke="red"/></g><g transform="matrix(1 1 1 1 0 0)"><rect width="6" height="4" fill="url(#a)"/></g><linearGradient id="a"><stop/><stop offset="1"/></linearGradient>"## + small, red)
        try check("<path fill=\"" + String(repeating: "url(#a) ", count: 50000) + "\" transform=\"" + String(repeating: "scale(", count: 50000) + "\" d=\"M0 0h6v4H0z\"/>" + small, red)
    }

    func testTheDeepestPicturesNeedLittleStack() {
        func nested(_ open: String, _ inner: String, _ close: String) -> String { String(repeating: open, count: 60) + inner + String(repeating: close, count: 60) }
        func chain(_ link: (Int) -> String) -> String { (0 ..< 30).map(link).joined() }
        let part = ##"<rect width="6" height="4"/>"##, groups = nested("<g>", part, "</g>")
        let bodies = [
            ##"<clipPath id="a"><rect width="6" height="4"/></clipPath><mask id="b"><rect width="6" height="4" fill="#fff"/></mask>"## + nested(##"<g opacity=".9" clip-path="url(#a)" mask="url(#b)">"##, ##"<path d="M0 0h6v4H0z" stroke="red"/>"## + part, "</g>"),
            "<text y=\"3\">" + nested("<tspan>", "a", "</tspan>") + "</text>" + part,
            chain { "<defs><g id=\"a\($0)\"><use href=\"#a\($0 + 1)\"/></g></defs>" } + "<g id=\"a30\">\(part)</g><use href=\"#a0\"/>",
            chain { "<clipPath id=\"a\($0)\" clip-path=\"url(#a\($0 + 1))\">\(part)</clipPath>" } + "<rect width=\"6\" height=\"4\" clip-path=\"url(#a0)\"/>",
            chain { "<mask id=\"a\($0)\"><rect width=\"6\" height=\"4\" fill=\"#fff\" mask=\"url(#a\($0 + 1))\"/></mask>" } + "<rect width=\"6\" height=\"4\" mask=\"url(#a0)\"/>",
            chain { "<marker id=\"a\($0)\"><path d=\"M0 0h1\" stroke=\"red\" marker-start=\"url(#a\($0 + 1))\"/></marker>" } + "<path d=\"M0 0h6\" stroke=\"red\" marker-start=\"url(#a0)\"/>",
        ]
        let files = bodies.map { file($0) } + [Data("<svg xmlns=\"http://www.w3.org/2000/svg\">\(groups)</svg>".utf8)]
        let done = expectation(description: "drawn")
        let thread = Thread {
            for (index, data) in files.enumerated() { XCTAssertNotNil(SvgColorPicture(data)?.image(scale: 1), "\(index)") }
            done.fulfill()
        }
        thread.stackSize = 1 << 19
        thread.start()
        wait(for: [done], timeout: 60)
    }

    func testHexColorsTwoStopGradientsAndMutatedPicturesStaySafe() throws {
        try check(##"<rect width="1" height="4" fill="#f00"/><rect x="1" width="1" height="4" fill="#0F0F"/><rect x="2" width="1" height="4" fill="#0000FF"/><rect x="3" width="1" height="4" fill="#ff000080"/><rect x="4" width="1" height="4" fill="#xyz"/><rect x="5" width="1" height="4" fill="#12345"/>"##, [String](repeating: "RGBrKK", count: 4))
        let clamped = ##"<linearGradient id="g"><stop offset="0.3" stop-color="#000"/><stop offset="0.7" stop-color="#fff"/></linearGradient><rect width="10" height="2" fill="url(#g)"/>"##
        let gradLevels = try levels(clamped)
        XCTAssertEqual(gradLevels.first, 0)
        XCTAssertEqual(gradLevels.last, 255)
        XCTAssertTrue(gradLevels[4] > 0 && gradLevels[4] < 255)
        let seed = [UInt8](file(##"<defs><radialGradient id="r" cx=".5" cy=".5" r=".5"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#000"/></radialGradient><clipPath id="c"><circle cx="3" cy="2" r="2"/></clipPath></defs><g clip-path="url(#c)" opacity=".8"><path d="M0 0C2 4 4 0 6 4z" fill="url(#r)" stroke="#123" stroke-width=".5"/></g>"##))
        var state: UInt64 = 0xC0DE_1234_5678_9ABC
        func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        for _ in 0 ..< 500 {
            var bytes = seed
            for _ in 0 ..< (Int(next() % 4) + 1) where !bytes.isEmpty {
                let at = Int(next() % UInt64(bytes.count))
                if next() & 1 == 0 { bytes[at] = UInt8(truncatingIfNeeded: next()) }
                else { bytes.remove(at: at) }
            }
            if let pic = SvgColorPicture(Data(bytes)) { _ = pic.image(scale: 1) }
        }
    }
}
