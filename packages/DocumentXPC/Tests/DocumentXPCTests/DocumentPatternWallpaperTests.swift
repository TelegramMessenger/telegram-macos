import Foundation
import MacPixels
import PlatformServices
import Svg
import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentPatternWallpaperTests: XCTestCase {
    private let canvas = CGSize(width: 400, height: 800)

    private func svg(_ viewBox: String, _ body: String) -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(viewBox)\">\(body)</svg>".utf8)
    }

    private func wallpaper(_ data: Data, render: Bool = true, scale: CGFloat = 1) -> DocumentWallpaperResult? {
        DocumentParser.wallpaperSVG(.init(data: data, size: canvas, pattern: nil, render: render, scale: scale))
    }

    private func favicon(_ data: Data, size: CGSize) throws -> CGImage {
        let input = DocumentFaviconInput(data: data, size: size, scale: 1, allowSVG: true)
        return try XCTUnwrap(DocumentParser.renderFaviconSVG(input)?.raster()?.image.cgImage)
    }

    private func alpha(_ image: CGImage) throws -> [UInt8] {
        let pixels = [UInt8](try XCTUnwrap(PlatformImage(image).pixels?.premultipliedRGBA))
        return stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    }

    private func drawnRect(_ image: CGImage) throws -> CGRect {
        let values = try alpha(image), width = image.width
        let columns = (0 ..< width).filter { x in stride(from: x, to: values.count, by: width).contains { values[$0] > 127 } }
        let rows = (0 ..< image.height).filter { y in values[y * width ..< (y + 1) * width].contains { $0 > 127 } }
        guard let left = columns.first, let right = columns.last, let top = rows.first, let bottom = rows.last else { return .zero }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    func testPatternsCoverTheCanvasAndStayCentred() throws {
        for (width, height) in [(1440, 2960), (1000, 1000), (512, 512), (256, 256), (100, 100), (100, 50), (3000, 1000)] {
            let side = min(width, height) / 5
            let full = svg("0 0 \(width) \(height)", "<rect width=\"\(width)\" height=\"\(height)\"/>")
            let mark = svg("0 0 \(width) \(height)", "<rect x=\"\(Double(width - side) / 2)\" y=\"\(Double(height - side) / 2)\" width=\"\(side)\" height=\"\(side)\"/>")
            let renderers: [(String, CGFloat, (Data) throws -> CGImage)] = [
                ("wallpaper", 1, { try XCTUnwrap(self.wallpaper($0)?.image?.makeImage()?.cgImage) }),
                ("wallpaper at 2x", 2, { try XCTUnwrap(self.wallpaper($0, scale: 2)?.image?.makeImage()?.cgImage) }),
                ("prepared", 1, { try self.favicon($0, size: self.canvas) }),
                ("tinted", 1, { try XCTUnwrap(createSvgImage($0, self.canvas, nil, nil, 1, false)) }),
            ]
            for (name, scale, render) in renderers {
                let label = "\(name) \(width)x\(height)"
                XCTAssertEqual(try drawnRect(render(full)), CGRect(x: 0, y: 0, width: 400 * scale, height: 800 * scale), label)
                let rect = try drawnRect(render(mark))
                XCTAssertEqual(rect.midX, 200 * scale, accuracy: 1.5 * scale, label)
                XCTAssertEqual(rect.midY, 400 * scale, accuracy: 1.5 * scale, label)
            }
        }
    }

    func testGiftSlotsMatchTheDrawnPattern() throws {
        for (width, height) in [(1440, 2960), (512, 512), (100, 100)] {
            let frame = "x=\"\(width / 2)\" y=\"\(height / 4)\" width=\"\(width / 10)\" height=\"\(width / 10)\""
            let data = svg("0 0 \(width) \(height)", "<g id=\"GiftPatterns\"><rect \(frame) fill=\"#ff00ff\"/></g><rect \(frame)/>")
            let slot = try XCTUnwrap(wallpaper(data, render: false)?.metadata?.slots.first).pixel
            let rect = try drawnRect(XCTUnwrap(wallpaper(data)?.image?.makeImage()?.cgImage))
            XCTAssertEqual(rect.minX, slot.x, accuracy: 1.5, "\(width)x\(height)")
            XCTAssertEqual(canvas.height - rect.maxY, slot.y, accuracy: 1.5, "\(width)x\(height)")
            XCTAssertEqual(rect.width, slot.w, accuracy: 1.5, "\(width)x\(height)")
        }
    }

    func testStyleSheetClassesKeepOutlines() throws {
        let outline = "fill:none;stroke:#000;stroke-width:4"
        func image(_ css: String, _ attribute: String) throws -> Data {
            let data = svg("0 0 400 800", "<style>\(css)</style><rect \(attribute) x=\"100\" y=\"300\" width=\"200\" height=\"200\"/>")
            return try XCTUnwrap(wallpaper(data)?.image?.data)
        }
        let expected = try image("", "style=\"\(outline)\"")
        for (css, name) in [
            (".st0{\(outline)}", "st0"),
            ("\n  .cls-1 {\n    fill: none;\n    stroke: #000;\n    stroke-width: 4;\n  }\n", "cls-1"),
            (".a_b{\(outline)}", "a_b"),
            (".st0,.st1{\(outline)}", "st0"),
            (".cls-1, .cls-2 { \(outline) }", "cls-2"),
            (".cls-1,.cls-2{fill:none}.cls-1{stroke:#000;stroke-width:4}", "cls-1"),
            (".st0{fill:red}.st0{\(outline)}", "st0"),
            ("/* v1.2 */ .st0{\(outline)}", "st0"),
            ("rect.st0{\(outline)}", "st0"),
            ("<![CDATA[.st0{\(outline)}]]>", "st0"),
        ] {
            XCTAssertEqual(try image(css, "class=\"\(name)\"") == expected, true, css)
        }
        XCTAssertFalse(try image(".other{\(outline)}", "class=\"st0\"") == expected)
    }

    func testPreparedLinesKeepTheirCapsAndJoins() throws {
        let size = CGSize(width: 100, height: 100)
        for cap in ["butt", "round", "square"] {
            for join in ["miter", "round", "bevel"] {
                let data = svg("0 0 100 100", "<path d=\"M30 80V30H80\" fill=\"none\" stroke=\"#000\" stroke-width=\"20\" stroke-linecap=\"\(cap)\" stroke-linejoin=\"\(join)\"/>")
                let expected = try alpha(XCTUnwrap(createSvgImage(data, size, nil, nil, 1, false)))
                XCTAssertEqual(try alpha(favicon(data, size: size)) == expected, true, "\(cap) \(join)")
            }
        }
    }

    func testAbsurdSizesAndStyleSheetsStayBounded() throws {
        let sizes = ["0", "-1", "-1440", "0.001", "1e-30", "1e9", "1e30", "3e38", "1e300", "nan", "inf", "-inf", ""]
        for width in sizes {
            for height in sizes + ["800"] {
                let label = "\(width) x \(height)"
                let data = svg("0 0 \(width) \(height)", "<g id=\"GiftPatterns\"><rect width=\"10\" height=\"10\" fill=\"#ff00ff\"/></g><rect width=\"400\" height=\"800\"/>")
                if let image = wallpaper(data)?.image {
                    XCTAssertEqual([image.width, image.height, image.data.count], [400, 800, 400 * 800 * 4], label)
                }
                if let metadata = wallpaper(data, render: false)?.metadata { XCTAssertTrue(metadata.isValid, label) }
                let input = DocumentFaviconInput(data: data, size: canvas, scale: 1, allowSVG: true)
                if let image = DocumentParser.renderFaviconSVG(input) { XCTAssertEqual(image.size, canvas, label) }
            }
        }
        for edge in ["1e400", "-1e400", "nan"] {
            let data = svg("0 0 400 800", "<g id=\"GiftPatterns\"><rect x=\"\(edge)\" width=\"\(edge)\" height=\"10\" fill=\"#ff00ff\"/></g>")
            if let metadata = wallpaper(data, render: false)?.metadata { XCTAssertTrue(metadata.isValid, edge) }
        }
        let repeated = String(repeating: ".a,", count: 20_000) + ".a{" + String(repeating: "fill:none;", count: 20_000) + "}"
        XCTAssertEqual(wallpaper(svg("0 0 400 800", "<style>\(repeated)</style><rect class=\"a\" width=\"400\" height=\"800\"/>"))?.image?.data.contains { $0 != 0 }, false)
    }

    func testStylesRespectTheWorkingMemoryLimit() throws {
        let shapes = String(repeating: "<rect class=\"a\" width=\"400\" height=\"800\"/>", count: 20)
        let data = svg("0 0 400 800", "<style>.a{\(String(repeating: "fill:none;", count: 30))}</style>\(shapes)")
        defer { SvgSetWorkingMemoryLimit(0) }
        for (limit, fits) in [(UInt(32 * 1024), false), (1024 * 1024, true)] {
            SvgSetWorkingMemoryLimit(limit)
            XCTAssertEqual(createSvgImage(data, canvas, nil, nil, 1, false) != nil, fits)
            XCTAssertEqual(SvgWorkingMemoryLimitExceeded(), !fits)
        }
    }

    func testBitmapPatternsAreTurnedUprightAndOtherDocumentsRefused() throws {
        let rotated = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAYAAAB/qH1jAAAAAXNSR0IArs4c6QAAAFBlWElmTU0AKgAAAAgAAgESAAMAAAABAAYAAIdpAAQAAAABAAAAJgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAABKADAAQAAAABAAAAAgAAAADy4sBAAAAAFElEQVQIHWP4r8bwnwEJMCGxwUwAQ8UCJ4qF0dQAAAAASUVORK5CYII="))
        let image = try XCTUnwrap(wallpaper(rotated)?.image)
        XCTAssertEqual([image.width, image.height], [2, 4])
        XCTAssertEqual(image.size, CGSize(width: 2, height: 4))
        XCTAssertEqual(image.data.prefix(8).map { $0 > 127 }, [true, false, false, true, true, false, false, true])
        XCTAssertNil(wallpaper(rotated, render: false))

        let document = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"80\"><rect width=\"40\" height=\"80\"/></svg>"
        XCTAssertNil(wallpaper(Data("<!DOCTYPE svg>\(document)".utf8)))
        XCTAssertNil(wallpaper(try XCTUnwrap("<?xml version=\"1.0\" encoding=\"utf-16\"?>\(document)".data(using: .utf16))))
        XCTAssertNil(wallpaper(try makeTestPDF()))
    }
}
