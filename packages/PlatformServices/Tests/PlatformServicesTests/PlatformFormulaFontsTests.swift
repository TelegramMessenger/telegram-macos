import XCTest
@testable import PlatformServices

final class PlatformFormulaFontsTests: XCTestCase {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf").standardizedFileURL
    private let fonts = Platform.headless().formulaFonts

    private func font() throws -> PlatformFormulaFont {
        try XCTUnwrap(fonts.font(contentsOf: Self.file))
    }

    private func bytes() throws -> [UInt8] {
        [UInt8](try Data(contentsOf: Self.file))
    }

    private func check(_ metrics: PlatformGlyphMetrics, _ advance: CGFloat, _ box: [CGFloat], scale: CGFloat = 1, _ name: String, line: UInt = #line) {
        let bounds = metrics.bounds
        XCTAssertEqual(metrics.advance, advance * scale, accuracy: 0.001, name, line: line)
        for (edge, wanted) in zip([bounds.minX, bounds.minY, bounds.maxX, bounds.maxY], box) {
            XCTAssertEqual(edge, wanted * scale, accuracy: 0.001, "\(name): \(bounds)", line: line)
        }
    }

    func testAFontFileIsLoadedOnceAndAnythingElseIsNoFont() throws {
        let fonts = fonts, lock = NSLock()
        var loaded: [PlatformFormulaFont?] = []
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            let font = fonts.font(contentsOf: Self.file)
            lock.withLock { loaded.append(font) }
        }
        XCTAssertTrue(loaded.allSatisfy { $0 != nil && $0 === loaded[0] })
        XCTAssertEqual(try font().unitsPerEm, 1000)
        XCTAssertNil(fonts.font(contentsOf: Self.file.appendingPathExtension("missing")))
        XCTAssertNil(fonts.font(contentsOf: Self.file.deletingLastPathComponent()))
        XCTAssertNil(fonts.font(contentsOf: URL(fileURLWithPath: #filePath)))
        XCTAssertNil(try fonts.font(contentsOf: XCTUnwrap(URL(string: "https://localhost/latinmodern-math.otf"))))
    }

    func testAFileOverTheSizeLimitIsNotLoaded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (size, loads) in [(1 << 20, true), ((1 << 20) + 1, false)] {
            let file = folder.appendingPathComponent("\(size).otf")
            try Data(bytes() + [UInt8](repeating: 0, count: size - bytes().count)).write(to: file)
            XCTAssertEqual(fonts.font(contentsOf: file) != nil, loads, "\(size)")
        }
    }

    func testAGlyphIsFoundByItsNameAndItsCharacter() throws {
        let font = try font(), glyph = font.glyph(named: "summation")
        XCTAssertEqual(glyph, 2294)
        XCTAssertEqual(font.name(of: glyph), "summation")
        XCTAssertEqual(font.glyph(for: "\u{2211}"), glyph)
        XCTAssertEqual(font.glyph(for: "("), font.glyph(named: "parenleft"))
        XCTAssertEqual(font.name(of: font.glyph(for: "\u{1D465}")), "u1D465")
        let scalars = (0...0x1FFFF).compactMap(UnicodeScalar.init)
        let mapped = scalars.map { Int(font.glyph(for: Character($0))) }.filter { $0 > 0 }
        XCTAssertEqual(mapped.count, 1441)
        XCTAssertEqual(mapped.reduce(0, +), 2_643_115)
        XCTAssertEqual((0..<3515).filter { font.glyph(named: font.name(of: $0)) == $0 }.count, 3515)
    }

    func testAMissingGlyphIsZero() throws {
        let font = try font()
        XCTAssertEqual(font.glyph(named: "no such glyph"), 0)
        XCTAssertEqual(font.glyph(for: "\u{6F22}"), 0)
        XCTAssertEqual(font.glyph(for: "\u{1F600}"), 0)
        XCTAssertEqual(font.glyph(for: "x\u{301}"), font.glyph(named: "x"))
        XCTAssertEqual(font.glyph(for: "x\u{20E3}"), 0)
        XCTAssertEqual(font.name(of: .max), "")
        check(font.metrics(of: .max, size: 10), 0, [0, 0, 0, 0], "no glyph")
        check(font.metrics(of: "\u{6F22}", size: 1000), 280, [0, 0, 0, 0], "missing character")
    }

    func testMetricsAreTheFontValuesAtTheSize() throws {
        let font = try font()
        let expected: [(name: String, advance: CGFloat, box: [CGFloat])] = [
            ("space", 332, [0, 0, 0, 0]),
            ("parenleft", 389, [101, -248, 332, 748]),
            ("one", 500, [89, 0, 419, 666]),
            ("u1D465", 572, [29, -11, 527, 442]),
            ("integral.v1", 999, [56, -861, 943, 1361]),
            ("summation.v1", 1444, [56, -450, 1387, 950]),
            ("radical.v1", 1000, [110, -350, 1020, 850]),
            ("less", 778, [77.25, -47.065284, 700.558339, 547.065284]),
            ("zeta", 530, [70.499359, -205, 487.321374, 697]),
        ]
        for (name, advance, box) in expected {
            for size in [CGFloat(10), 1000] {
                check(font.metrics(of: font.glyph(named: name), size: size), advance, box, scale: size / 1000, name)
            }
        }
        let every = (0..<3515).map { font.metrics(of: $0, size: 1000) }
        XCTAssertEqual(every.reduce(CGFloat(0)) { $0 + $1.advance }, 2_639_662)
        for (edge, sum) in [(\CGRect.minX, 186_703.023366), (\.minY, -224_143.077048), (\.maxX, 2_454_561.004155), (\.maxY, 2_206_970.176060)] {
            XCTAssertEqual(every.reduce(CGFloat(0)) { $0 + $1.bounds[keyPath: edge] }, sum, accuracy: 0.001)
        }
    }

    func testTextIsMeasuredAcrossItsGlyphs() throws {
        let font = try font()
        check(font.metrics(of: "", size: 1000), 0, [0, 0, 0, 0], "empty")
        check(font.metrics(of: " ", size: 1000), 332, [0, 0, 0, 0], "space")
        check(font.metrics(of: "((", size: 1000), 778, [101, -248, 721, 748], "((")
        check(font.metrics(of: " 1( ", size: 20), 1553, [421, -248, 1164, 748], scale: 0.02, " 1( ")
    }

    private func withSystemText<T>(_ body: (BlockText) throws -> T) rethrows -> T {
        let before = Platform.formulaText, text = BlockText()
        Platform.formulaText = text
        defer { Platform.formulaText = before }
        return try body(text)
    }

    func testLettersOutsideTheFontAreMeasuredBySystemText() throws {
        let font = try font()
        withSystemText { text in
            check(font.metrics(of: "\u{434}\u{430}", size: 20), 40, [0, -5, 40, 15], "Cyrillic")
            check(font.metrics(of: "((", size: 1000), 778, [101, -248, 721, 748], "((")
            check(font.metrics(of: "(\u{434}(", size: 20), 20 + 2 * 0.389 * 20, [0.101 * 20, -5, 20 + 0.389 * 20 + 0.332 * 20, 15], "mixed")
            XCTAssertEqual(text.asked, ["\u{434}\u{430}", "\u{434}"])
        }
        check(font.metrics(of: "\u{434}", size: 1000), 280, [0, 0, 0, 0], "no system text")
    }

    func testAForeignWordIsShapedInOnePart() throws {
        let font = try XCTUnwrap(font() as? OpenTypeFormulaFont)
        let text = BlockText()
        func parts(_ words: String) -> [String] { font.pieces(of: words, with: text).map { ($0.isForeign ? "+" : "-") + $0.text } }
        XCTAssertEqual(parts(""), [])
        XCTAssertEqual(parts("if x, 5 > 0"), ["-if x, 5 > 0"])
        XCTAssertEqual(parts("\u{434}\u{430}, 5 \u{43D}\u{435}\u{442}."), ["+\u{434}\u{430}", "-, 5 ", "+\u{43D}\u{435}\u{442}", "-."])
        XCTAssertEqual(parts("\u{645}\u{631}\u{62D}\u{628}\u{627} \u{628}\u{643}"), ["+\u{645}\u{631}\u{62D}\u{628}\u{627} \u{628}\u{643}"])
        XCTAssertEqual(parts("x \u{434} y \u{4E2D}\u{6587}"), ["-x ", "+\u{434}", "- y ", "+\u{4E2D}\u{6587}"])
        XCTAssertEqual(parts("abc \u{5D0}\u{5D1} 25 (x)"), ["+abc \u{5D0}\u{5D1} 25 (x)"])
        XCTAssertEqual(parts("\u{1D44E}\u{5D0}"), ["-\u{1D44E}", "+\u{5D0}"])
        XCTAssertEqual(parts(String(repeating: "\u{434}", count: 300) + " \u{434}").map(\.count), [257, 45, 2, 2])
    }

    func testLettersOutsideTheFontAreDrawnBySystemText() throws {
        let font = try font()
        func rows(_ text: String, at x: CGFloat, color: PlatformColor = PlatformColor(red: 1, green: 0, blue: 0)) throws -> [[UInt8]] {
            let marks = [PlatformFormulaMark.text(text, size: 4, at: CGPoint(x: x, y: 1), origin: CGPoint(x: 0, y: 1))]
            let drawing = PlatformFormulaDrawing(font: font, size: CGSize(width: 8, height: 8), marks: marks)
            let bytes = Array(try XCTUnwrap(drawing.raster(scale: 1, color: color)?.pixels?.premultipliedRGBA))
            return (0..<8).map { row in (0..<8).map { bytes[(row * 8 + $0) * 4 + 3] } }
        }
        XCTAssertEqual(try rows("\u{434}", at: 2), Array(repeating: Array(repeating: 0, count: 8), count: 8))
        try withSystemText { _ in
            let full: [UInt8] = [0, 0, 255, 255, 255, 255, 0, 0], empty = [UInt8](repeating: 0, count: 8)
            XCTAssertEqual(try rows("\u{434}", at: 2), [empty, empty, empty, full, full, full, full, empty])
            XCTAssertEqual(try rows("\u{434}", at: -2)[4], [255, 255, 0, 0, 0, 0, 0, 0])
            XCTAssertEqual(try rows("\u{434}", at: 6)[4], [0, 0, 0, 0, 0, 0, 255, 255])
            XCTAssertEqual(try rows("\u{434}", at: 2, color: PlatformColor(red: 1, green: 0, blue: 0, alpha: 0.5))[4], [0, 0, 128, 128, 128, 128, 0, 0])
        }
    }

    func testFormulaRulesClipAndKeepPremultipliedCoverage() throws {
        let font = try font()
        let ink = PlatformColor(red: 1, green: 0.5, blue: 0, alpha: 0.5)
        func pixels(_ marks: [PlatformFormulaMark]) throws -> [UInt8] {
            let drawing = PlatformFormulaDrawing(font: font, size: CGSize(width: 4, height: 2), marks: marks)
            return Array(try XCTUnwrap(drawing.raster(scale: 1, color: ink)?.pixels?.premultipliedRGBA))
        }
        let rule = PlatformFormulaMark.line(from: CGPoint(x: -1, y: 1.5), to: CGPoint(x: 2.5, y: 1.5), thickness: 1, round: false)
        let expected: [UInt8] = [128, 64, 0, 128, 128, 64, 0, 128, 64, 32, 0, 64] + Array(repeating: 0, count: 20)
        XCTAssertEqual(try pixels([rule]), expected)
        XCTAssertEqual(try pixels([rule, rule]), expected)
        let cap = PlatformFormulaMark.line(from: CGPoint(x: 1, y: 0.5), to: CGPoint(x: 3, y: 0.5), thickness: 1, round: true)
        let rounded = try pixels([cap])
        XCTAssertEqual(rounded[19], rounded[31])
        XCTAssertTrue((1..<128).contains(rounded[19]))
        XCTAssertEqual(rounded[23], 128)
        XCTAssertEqual(rounded[27], 128)
    }

    func testFormulaGlyphsUseStretchedOffsetsAndCloseEachContour() throws {
        let square = try XCTUnwrap(font([139, 139, 21, 141, 141, 137, 6, 14]))
        let pair = PlatformFormulaMark.glyphs([0, 0], offsets: [.zero, CGPoint(x: 3, y: 1)], size: 1000, stretch: 2, at: CGPoint(x: 1, y: 0))
        let rule = PlatformFormulaMark.line(from: CGPoint(x: 1, y: 1), to: CGPoint(x: 5, y: 1), thickness: 1, round: false)
        let drawing = PlatformFormulaDrawing(font: square, size: CGSize(width: 12, height: 3), marks: [pair, rule])
        let image = try XCTUnwrap(drawing.raster(scale: 1, color: PlatformColor(red: 1, green: 1, blue: 1)))
        let pixels = try XCTUnwrap(image.pixels?.premultipliedRGBA)
        for y in 0..<3 {
            for x in 0..<12 {
                let filled = y > 0 && (1..<5).contains(x) || y < 2 && (7..<11).contains(x)
                XCTAssertEqual(pixels[(y * 12 + x) * 4 + 3], filled ? 255 : 0)
            }
        }
    }

    func testFormulaRasterRejectsInvalidSizesAndMarks() throws {
        let font = try font()
        func render(_ marks: [PlatformFormulaMark] = [], _ scale: CGFloat = 1, _ color: PlatformColor = .init(red: 0, green: 0, blue: 0)) -> PlatformImage? {
            PlatformFormulaDrawing(font: font, size: CGSize(width: 8, height: 4), marks: marks).raster(scale: scale, color: color)
        }
        for size in [CGFloat.nan, .infinity, -.infinity, 0, -1, 10000] { XCTAssertNil(render([], size)) }
        XCTAssertNil(render([], 1, .init(red: .nan, green: 0, blue: 1)))
        XCTAssertNil(render([.glyphs([.max], offsets: [.zero], size: 16, stretch: 1, at: .zero)]))
        XCTAssertNil(render([.glyphs([1], offsets: [], size: 16, stretch: 1, at: .zero)]))
        XCTAssertNil(render([.text("x", size: .infinity, at: .zero, origin: .zero)]))
        XCTAssertNil(render([.line(from: .zero, to: CGPoint(x: CGFloat.nan, y: 2), thickness: 1, round: false)]))
        XCTAssertNil(render([.line(from: .zero, to: .zero, thickness: -1, round: true)]))
        XCTAssertNil(render([], 1, .init(space: .sRGB, components: [1, 1])))
    }

    func testEveryFontIsAskedOnlyForPicturesWithinTheLimits() {
        let font = RecordingFormulaFont(), dot = PlatformFormulaMark.line(from: .zero, to: .zero, thickness: 1, round: true)
        func draw(_ width: CGFloat, _ height: CGFloat, marks: Int = 1, scale: CGFloat = 1, color: PlatformColor = .init(red: 0, green: 0, blue: 0)) {
            XCTAssertNil(PlatformFormulaDrawing(font: font, size: CGSize(width: width, height: height), marks: Array(repeating: dot, count: marks)).raster(scale: scale, color: color))
        }
        for (width, height) in [(16_385, 1), (1, 16_385), (4097, 4096), (0, 1), (-1, 1), (.infinity, 1), (1, .nan)] as [(CGFloat, CGFloat)] { draw(width, height) }
        for scale in [CGFloat.nan, .infinity, 0, -1, 16_385] { draw(1, 1, scale: scale) }
        draw(1, 1, marks: 65_537)
        draw(1, 1, color: .init(space: .sRGB, components: [0, 1]))
        draw(1, 1, color: .init(red: 2, green: 0, blue: 0))
        XCTAssertTrue(font.asked.isEmpty)
        draw(16_384, 1024, marks: 65_536)
        draw(10.2, 3, scale: 2)
        XCTAssertEqual(font.asked, [[16_384, 1024], [21, 6]])
    }

    func testLargeRoundDotStillCoversTheCanvas() throws {
        let point = CGPoint(x: 2, y: -9e199)
        let dot = PlatformFormulaMark.line(from: point, to: point, thickness: 2e200, round: true)
        let drawing = PlatformFormulaDrawing(font: try font(), size: CGSize(width: 4, height: 4), marks: [dot])
        let image = try XCTUnwrap(drawing.raster(scale: 1, color: PlatformColor(red: 1, green: 1, blue: 1)))
        XCTAssertEqual(image.pixels?.premultipliedRGBA, Data(repeating: 255, count: 64))
    }

    func testFormulaRasterBoundsWorkEvenForClippedCaps() throws {
        let point = CGPoint(x: -100_000, y: 0)
        let dot = PlatformFormulaMark.line(from: point, to: point, thickness: 32_768, round: true)
        let size = CGSize(width: 1, height: 16_384)
        let drawing = PlatformFormulaDrawing(font: try font(), size: size, marks: Array(repeating: dot, count: 17))
        XCTAssertNil(drawing.raster(scale: 1, color: PlatformColor(red: 0, green: 0, blue: 0)))
    }

    func testFormulaRasterHandlesOddDimensionsTransparentInkAndEmptyMarks() throws {
        let font = try font()
        let ink = PlatformColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 0.5)
        let clear = PlatformColor(red: 1, green: 1, blue: 1, alpha: 0)
        for (w, h) in [(1, 1), (3, 1), (1, 3), (3, 5), (7, 13)] {
            let empty = PlatformFormulaDrawing(font: font, size: CGSize(width: w, height: h), marks: [])
            let emptyImg = try XCTUnwrap(empty.raster(scale: 1, color: ink))
            XCTAssertEqual(emptyImg.pixels?.premultipliedRGBA, Data(repeating: 0, count: w * h * 4))

            let mark = PlatformFormulaMark.line(from: CGPoint(x: 0, y: CGFloat(h) / 2), to: CGPoint(x: CGFloat(w), y: CGFloat(h) / 2), thickness: CGFloat(h), round: false)
            let filled = PlatformFormulaDrawing(font: font, size: CGSize(width: w, height: h), marks: [mark])
            let filledImg = try XCTUnwrap(filled.raster(scale: 1, color: ink))
            let bytes = Array(try XCTUnwrap(filledImg.pixels?.premultipliedRGBA))
            XCTAssertEqual(bytes.count, w * h * 4)
            XCTAssertTrue(bytes.enumerated().allSatisfy { $0.offset % 4 != 3 || $0.element == 128 })

            let clearImg = try XCTUnwrap(filled.raster(scale: 1, color: clear))
            XCTAssertEqual(clearImg.pixels?.premultipliedRGBA, Data(repeating: 0, count: w * h * 4))
        }
    }

