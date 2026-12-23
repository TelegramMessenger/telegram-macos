import Foundation
import PlatformServices
import SwiftMath
import XCTest

final class PortableFormulaRasterTests: XCTestCase {
    private let fonts = Platform.headless().formulaFonts
    private let black = PlatformColor(red: 0, green: 0, blue: 0)

    private func drawing(_ latex: String) throws -> PlatformFormulaDrawing {
        try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: 20, fonts: fonts), latex).drawing
    }

    private func raster(_ drawing: PlatformFormulaDrawing, scale: CGFloat = 2) throws -> FormulaBitmap {
        let image = try XCTUnwrap(drawing.raster(scale: scale, color: black))
        return try FormulaBitmap(image)
    }

    func testFractionDrawsNumeratorAboveRuleAndWiderDenominatorBelow() throws {
        let bitmap = try raster(drawing(#"\frac{1}{33}"#))
        let ruleRows = (0 ..< bitmap.height).filter { bitmap.ink(in: $0) > bitmap.width * 9 / 10 }
        let ruleTop = try XCTUnwrap(ruleRows.first, "Не найдена черта дроби")
        let ruleBottom = try XCTUnwrap(ruleRows.last)
        let numeratorRows = 0 ..< ruleTop
        let denominatorRows = (ruleBottom + 1) ..< bitmap.height
        let outerQuarter = (bitmap.width * 3 / 4) ..< bitmap.width

        XCTAssertTrue(numeratorRows.contains { bitmap.ink(in: $0) > 0 })
        XCTAssertFalse(numeratorRows.contains { bitmap.ink(in: $0, columns: outerQuarter) > 0 })
        XCTAssertTrue(denominatorRows.contains { bitmap.ink(in: $0, columns: outerQuarter) > 0 })
    }

    func testZeroKeepsItsCounterAndLogicalSizeAtBothScales() throws {
        let zero = try drawing("0")
        for scale: CGFloat in [1, 2] {
            let bitmap = try raster(zero, scale: scale)
            XCTAssertEqual(bitmap.image.scale, scale)
            XCTAssertEqual(bitmap.width, Int(zero.size.width * scale))
            XCTAssertEqual(bitmap.height, Int(zero.size.height * scale))
            XCTAssertEqual(bitmap.image.size, zero.size)

            let x = bitmap.width / 2
            let y = bitmap.height / 2
            XCTAssertEqual(bitmap.alpha(x: x, y: y), 0)
            XCTAssertGreaterThan(bitmap.ink(in: y, columns: 0 ..< x), 0)
            XCTAssertGreaterThan(bitmap.ink(in: y, columns: (x + 1) ..< bitmap.width), 0)
            XCTAssertTrue((0 ..< y).contains { bitmap.alpha(x: x, y: $0) > 0 })
            XCTAssertTrue(((y + 1) ..< bitmap.height).contains { bitmap.alpha(x: x, y: $0) > 0 })
        }
    }

    func testMatrixRowStartingWithBracketsDrawsBothCells() throws {
        let bitmap = try raster(drawing(#"\begin{matrix}1\\[2,3]\end{matrix}"#))
        let top = 0 ..< bitmap.height / 2
        let bottom = bitmap.height / 2 ..< bitmap.height
        let left = 0 ..< bitmap.width / 4
        XCTAssertTrue(top.contains { bitmap.ink(in: $0) > 0 })
        XCTAssertFalse(top.contains { bitmap.ink(in: $0, columns: left) > 0 })
        XCTAssertTrue(bottom.contains { bitmap.ink(in: $0, columns: left) > 0 })
    }

    func testRadicalDrawsHookAndRuleAboveTheRadicand() throws {
        let bitmap = try raster(drawing(#"\sqrt{1}"#))
        let left = 0 ..< (bitmap.width / 3)
        let right = (bitmap.width * 2 / 3) ..< bitmap.width
        let top = 0 ..< (bitmap.height / 4)
        let bottom = (bitmap.height / 2) ..< bitmap.height

        XCTAssertTrue(top.contains { bitmap.ink(in: $0, columns: right) > right.count * 3 / 4 })
        XCTAssertTrue(bottom.contains { bitmap.ink(in: $0, columns: left) > 0 })
        XCTAssertTrue(bottom.contains { bitmap.ink(in: $0, columns: right) > 0 })
    }

    func testStretchedArrowSpansTheDigits() throws {
        let bitmap = try raster(drawing(#"\overrightarrow{123456}"#))
        let arrowRows = 0 ..< (bitmap.height / 2)
        let digitRows = (bitmap.height / 2) ..< bitmap.height
        let right = (bitmap.width * 3 / 4) ..< bitmap.width

        XCTAssertTrue(arrowRows.contains { bitmap.ink(in: $0) > bitmap.width * 3 / 4 })
        XCTAssertTrue(digitRows.contains { bitmap.ink(in: $0, columns: right) > 0 })
    }
}

private struct FormulaBitmap {
    let image: PlatformImage
    private let bytes: [UInt8]

    var width: Int { image.width }
    var height: Int { image.height }

    init(_ image: PlatformImage) throws {
        self.image = image
        let pixels = try XCTUnwrap(image.pixels)
        let bytes = Array(pixels.premultipliedRGBA)
        self.bytes = try XCTUnwrap(
            bytes.count == image.width * image.height * 4 ? bytes : nil,
            "Размер буфера RGBA не соответствует размерам изображения"
        )
    }

    func alpha(x: Int, y: Int) -> UInt8 {
        bytes[(y * width + x) * 4 + 3]
    }

    func ink(in row: Int, columns: Range<Int>? = nil) -> Int {
        (columns ?? (0 ..< width)).reduce(0) { count, x in
            count + (alpha(x: x, y: row) > 0 ? 1 : 0)
        }
    }
}
