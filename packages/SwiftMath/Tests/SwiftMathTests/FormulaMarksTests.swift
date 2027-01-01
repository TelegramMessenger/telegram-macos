import XCTest
import PlatformServices
@testable import SwiftMath

final class FormulaMarksTests: XCTestCase {
    private let fonts = Platform.headless().formulaFonts

    private func formula(_ latex: String, fontSize: CGFloat = 20) throws -> MTMathRenderedFormula {
        try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: fontSize, fonts: fonts))
    }

    private func check(_ formula: MTMathRenderedFormula, _ expected: [PlatformFormulaMark], size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(formula.drawing.marks.map(\.rounded), expected.map(\.rounded), file: file, line: line)
        XCTAssertEqual(formula.drawing.size, size, file: file, line: line)
        XCTAssertEqual(formula.size, size, file: file, line: line)
    }

    func testFractionBarSpansTheWiderPartOnTheAxis() throws {
        check(try formula(#"1\frac{2}{34}"#), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 14.16)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: 15, y: 27.7)),
            .text("34", size: 20, at: .zero, origin: CGPoint(x: 10, y: 0.44)),
            .line(from: CGPoint(x: 10, y: 19.16), to: CGPoint(x: 30, y: 19.16), thickness: 0.8, round: false),
        ], size: CGSize(width: 30, height: 42))
    }

    func testTextKeepsItsPlaceInItsListApartFromTheListsOrigin() throws {
        let gap = 40.0 / 9
        check(try formula(#"\frac{1+2}{3}"#), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 27.7)),
            .text("+", size: 20, at: CGPoint(x: 10 + gap, y: 0), origin: CGPoint(x: 0, y: 27.7)),
            .text("2", size: 20, at: CGPoint(x: 25.56 + 2 * gap, y: 0), origin: CGPoint(x: 0, y: 27.7)),
            .text("3", size: 20, at: .zero, origin: CGPoint(x: 12.78 + gap, y: 0.44)),
            .line(from: CGPoint(x: 0, y: 19.16), to: CGPoint(x: 35.56 + 2 * gap, y: 19.16), thickness: 0.8, round: false),
        ], size: CGSize(width: 45, height: 42))
    }

    func testBoxInsetsTheFractionAndPaintsItsBorderLast() throws {
        check(try formula(#"1\boxed{\frac{2}{34}}"#), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 20.96)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: 21.8, y: 34.5)),
            .text("34", size: 20, at: .zero, origin: CGPoint(x: 16.8, y: 7.24)),
            .line(from: CGPoint(x: 16.8, y: 25.96), to: CGPoint(x: 36.8, y: 25.96), thickness: 0.8, round: false),
            .line(from: CGPoint(x: 10.4, y: 0.4), to: CGPoint(x: 43.2, y: 0.4), thickness: 0.8, round: false),
            .line(from: CGPoint(x: 43.2, y: 0.4), to: CGPoint(x: 43.2, y: 54.22), thickness: 0.8, round: false),
            .line(from: CGPoint(x: 43.2, y: 54.22), to: CGPoint(x: 10.4, y: 54.22), thickness: 0.8, round: false),
            .line(from: CGPoint(x: 10.4, y: 54.22), to: CGPoint(x: 10.4, y: 0.4), thickness: 0.8, round: false),
        ], size: CGSize(width: 44, height: 55))
    }

    func testStackWithoutARuleHasNoBar() throws {
        check(try formula(#"1 \atop 2"#), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 27.26)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: 0, y: 0)),
        ], size: CGSize(width: 10, height: 41))
    }

    func testRadicalBarStartsAtTheSignAndHasARoundCap() throws {
        let formula = try formula(#"\sqrt[3]{1}"#)
        check(formula, [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 21.1, y: 1.46)),
            .text("3", size: 20, at: .zero, origin: CGPoint(x: 5.56, y: 12.188)),
            .glyphs([formula.drawing.font.glyph(named: "radical")], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 4.44, y: 19.2)),
            .line(from: CGPoint(x: 21.1, y: 19.6), to: CGPoint(x: 31.1, y: 19.6), thickness: 0.8, round: true),
        ], size: CGSize(width: 32, height: 21))
    }

    func testScriptsUseTheSmallerSizeAtTheRightEdge() throws {
        check(try formula("1^2_3"), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 5.572)),
            .text("2", size: 14, at: .zero, origin: CGPoint(x: 10, y: 12.832)),
            .text("3", size: 14, at: .zero, origin: CGPoint(x: 10, y: 0.308)),
        ], size: CGSize(width: 17, height: 23))
    }

    func testIntegralOffsetsOnlyTheUpperScriptAndLeavesSpaceBeforeTheNextLetter() throws {
        let formula = try formula(#"\int_0^1x"#)
        check(formula, [
            .glyphs([formula.drawing.font.glyph(named: "integral.v1")], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 0, y: 20.328)),
            .text("1", size: 14, at: .zero, origin: CGPoint(x: 19.98, y: 44.048)),
            .text("0", size: 14, at: .zero, origin: CGPoint(x: 8.16, y: 0.308)),
            .text("𝑥", size: 20, at: CGPoint(x: 28.1, y: 0), origin: CGPoint(x: 0, y: 20.328)),
        ], size: CGSize(width: 40, height: 54))
    }

    func testNestedScriptsInBothLimitsScaleDownToSixPoints() throws {
        let marks = try formula(#"\sum^{1^{2^3}}_{4_5}"#).drawing.marks
        let sizes = marks.compactMap { mark -> CGFloat? in
            guard case let .text(_, size, _, _) = mark else { return nil }
            return size
        }
        XCTAssertEqual(sizes, [14, 7, 6, 14, 7])
    }

    func testLimitsAreCenteredAndPaintedBeforeTheOperator() throws {
        let formula = try formula(#"\sum^1_2"#)
        check(formula, [
            .text("1", size: 14, at: .zero, origin: CGPoint(x: 10.94, y: 44.664)),
            .text("2", size: 14, at: .zero, origin: CGPoint(x: 10.94, y: 0)),
            .glyphs([formula.drawing.font.glyph(named: "summation.v1")], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 0, y: 21.664)),
        ], size: CGSize(width: 29, height: 54))
    }

    func testStretchedAccentFollowsItsContent() throws {
        let formula = try formula(#"1\overrightarrow{234}"#)
        check(formula, [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 0.44)),
            .text("234", size: 20, at: .zero, origin: CGPoint(x: 10, y: 0.44)),
            .glyphs([formula.drawing.font.glyph(named: "arrowright.lft")], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 10, y: 16.58)),
            .glyphs([formula.drawing.font.glyph(named: "arrowright.ex")], offsets: [.zero], size: 20, stretch: 1.7226, at: CGPoint(x: 19.195, y: 16.58)),
            .glyphs([formula.drawing.font.glyph(named: "arrowright.rt")], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 29.86, y: 16.58)),
        ], size: CGSize(width: 40, height: 27))
    }

    func testVectorStaysShortWhileArrowsStretchInTheirOwnDirection() throws {
        for (command, name) in [("vec", "uni20D7.h1"), ("overleftarrow", "arrowleft"), ("overrightarrow", "arrowright"), ("overleftrightarrow", "arrowboth")] {
            let drawing = try formula("\\\(command){123456}").drawing
            let signs = drawing.marks.compactMap { mark -> (name: String?, stretch: CGFloat, x: CGFloat)? in
                guard case let .glyphs(ids, _, _, stretch, point) = mark else { return nil }
                return (drawing.font.name(of: ids[0]), stretch, point.x)
            }
            let isVector = command == "vec"
            XCTAssertEqual(signs.map(\.name), isVector ? [name] : ["lft", "ex", "rt"].map { "\(name).\($0)" }, command)
            XCTAssertEqual(signs.map { $0.stretch > 1 }, isVector ? [false] : [false, true, false], command)
            XCTAssertEqual(signs[0].x > 0, isVector, command)
        }
    }

    func testOnlyWideHatsAndTildesStretchOverLongBases() throws {
        for (command, name, x) in [("hat", "circumflexcmb.h7", 11.04), ("tilde", "tildecomb.h7", 10.85)] {
            let regular = try formula("\\\(command){123456}").drawing
            let wide = try formula("\\wide\(command){123456}").drawing
            guard case let .glyphs(ids, _, _, fixed, point) = regular.marks.last,
                  case let .glyphs(wideIDs, _, size, stretched, start) = wide.marks.last else { return XCTFail(command) }
            XCTAssertEqual(ids.map(regular.font.name(of:)), [name], command)
            XCTAssertEqual(point.x, x, accuracy: 0.0001, command)
            XCTAssertEqual(fixed, 1, command)
            XCTAssertEqual(wideIDs, ids, command)
            let glyph = try XCTUnwrap(wideIDs.first)
            XCTAssertEqual(stretched * wide.font.metrics(of: glyph, size: size).advance, wide.size.width, accuracy: 0.0001, command)
            XCTAssertEqual(start.x, 0, command)
        }
    }

    func testTallDelimiterIsAssembledFromItsParts() throws {
        let column = 17.5 + 20.0 / 9
        let whole = try formula(#"\left(\begin{matrix}1\\2\\3\end{matrix}\right."#)
        check(whole, [
            .glyphs([whole.drawing.font.glyph(named: "parenleft.v7")], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 0, y: 25.88)),
            .text("1", size: 20, at: .zero, origin: CGPoint(x: column, y: 48.44)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: column, y: 24.44)),
            .text("3", size: 20, at: .zero, origin: CGPoint(x: column, y: 0.44)),
        ], size: CGSize(width: 30, height: 62))
        let formula = try formula(#"\left(\begin{matrix}1\\2\\3\\4\end{matrix}\right."#)
        let parts = ["uni239D", "uni239C", "uni239C", "uni239C", "uni239C", "uni239B"].map(formula.drawing.font.glyph(named:))
        let offsets = [0, 29.024, 33.128, 37.232, 41.336, 50.42].map { CGPoint(x: 0, y: $0) }
        check(formula, [
            .glyphs(parts, offsets: offsets, size: 20, stretch: 1, at: CGPoint(x: 0, y: 2.5)),
            .text("1", size: 20, at: .zero, origin: CGPoint(x: column, y: 72)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: column, y: 48)),
            .text("3", size: 20, at: .zero, origin: CGPoint(x: column, y: 24)),
            .text("4", size: 20, at: .zero, origin: CGPoint(x: column, y: 0)),
        ], size: CGSize(width: 30, height: 86))
    }

    func testABraceTallerThanEverySignIsAssembledFromItsParts() throws {
        for (rows, middle, places) in [
            (3, [], [0]),
            (4, ["braceleft.ex"], [0, 12.6, 25.16, 52.76, 65.32]),
            (5, ["braceleft.ex", "braceleft.ex", "braceleft.ex"], [0, 13.06, 18.6, 24.14, 37.16, 65.22, 70.76, 76.3, 89.32]),
        ] as [(Int, [String], [CGFloat])] {
            let column = Array(repeating: "1", count: rows).joined(separator: #"\\"#)
            let drawing = try formula(#"\left\{\begin{matrix}\#(column)\end{matrix}\right."#).drawing
            guard case let .glyphs(ids, offsets, size, stretch, point) = drawing.marks.first else { return XCTFail("\(rows)") }
            let names = middle.isEmpty ? ["braceleft.v7"] : ["uni23A9"] + middle + ["uni23A8"] + middle + ["uni23A7"]
            XCTAssertEqual(ids.map(drawing.font.name(of:)), names)
            XCTAssertEqual(offsets.map(\.rounded), places.map { CGPoint(x: 0, y: $0) })
            XCTAssertEqual([size, stretch, point.x, point.y].map(\.rounded), [20, 1, 0, middle.isEmpty ? 25.66 : 2.5])
            XCTAssertEqual(drawing.marks.dropFirst().map(\.rounded), (0 ..< rows).map { row in
                .text("1", size: 20, at: .zero, origin: CGPoint(x: 20.2622, y: 24 * CGFloat(rows - 1 - row)))
            })
        }
    }

    func testUnderlineIsBelowItsContent() throws {
        check(try formula(#"\underline{1}"#), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 4)),
            .line(from: CGPoint(x: 0, y: 1.6), to: CGPoint(x: 10, y: 1.6), thickness: 0.8, round: false),
        ], size: CGSize(width: 10, height: 18))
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
        case let .line(start, end, thickness, round):
            return .line(from: start.rounded, to: end.rounded, thickness: thickness.rounded, round: round)
        }
    }
}
