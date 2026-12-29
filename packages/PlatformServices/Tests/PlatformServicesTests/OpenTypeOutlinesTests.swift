import FontFixtures
import Foundation
import PathRaster
@testable import PlatformServices
import XCTest

final class OpenTypeOutlinesTests: XCTestCase {
    private typealias Point = (x: Int, y: Int, isOnCurve: Bool)
    private typealias Part = (glyph: Int, flags: Int, values: [Int])

    private func simple(_ contours: [[Point]]) -> [UInt8] {
        let points = contours.joined(), ends = contours.reduce(into: [Int]()) { $0.append(($0.last ?? -1) + $1.count) }
        func steps(_ values: [Int]) -> [Int] { zip(values, [0] + values).map { $0 - $1 } }
        return TestFont.words([contours.count, 0, 0, 0, 0] + ends + [0]) + points.map { $0.isOnCurve ? 1 : 0 } + TestFont.words(steps(points.map(\.x)) + steps(points.map(\.y)))
    }

    private func composite(_ parts: [Part]) -> [UInt8] {
        TestFont.words([-1, 0, 0, 0, 0]) + parts.enumerated().flatMap { index, part in TestFont.words([part.flags | 3 | (index + 1 < parts.count ? 0x20 : 0), part.glyph] + part.values) }
    }