    func testFormulaRasterNodeGrowthConcurrentOutlineCacheAndStepBudget() throws {
        let font = try font()
        let glyph = font.glyph(named: "summation.v1")
        let tall = PlatformFormulaDrawing(
            font: font,
            size: CGSize(width: 240, height: 320),
            marks: [.glyphs([glyph], offsets: [.zero], size: 220, stretch: 1, at: CGPoint(x: 10, y: 110))]
        )
        let reference = try XCTUnwrap(tall.raster(scale: 2, color: PlatformColor(red: 0, green: 0, blue: 0))?.pixels?.premultipliedRGBA)
        XCTAssertTrue(reference.contains { $0 != 0 })

        let lock = NSLock()
        var mismatches = 0
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let current = tall.raster(scale: 2, color: PlatformColor(red: 0, green: 0, blue: 0))?.pixels?.premultipliedRGBA
            if current != reference { lock.withLock { mismatches += 1 } }
        }
        XCTAssertEqual(mismatches, 0)

        let zero = font.glyph(named: "zero")
        let multi = PlatformFormulaDrawing(
            font: font,
            size: CGSize(width: 120, height: 48),
            marks: [
                .glyphs([zero, font.glyph(named: "m"), font.glyph(named: "W")], offsets: [.zero, CGPoint(x: 24, y: 0), CGPoint(x: 56, y: 0)], size: 24, stretch: 1, at: CGPoint(x: 4, y: 10)),
                .line(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 42, y: 42), thickness: 2, round: true),
            ]
        )
        let first = try XCTUnwrap(multi.raster(scale: 2, color: PlatformColor(red: 0.4, green: 0.6, blue: 0.2, alpha: 0.8))?.pixels?.premultipliedRGBA)
        let second = try XCTUnwrap(multi.raster(scale: 2, color: PlatformColor(red: 0.4, green: 0.6, blue: 0.2, alpha: 0.8))?.pixels?.premultipliedRGBA)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.contains { $0 != 0 })
    }

    func testADamagedFontIsRejected() throws {
        let small = file([32, 10, 14], subroutines: [[11]], characters: [(0x41, 0x41, 0)])
        XCTAssertNotNil(OpenTypeFormulaFont(small))
        for length in small.indices { XCTAssertNil(OpenTypeFormulaFont(Array(small[..<length])), "\(length) bytes") }
        let good = try bytes()
        for length in [12, 300, 200_000, 427_110, 442_200] { XCTAssertNil(OpenTypeFormulaFont(Array(good[..<length])), "\(length) bytes") }
        for (table, offset) in [("head", 18), ("hhea", 34), ("maxp", 4), ("cmap", 2), ("CFF ", 1_000)] {
            var damaged = good
            let start = try XCTUnwrap(good.indices.first { good[$0..<$0 + 4].elementsEqual(table.utf8) }) + 8
            let at = good[start..<start + 4].reduce(0) { $0 << 8 | Int($1) } + offset
            damaged.replaceSubrange(at..<at + 2, with: [0, 0])
            XCTAssertNil(OpenTypeFormulaFont(damaged), table)
        }
    }

    func testRandomDamageNeverStopsTheProcess() throws {
        let good = try bytes()
        var random = Generator(state: 7), rejected = 0
        for round in 0..<30 {
            var damaged = good
            for _ in 0..<3 { damaged[Int.random(in: 0..<(round % 2 == 0 ? good.count : 1_000), using: &random)] = .random(in: 0...255, using: &random) }
            guard let font = OpenTypeFormulaFont(damaged) else {
                rejected += 1
                continue
            }
            for glyph in 0..<UInt16(4_000) { _ = font.metrics(of: glyph, size: 10) }
            _ = font.metrics(of: "x+1 \u{6F22}", size: 10)
        }
        XCTAssertTrue((1..<30).contains(rejected), "\(rejected)")
    }

    func testAPrivateAreaBeforeTheFontIsRejected() {
        XCTAssertNil(OpenTypeFormulaFont(file([14], area: [-1, 10])))
        XCTAssertNil(OpenTypeFormulaFont(file([14], area: [2, -1000])))
    }

    func testTheLastAdvanceServesTheGlyphsAfterIt() {
        let font = OpenTypeFormulaFont(file([14], glyphs: 2))
        XCTAssertEqual((0...2).map { font?.metrics(of: $0, size: 1000).advance }, [500, 500, 0])
    }

    func testCharsetRangesMustFillExactlyTheRemainingGlyphs() {
        let font = OpenTypeFormulaFont(file([14], glyphs: 3, charset: [2, 0, 228, 0, 1]))
        XCTAssertEqual((0...2).map { font?.name(of: $0) }, [".notdef", "zcaron", "exclamsmall"])
        XCTAssertNil(OpenTypeFormulaFont(file([14], glyphs: 3, charset: [2, 0, 228, 0, 2])))
        XCTAssertEqual(OpenTypeFormulaFont(file([14], glyphs: 3, charset: [2, 0, 1, 0, 0, 0, 1, 0, 0]))?.glyph(named: "space"), 1)
    }

    func testACharacterOutsideTheGlyphsIsRejected() {
        XCTAssertEqual(font([14], characters: [(0x41, 0x41, 0)])?.glyph(for: "A"), 0)
        XCTAssertNil(font([14], characters: [(0x41, 0x41, 1)]))
        XCTAssertNil(font([14], characters: [(0x41, 0x42, 0)]))
        XCTAssertNil(font([14], characters: [(0x41, 0x41, 0), (0x41, 0x41, 0)]))
        XCTAssertNil(font([14], characters: [(0x42, 0x41, 0)]))
    }

    func testAnOutlineRunsOnlyKnownCompleteCommands() {
        let square: [UInt8] = [149, 149, 21, 239, 239, 39, 6]
        XCTAssertEqual(font(square + [14])?.metrics(of: 0, size: 1000).bounds, CGRect(x: 10, y: 10, width: 100, height: 100))
        let signed: [UInt8] = [28, 255, 254, 247, 0, 251, 0, 140, 5, 14]
        XCTAssertEqual(font(signed)?.metrics(of: 0, size: 1000).bounds, CGRect(x: -110, y: 0, width: 110, height: 109))
        XCTAssertNil(font([29, 0, 0, 0, 1, 6, 14]))
        XCTAssertNil(font([139, 139, 139, 30, 14]))
        XCTAssertNil(font(square))
        XCTAssertNil(font(square + [28]))
        XCTAssertNil(font(square + [139, 13, 14]))
        XCTAssertNil(font([21, 14]))
        XCTAssertNil(font([139, 5, 14]))
        XCTAssertNil(font([10, 14]))
        XCTAssertNil(font([139, 10, 14]))
    }

    func testABoxReachesTheTurnsOfACurveAndLinesInEveryDirection() {
        func box(_ numbers: [Int], _ command: UInt8) -> CGRect? {
            font([139, 139, 21] + numbers.map { UInt8(139 + $0) } + [command, 14])?.metrics(of: 0, size: 1000).bounds
        }
        XCTAssertEqual(box([0, 100, 100, 0, 0, -100], 8), CGRect(x: 0, y: 0, width: 100, height: 75))
        XCTAssertEqual(box([0, -100, 100, 0, 0, 100], 8), CGRect(x: 0, y: -75, width: 100, height: 75))
        XCTAssertEqual(box([10, 20, 30, 40, 50, 60], 8), CGRect(x: 0, y: 0, width: 90, height: 120))
        XCTAssertEqual(box([1, 2, 3, 4, 5, 6, 7, 8, 9], 30), CGRect(x: 0, y: 0, width: 26, height: 19))
        XCTAssertEqual(box([1, 2, 3, 4, 5, 6, 7, 8, 9], 31), CGRect(x: 0, y: 0, width: 17, height: 28))
        XCTAssertEqual(box([-10, 20, 30, -40], 5), CGRect(x: -10, y: -20, width: 30, height: 40))
        XCTAssertEqual(box([-10, 20, 30, -40], 6), CGRect(x: -10, y: -20, width: 30, height: 40))
        XCTAssertEqual(box([-10, 20, 30, -40], 7), CGRect(x: 0, y: -10, width: 20, height: 30).union(CGRect(x: -20, y: 20, width: 40, height: 0)))
    }

    func testOperandsAreLimited() {
        XCTAssertNotNil(font([UInt8](repeating: 139, count: 48) + [5, 14]))
        XCTAssertNil(font([UInt8](repeating: 139, count: 49) + [6, 14]))
    }

    func testSubroutineCallsAreLimited() {
        let call = { (number: Int) in [UInt8(32 + number), 10] }
        let chain = { (depth: Int) in (1...depth).map { ($0 < depth ? call($0) : [189, 6]) + [11] } }
        XCTAssertEqual(font(call(0) + [14], subroutines: chain(10))?.metrics(of: 0, size: 1000).bounds.width, 50)
        XCTAssertNil(font(call(0) + [14], subroutines: chain(11)))
        XCTAssertNil(font(call(0) + [14], subroutines: [call(0) + [11]]))
        XCTAssertNil(font(call(1) + [14], subroutines: chain(1)))
        let calls = { (number: Int) in Array(repeatElement(call(number), count: 100).joined()) + [11] }
        XCTAssertNil(font(call(0) + [14], subroutines: [calls(1), calls(2), calls(3), [11]]))
    }

    private func font(_ charstring: [UInt8], subroutines: [[UInt8]] = [], characters: [(Int, Int, Int)] = []) -> OpenTypeFormulaFont? {
        OpenTypeFormulaFont(file(charstring, subroutines: subroutines, characters: characters))
    }

    private func file(_ charstring: [UInt8], subroutines: [[UInt8]] = [], characters: [(Int, Int, Int)] = [], glyphs: Int = 1, area: [Int]? = nil, charset custom: [UInt8]? = nil) -> [UInt8] {
        let number = { (value: Int, size: Int) -> [UInt8] in (0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        let index = { (items: [[UInt8]]) -> [UInt8] in
            guard !items.isEmpty else { return [0, 0] }
            let ends = items.indices.map { items[...$0].joined().count + 1 }
            return number(items.count, 2) + [2] + ([1] + ends).flatMap { number($0, 2) } + items.joined()
        }
        let offset = { (value: Int) -> [UInt8] in [29] + number(value, 4) }
        let programs = index(Array(repeating: charstring, count: glyphs)), body = 38
        let charset: [UInt8] = custom ?? ([2] + (glyphs > 1 ? number(1, 2) + number(glyphs - 2, 2) : []))
        let area = area ?? [2, body + charset.count + programs.count]
        var top = offset(body) + [15]
        top += offset(body + charset.count) + [17]
        top += area.flatMap(offset) + [18]
        var outlines: [UInt8] = [1, 0, 4, 4]
        outlines += index([]) + index([top]) + index([])
        outlines += charset + programs
        outlines += [141, 19] + index(subroutines)
        let groups = characters.flatMap { number($0.0, 4) + number($0.1, 4) + number($0.2, 4) }
        let tables: [(String, [UInt8])] = [
            ("head", number(1000, 20)), ("hhea", number(1, 36)), ("hmtx", number(500, 2) + number(0, 2)), ("maxp", number(glyphs, 6)),
            ("cmap", number(1, 4) + number(12, 8) + number(12, 2) + number(16 + groups.count, 10) + number(characters.count, 4) + groups), ("CFF ", outlines),
        ]
        var records: [UInt8] = [], contents: [UInt8] = []
        for (name, table) in tables {
            records += Array(name.utf8) + number(12 + tables.count * 16 + contents.count, 8) + number(table.count, 4)
            contents += table
        }
        return Array("OTTO".utf8) + number(tables.count, 2) + number(0, 6) + records + contents
    }
}

private struct Generator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 32)
    }
}

