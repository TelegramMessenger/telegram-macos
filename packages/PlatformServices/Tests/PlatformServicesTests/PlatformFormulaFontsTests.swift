import PlatformTestSupport
import XCTest
import PlatformServices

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

    func testAFontFileIsLoadedOnceAndAnythingElseIsNoFont() throws {
        let fonts = fonts, lock = NSLock()
        var loaded: [PlatformFormulaFont?] = []
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            let font = fonts.font(contentsOf: Self.file)
            lock.withLock { loaded.append(font) }
        }
        XCTAssertTrue(loaded.allSatisfy { $0 != nil && $0 === loaded[0] })
        XCTAssertNil(fonts.font(contentsOf: Self.file.appendingPathExtension("missing")))
        XCTAssertNil(fonts.font(contentsOf: Self.file.deletingLastPathComponent()))
        XCTAssertNil(fonts.font(contentsOf: URL(fileURLWithPath: #filePath)))
        XCTAssertNil(try fonts.font(contentsOf: XCTUnwrap(URL(string: "https://localhost/latinmodern-math.otf"))))
    }

    func testAFileOverTheSizeLimitIsNotLoaded() throws {
        let folder = temporaryFolder()
        for (size, loads) in [(1 << 20, true), ((1 << 20) + 1, false)] {
            let file = folder.appendingPathComponent("\(size).otf")
            try Data(bytes() + [UInt8](repeating: 0, count: size - bytes().count)).write(to: file)
            XCTAssertEqual(fonts.font(contentsOf: file) != nil, loads, "\(size)")
        }
    }

    private func withSystemText<T>(_ body: () throws -> T) rethrows -> T {
        let before = Platform.formulaText
        Platform.formulaText = BlockText()
        defer { Platform.formulaText = before }
        return try body()
    }

    func testLettersOutsideTheFontAreMeasuredBySystemText() throws {
        let font = try font()
        withSystemText {
            let metrics = font.metrics(of: "\u{434}\u{430}", size: 20)
            XCTAssertEqual(metrics.advance, 40)
            XCTAssertEqual(metrics.bounds, CGRect(x: 0, y: -5, width: 40, height: 20))
        }
        XCTAssertEqual(font.metrics(of: "\u{434}", size: 1000).advance, 0)
    }

    func testLettersOutsideTheFontAreDrawnBySystemText() throws {
        let font = try font()
        func rows(_ text: String, at x: CGFloat, color: PlatformColor = PlatformColor(red: 1, green: 0, blue: 0)) throws -> [[UInt8]] {
            let marks = [PlatformFormulaMark.foreign(text, size: 4, at: CGPoint(x: x, y: 2))]
            let drawing = PlatformFormulaDrawing(font: font, size: CGSize(width: 8, height: 8), marks: marks)
            let bytes = Array(try XCTUnwrap(drawing.raster(scale: 1, color: color)?.pixels?.premultipliedRGBA))
            return (0..<8).map { row in (0..<8).map { bytes[(row * 8 + $0) * 4 + 3] } }
        }
        XCTAssertEqual(try rows("\u{434}", at: 2), Array(repeating: Array(repeating: 0, count: 8), count: 8))
        try withSystemText {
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
        let font = try font(), sum: UInt16 = 2308, zero: UInt16 = 17, m: UInt16 = 78, w: UInt16 = 56
        let tall = PlatformFormulaDrawing(
            font: font,
            size: CGSize(width: 240, height: 320),
            marks: [.glyphs([sum], offsets: [.zero], size: 220, stretch: 1, at: CGPoint(x: 10, y: 110))]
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

        let multi = PlatformFormulaDrawing(
            font: font,
            size: CGSize(width: 120, height: 48),
            marks: [
                .glyphs([zero, m, w], offsets: [.zero, CGPoint(x: 24, y: 0), CGPoint(x: 56, y: 0)], size: 24, stretch: 1, at: CGPoint(x: 4, y: 10)),
                .line(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 42, y: 42), thickness: 2, round: true),
            ]
        )
        let first = try XCTUnwrap(multi.raster(scale: 2, color: PlatformColor(red: 0.4, green: 0.6, blue: 0.2, alpha: 0.8))?.pixels?.premultipliedRGBA)
        let second = try XCTUnwrap(multi.raster(scale: 2, color: PlatformColor(red: 0.4, green: 0.6, blue: 0.2, alpha: 0.8))?.pixels?.premultipliedRGBA)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.contains { $0 != 0 })
    }
}

private final class BlockText: PlatformFormulaText {
    func width(of text: String, size: CGFloat) -> CGFloat { CGFloat(text.count) * size }

    func readsRightToLeft(_ text: String) -> Bool { text.unicodeScalars.contains { 0x590...0x8FF ~= $0.value } }

    func mask(of text: String, size: CGFloat, scale: CGFloat, x: CGFloat, color: PlatformColor) -> PlatformTextMask? {
        let width = Int(CGFloat(text.count) * size * scale), height = Int(size * scale), below = height / 4
        return PlatformTextMask(x: Int(x * scale), y: below - height, width: width, height: height, bytes: [UInt8](repeating: 255, count: width * height))
    }
}

private final class RecordingFormulaFont: PlatformFormulaFont {
    private(set) var asked: [[Int]] = []

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics { PlatformGlyphMetrics(advance: 0, bounds: .zero) }
    func raster(_: PlatformFormulaDrawing, width: Int, height: Int, scale _: CGFloat, color _: PlatformColor) -> PlatformImage? {
        asked.append([width, height])
        return nil
    }
}
