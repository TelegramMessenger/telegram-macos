import XCTest
import PlatformServices
@testable import SwiftMath

final class FormulaMarksTests: XCTestCase {
    private let fonts = Platform.headless().formulaFonts

    private func formula(_ latex: String, fontSize: CGFloat = 20) throws -> MTMathRenderedFormula {
        try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: fontSize, fonts: fonts))
    }

    func testRejectsAFormulaOverTheWidthOrAreaLimit() throws {
        XCTAssertEqual(try formula(String(repeating: "1", count: 819)).size.width, 8190)
        XCTAssertNil(MTMathRenderer.render(latex: String(repeating: "1", count: 820), fontSize: 20, fonts: fonts))
        XCTAssertEqual(try formula("1", fontSize: 2000).size, CGSize(width: 1000, height: 1332))
        XCTAssertNil(MTMathRenderer.render(latex: "1", fontSize: 4000, fonts: fonts))
    }

    func testLettersMissingInTheFontAreMeasuredByThePlatform() throws {
        let latex = "\\text{\u{436}\u{436}}1"
        for (fonts, x) in [(FakeFormulaFonts(), 20), (FakeFormulaFonts(letterWidth: 1.5), 60)] as [(FakeFormulaFonts, CGFloat)] {
            let marks = try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: 20, fonts: fonts)).drawing.marks
            XCTAssertEqual(marks.map(\.rounded).last, .text("1", size: 20, at: CGPoint(x: x, y: 0), origin: CGPoint(x: 0, y: 4)))
        }
    }

    func testInvalidSizesAndMeasurementsAreRefused() {
        for size: CGFloat in [.nan, .infinity, -1, 0, 8193] {
            XCTAssertNil(MTMathRenderer.render(latex: "1", fontSize: size, fonts: fonts))
        }
        XCTAssertNil(MTMathRenderer.render(latex: #"\text{ж}"#, fontSize: 20, fonts: FakeFormulaFonts(letterWidth: .infinity)))
    }

    func testIncompleteAndInvalidDrawingRecordsAreRefused() throws {
        let font = try formula("1").drawing.font
        func numbers(_ values: Double...) -> [UInt8] {
            values.flatMap { value in (0..<8).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) } }
        }
        let header: [UInt8] = [0] + numbers(1, 1, 0, 1, 1)
        let text: [UInt8] = [0] + numbers(20, 0, 0, 0, 0)
        let sign: [UInt8] = [1] + numbers(20, 1, 0, 0)
        func check(_ bytes: [UInt8], line: UInt = #line) {
            var answer = FormulaAnswer(bytes)
            XCTAssertNil(answer.drawing(with: font), line: line)
        }
        for end in header.indices { check(Array(header[..<end])) }
        let records: [[UInt8]] = [text + [1, 0, 0, 0, 65], sign + [1, 0, 0, 0, 42, 0, 0, 0, 0, 0], [2] + numbers(0, 0, 1, 1, 1)]
        for record in records {
            for end in 1 ..< record.count { check(header + record[..<end]) }
            var answer = FormulaAnswer(header + record)
            XCTAssertNotNil(answer.drawing(with: font))
        }
        check([1] + numbers(1, 1, 0, 1, 1))
        check([0] + numbers(.nan, 1, 0, 1, 1))
        check([0] + numbers(4096, 4096, 0, 4096, 4096))
        check(header + [4] + numbers(0, 0, 0, 0, 1))
        check(header + text + [1, 0, 0, 0, 255])
        check(header + sign + [255, 255, 255, 255])
        check(header + sign + [1, 0, 0, 0, 42, 0, 0, 0, 128, 127])
        for bytes: [UInt8] in [[1], [1, 1], [1, 0] + numbers(20) + [255, 255, 255, 255]] {
            var answer = FormulaAnswer(bytes)
            XCTAssertNil(answer.measure(with: font))
        }
    }

    func testRendersNothingWithoutAFont() {
        XCTAssertNil(MTMathRenderer.render(latex: "1", fontSize: 20, fonts: NoFormulaFonts(), isAuthoring: true))
        XCTAssertNil(MTMathRenderer.render(latex: "1", fontSize: 20, fonts: NoFormulaFonts()))
    }
}

private final class NoFormulaFonts: PlatformFormulaFonts {
    func font(contentsOf url: URL) -> PlatformFormulaFont? { nil }
}

private extension CGFloat {
    var rounded: CGFloat { (self * 10_000).rounded() / 10_000 }
}

private extension CGPoint {
    var rounded: CGPoint { CGPoint(x: x.rounded, y: y.rounded) }
}

private extension PlatformFormulaMark {
    var rounded: PlatformFormulaMark {
        switch self {
        case let .glyphs(glyphs, offsets, size, stretch, point):
            return .glyphs(glyphs, offsets: offsets.map(\.rounded), size: size.rounded, stretch: stretch.rounded, at: point.rounded)
        case let .text(text, size, point, origin):
            return .text(text, size: size.rounded, at: point.rounded, origin: origin.rounded)
        case let .foreign(text, size, point):
            return .foreign(text, size: size.rounded, at: point.rounded)
        case let .line(start, end, thickness, round):
            return .line(from: start.rounded, to: end.rounded, thickness: thickness.rounded, round: round)
        }
    }
}