private final class BlockText: PlatformFormulaText {
    private(set) var asked: [String] = []

    func width(of text: String, size: CGFloat) -> CGFloat {
        asked.append(text)
        return CGFloat(text.count) * size
    }

    func readsRightToLeft(_ text: String) -> Bool { text.unicodeScalars.contains { 0x590...0x8FF ~= $0.value } }

    func mask(of text: String, size: CGFloat, scale: CGFloat, x: CGFloat) -> PlatformTextMask? {
        let width = Int(CGFloat(text.count) * size * scale), height = Int(size * scale), below = height / 4
        return PlatformTextMask(x: Int(x * scale), y: below - height, width: width, height: height, bytes: [UInt8](repeating: 255, count: width * height))
    }
}

private final class RecordingFormulaFont: PlatformFormulaFont {
    let unitsPerEm = 1000
    private(set) var asked: [[Int]] = []

    func glyph(named name: String) -> UInt16 { 0 }
    func name(of glyph: UInt16) -> String { "" }
    func glyph(for character: Character) -> UInt16 { 0 }
    func metrics(of glyph: UInt16, size: CGFloat) -> PlatformGlyphMetrics { PlatformGlyphMetrics(advance: 0, bounds: .zero) }
    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics { PlatformGlyphMetrics(advance: 0, bounds: .zero) }
    func raster(_: PlatformFormulaDrawing, width: Int, height: Int, scale _: CGFloat, color _: PlatformColor) -> PlatformImage? {
        asked.append([width, height])
        return nil
    }
}
