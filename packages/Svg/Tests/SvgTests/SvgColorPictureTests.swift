import Foundation
@testable import Svg
import XCTest

final class SvgColorPictureTests: SvgPixelTestCase {
    private static let red = ##"<rect width="6" height="4" fill="red"/>"##

    private func rows(_ picture: SvgColorPicture?) throws -> [String] {
        try pixelRows(rgbaPixels(XCTUnwrap(picture?.image(scale: 1))), using: Self.textLetters)
    }

    private func image(_ attributes: String, link: String = "data:image/png;base64,AQ==") -> String { "<image href=\"\(link)\" \(attributes)/>" }

    func testThePictureAndItsSizeReachTheCaller() throws {
        XCTAssertEqual(try rows(SvgColorPicture(file(##"<rect x="1" y="1" width="3" height="2" fill="red"/><path d="M5 0h1v4h-1z" fill="#00f"/>"##))), [".....B", ".RRR.B", ".RRR.B", ".....B"])
        XCTAssertEqual(try rows(SvgColorPicture(file(##"<rect width="6" height="1" fill="red"/><text y="3">a</text>"##))), ["RRRRRR", "......", "......", "......"])
        for (frame, width, height) in [("width=\"20\" height=\"10\"", 20.0, 10.0), ("", 5, 3)] {
            let size = try XCTUnwrap(SvgColorPicture(file("<g transform=\"translate(2 2)\"><path d=\"M1 1h5v3\"/></g>", frame)), frame).size
            XCTAssertEqual([size.width, size.height], [width, height], frame)
        }
        XCTAssertEqual(SvgColorPicture(file(Self.red))?.image(scale: 2.1).map { [$0.width, $0.height] }, [13, 9])
        for scale in [0, -1, .nan, .infinity] as [CGFloat] { XCTAssertNil(SvgColorPicture(file(""))?.image(scale: scale)) }
    }

    func testEmbeddedPicturesComeFromTheReader() throws {
        var asked: [Data] = []
        let reader: SvgPictureReader = { file, allows in
            asked.append(file)
            guard file.first == 1, allows(2) else { return nil }
            return SvgRasterImage(width: 1, height: 2, bytesPerRow: 8, pixels: [0, 0, 255, 255, 9, 9, 9, 9, 255, 0, 0, 255, 9, 9, 9, 9])
        }
        let small = image("width=\"1\" height=\"2\""), none = [String](repeating: "......", count: 4)
        XCTAssertEqual(try rows(SvgColorPicture(file(small), reader: reader)), ["R.....", "B.....", "......", "......"])
        XCTAssertEqual(try rows(SvgColorPicture(file(image("width=\"4\" height=\"4\"", link: "data:,x")), reader: reader)), none)
        for link in ["file:///etc/hosts", "http://127.0.0.1/a.png"] { XCTAssertEqual(try rows(SvgColorPicture(file(image("width=\"4\" height=\"4\"", link: link)), reader: reader)), none, link) }
        XCTAssertEqual(asked, [Data([1]), Data("x".utf8)])
        XCTAssertEqual(try rows(SvgColorPicture(file(small))), none)
        XCTAssertEqual(SvgColorPicture(file(image("width=\"9\""), ""), reader: reader)?.size, CGSize(width: 9, height: 18))
    }

    func testEmbeddedPicturesShareTheirLimit() throws {
        let both = file(image("width=\"1\" height=\"1\"") + image("x=\"1\" width=\"1\" height=\"1\""))
        for (pixels, row) in [(1 << 25, "......"), (9_000_000, "R....."), (4, "RR....")] {
            let reader: SvgPictureReader = { _, allows in allows(pixels) ? SvgRasterImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 255, 255]) : nil }
            XCTAssertEqual(try rows(SvgColorPicture(both, reader: reader))[0], row, "\(pixels)")
        }
    }

    func testTextAndEffectsKeepTheirOwnLimits() throws {
        func image(_ body: String, bytes: Int = 1 << 28) throws -> (row: [UInt8], stats: SvgRenderStats) {
            let picture = try XCTUnwrap(SvgColorPicture(file("<g font-size=\"1\">\(body)</g>"), fonts: { _ in [BlockFont()] }))
            let drawn = try XCTUnwrap(picture.render(scale: 1, mostWork: 1 << 18, mostBytes: bytes))
            return (Array(drawn.image.pixels[24 ..< 28]), drawn.stats)
        }
        let text = ##"<g filter="drop-shadow(0 1px blue)"><text y="1" fill="red">a</text></g>"##
        let blurs = "<filter id=\"f\">\(String(repeating: "<feGaussianBlur stdDeviation=\"2\"/>", count: 20))</filter>" + String(repeating: ##"<rect x="3" width="3" height="4" filter="url(#f)"/>"##, count: 400)
        let both = try image(text), small = try image(text, bytes: 0), after = try image(blurs + text)
        XCTAssertEqual([both.row, small.row, after.row], [[255, 0, 0, 255], [0, 0, 0, 0], [0, 0, 0, 0]])
        XCTAssertGreaterThan(both.stats.effects, 0)
        XCTAssertGreaterThan(small.stats.aside, both.stats.aside)
        XCTAssertEqual([both.stats.hasEffects, after.stats.hasEffects], [true, false])
    }

    func testFilesThatCannotBeDrawnHaveNoPicture() {
        for data in [Data(), Data("<svg viewBox=\"0 0 1 1\"><g></svg>".utf8), Data("<svg/>".utf8), Data([0xff, 0xfe, 0x3c, 0]), Data(repeating: 32, count: 1 << 23) + file("")] { XCTAssertNil(SvgColorPicture(data), "\(data.count)") }
        XCTAssertNil(SvgColorPicture(file("", "width=\"100000\" height=\"100000\""))?.image(scale: 1))
        XCTAssertNil(SvgColorPicture(file("<path d=\"M0 0" + String(repeating: "l5 4-5-4", count: 20000) + "\"/>"))?.render(scale: 1, mostWork: 1 << 18))
    }

    func testTheDeepestPictureNeedsLittleStack() {
        let group = ##"<g opacity=".9" clip-path="url(#a)" mask="url(#b)" filter="drop-shadow(0 0 red)">"##
        let deep = file(##"<clipPath id="a"><rect width="6" height="4"/></clipPath><mask id="b"><rect width="6" height="4" fill="#fff"/></mask>"## + String(repeating: group, count: 60) + Self.red + String(repeating: "</g>", count: 60))
        let done = expectation(description: "drawn")
        let thread = Thread {
            XCTAssertNotNil(SvgColorPicture(deep)?.image(scale: 1))
            done.fulfill()
        }
        thread.stackSize = 1 << 19
        thread.start()
        wait(for: [done], timeout: 60)
    }
}