    private func font(_ glyphs: [[UInt8]], isLong: Bool = true) -> [UInt8] {
        let glyphs = glyphs.map { $0 + [UInt8](repeating: 0, count: $0.count % 2) }, places = glyphs.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) }
        let short = TestFont.words([4, 32, 0, 4, 0, 0, 0, 0x63, 0xFFFF, 0, 0x61, 0xFFFF, 1 - 0x61, 1, 0, 0]), long = TestFont.words([12, 0]) + TestFont.longs([28, 0, 1, 0x1F600, 0x1F601, 2])
        let tables: [(String, [UInt8])] = [
            ("OS/2", TestFont.words([2] + [Int](repeating: 0, count: 42) + [500, 700])), ("cmap", TestFont.words([0, 1, 3, isLong ? 10 : 1]) + TestFont.longs([12]) + (isLong ? long : short)), ("glyf", glyphs.flatMap { $0 }),
            ("head", TestFont.words([Int](repeating: 0, count: 9) + [1000] + [Int](repeating: 0, count: 15) + [isLong ? 1 : 0, 0])), ("hhea", TestFont.words([1, 0, 800, -200] + [Int](repeating: 0, count: 13) + [2])), ("hmtx", TestFont.words([600, 0, 250, 0, 0, 0])),
            ("kern", TestFont.words([0, 1, 0, 26, 1, 2, 0, 0, 0, 1, 2, -80, 1, 3, 40])), ("loca", isLong ? TestFont.longs(places) : TestFont.words(places.map { $0 / 2 })), ("maxp", TestFont.words([1, 0, glyphs.count])),
        ]
        return TestFont.sfnt(tables)
    }

    private func outlines(_ file: [UInt8]) -> OpenTypeOutlines? {
        OpenTypeFace.faces { offset, count in offset <= file.count - count ? Array(file[offset ..< offset + count]) : nil }.first.flatMap(OpenTypeOutlines.init)
    }

    private var square: [UInt8] { simple([[(0, 0, true), (0, 900, true), (900, 900, true), (900, 0, true)]]) }

    func testMetricsCharactersAndKerning() throws {
        for isLong in [true, false] {
            let font = try XCTUnwrap(outlines(font([[], square, square, square], isLong: isLong)))
            XCTAssertEqual([font.ascent, font.descent, font.xHeight], [0.8, 0.2, 0.5])
            XCTAssertEqual("`abcd\u{1F5FF}\u{1F600}\u{1F601}\u{1F602}\u{FFFF}".unicodeScalars.map { font.glyph(for: $0) }, isLong ? [nil, nil, nil, nil, nil, nil, 2, 3, nil, nil] : [nil, 1, 2, 3, nil, nil, nil, nil, nil, nil])
            XCTAssertEqual([0, 1, 2, 3].map(font.advance), [0.6, 0.25, 0.25, 0.25])
            XCTAssertEqual([font.kerning(1, 2), font.kerning(1, 3), font.kerning(2, 1), font.kerning(3, 3)], [-0.08, 0.04, 0, 0])
        }
    }

    func testOutlinesHaveExactPoints() throws {
        let bend = simple([[(0, 0, true), (300, 600, false), (600, 0, true)], [(0, 0, false), (0, 600, false), (600, 600, false), (600, 0, false)]])
        let parts = composite([(1, 0, [100, -200]), (1, 8, [0, 0, 0x2000]), (1, 0x40, [0, 0, 0x4000, -0x4000]), (1, 0x80, [900, 0, 0, 0x4000, -0x4000, 0])])
        for isLong in [true, false] {
            let font = try XCTUnwrap(outlines(font([[], square, bend, parts], isLong: isLong)))
            func rounded(_ point: SIMD2<Float>) -> SIMD2<Int> { SIMD2(Int((point.x * 1000).rounded()), Int((point.y * 1000).rounded())) }
            func corners(_ glyph: Int) -> [[SIMD2<Int>]] { font.outline(of: glyph).map { contour in stride(from: 0, to: contour.count, by: 3).map { rounded(contour[$0]) } } }
            XCTAssertEqual(corners(0), [])
            XCTAssertEqual(corners(1), [[SIMD2(0, 0), SIMD2(0, 900), SIMD2(900, 900), SIMD2(900, 0), SIMD2(0, 0)]])
            XCTAssertEqual(corners(2), [[SIMD2(0, 0), SIMD2(600, 0), SIMD2(0, 0)], [SIMD2(300, 0), SIMD2(0, 300), SIMD2(300, 600), SIMD2(600, 300), SIMD2(300, 0)]])
            XCTAssertEqual(font.outline(of: 2)[0][1 ... 2].map(rounded), [SIMD2(200, 400), SIMD2(400, 400)])
            XCTAssertEqual(corners(3), [[SIMD2(100, -200), SIMD2(100, 700), SIMD2(1000, 700), SIMD2(1000, -200), SIMD2(100, -200)], [SIMD2(0, 0), SIMD2(0, 450), SIMD2(450, 450), SIMD2(450, 0), SIMD2(0, 0)],
                                        [SIMD2(0, 0), SIMD2(0, -900), SIMD2(900, -900), SIMD2(900, 0), SIMD2(0, 0)], [SIMD2(900, 0), SIMD2(0, 0), SIMD2(0, 900), SIMD2(900, 900), SIMD2(900, 0)]])
            XCTAssertEqual(corners(4), [])
        }
    }

    func testPartsThatNeverEndHaveNoOutline() throws {
        let many = (0 ..< 5).map { index in composite([Part](repeating: (index + 4, 0, [0, 0]), count: 200)) }
        let font = try XCTUnwrap(outlines(font([[], square, composite([(2, 0, [0, 0])])] + many + [square, composite([(99, 0, [0, 0])])])))
        XCTAssertEqual([2, 3, 4, 9, .max].map { font.outline(of: $0).count }, [0, 0, 0, 0, 0])
        XCTAssertEqual([7, 8].map { font.outline(of: $0).count }, [200, 1])
    }

    func testAMissingPartIsReportedAndTheOthersAreDrawn() {
        let parts = composite([(9, 0, [0, 0]), (0, 0, [100, 0])]), file = FontBytes(square + parts)
        for places in [[0, square.count, file.count], [0, square.count]] {
            let outlines = TrueTypeOutlines(locations: FontBytes(TestFont.longs(places)), hasLongLocations: true, glyphs: 2, unitsPerEm: 1000, size: file.count, read: file.part)
            var room = TrueTypeOutlines.mostSteps
            let whole = outlines.outline(0, &room), damaged = outlines.outline(1, &room)
            XCTAssertEqual([whole.isWhole, damaged.isWhole], [true, false])
            XCTAssertEqual(damaged.contours, whole.contours.map { $0.map { $0 + PathPoint(0.1, 0) } })
        }
    }

    func testDamagedFontsAreReadWithinTheirBytes() throws {
        for isLong in [true, false] {
            let file = font([[], square, composite([(1, 8, [0, 0, 0x2000]), (1, 0, [1, 1])]), square], isLong: isLong)
            for index in file.indices {
                for value: UInt8? in [nil, 0, 0x7F, 0xFF] {
                    var bytes = Array(file[..<index])
                    if let value { bytes += [value] + file[(index + 1)...] }
                    guard let font = outlines(bytes) else { continue }
                    let points = (0 ... 3).flatMap { font.outline(of: $0).joined() }, widths = (0 ... 3).flatMap { [font.advance(of: $0), font.kerning(1, $0)] }
                    XCTAssertTrue(points.allSatisfy { $0.x.isFinite && $0.y.isFinite } && widths.allSatisfy(\.isFinite))
                    XCTAssertLessThan(points.count, 1 << 18)
                    XCTAssertLessThan(font.glyph(for: "a") ?? 0, 1 << 16)
                }
            }
        }
    }

    func testCFFCharsetCapsRangesToGlyphCount() {
        XCTAssertEqual(FontBytes([1, 0, 10, 2]).cffCharset(at: 0, glyphs: 3), [0, 10, 11])
        XCTAssertEqual(FontBytes([1, 0, 10, 2]).cffCharset(at: 0, glyphs: 4), [0, 10, 11, 12])
        XCTAssertEqual(FontBytes([2, 0, 10, 0, 2]).cffCharset(at: 0, glyphs: 3), [0, 10, 11])
        XCTAssertEqual(FontBytes([2, 0, 10, 0, 2]).cffCharset(at: 0, glyphs: 5), [0, 10, 11, 12])
        XCTAssertEqual(FontBytes([0, 0, 10, 0, 11]).cffCharset(at: 0, glyphs: 3), [0, 10, 11])
    }

    func testColorDodgeClampsNegativeBaseRegardlessOfOrder() {
        for bgr in [false, true] {
            XCTAssertEqual(PathBlend.dodge.mix(SIMD4(-0.5, 0, 0.25, 1), SIMD4(1, 0.5, 0.5, 1), bgr: bgr), SIMD4(0, 0, 0.5, 1))
            XCTAssertEqual(PathBlend.dodge.mix(SIMD4(-0.5, 0, 0.25, 1), SIMD4(0.5, 1, 0.5, 1), bgr: bgr), SIMD4(0, 0, 0.5, 1))
        }
    }
}
