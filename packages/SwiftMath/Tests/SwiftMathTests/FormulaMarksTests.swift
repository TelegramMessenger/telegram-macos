import XCTest
import PlatformServices
@testable import SwiftMath

final class FormulaMarksTests: XCTestCase {
    private func formula(_ latex: String, fontSize: CGFloat = 20) throws -> MTMathRenderedFormula {
        try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: fontSize, fonts: FakeFormulaFonts()))
    }

    private func check(_ formula: MTMathRenderedFormula, _ expected: [PlatformFormulaMark], size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(formula.drawing.marks.map(\.rounded), expected.map(\.rounded), file: file, line: line)
        XCTAssertEqual(formula.drawing.size, size, file: file, line: line)
        XCTAssertEqual(formula.size, size, file: file, line: line)
    }

    func testFractionBarSpansTheWiderPartOnTheAxis() throws {
        check(try formula("1\\frac{2}{34}"), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 17.72)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: 15, y: 31.26)),
            .text("34", size: 20, at: .zero, origin: CGPoint(x: 10, y: 4)),
            .line(from: CGPoint(x: 10, y: 22.72), to: CGPoint(x: 30, y: 22.72), thickness: 0.8, round: false),
        ], size: CGSize(width: 30, height: 46))
    }

    func testTextKeepsItsPlaceInItsListApartFromTheListsOrigin() throws {
        let gap = 40.0 / 9
        check(try formula("\\frac{1+2}{3}"), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 31.26)),
            .text("+", size: 20, at: CGPoint(x: 10 + gap, y: 0), origin: CGPoint(x: 0, y: 31.26)),
            .text("2", size: 20, at: CGPoint(x: 20 + 2 * gap, y: 0), origin: CGPoint(x: 0, y: 31.26)),
            .text("3", size: 20, at: .zero, origin: CGPoint(x: 10 + gap, y: 4)),
            .line(from: CGPoint(x: 0, y: 22.72), to: CGPoint(x: 30 + 2 * gap, y: 22.72), thickness: 0.8, round: false),
        ], size: CGSize(width: 39, height: 46))
    }

    func testBoxInsetsTheFractionAndPaintsItsBorderLast() throws {
        check(try formula(#"1\boxed{\frac{2}{34}}"#), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 24.52)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: 21.8, y: 38.06)),
            .text("34", size: 20, at: .zero, origin: CGPoint(x: 16.8, y: 10.8)),
            .line(from: CGPoint(x: 16.8, y: 29.52), to: CGPoint(x: 36.8, y: 29.52), thickness: 0.8, round: false),
            .line(from: CGPoint(x: 10.4, y: 0.4), to: CGPoint(x: 43.2, y: 0.4), thickness: 0.8, round: false),
            .line(from: CGPoint(x: 43.2, y: 0.4), to: CGPoint(x: 43.2, y: 58.46), thickness: 0.8, round: false),
            .line(from: CGPoint(x: 43.2, y: 58.46), to: CGPoint(x: 10.4, y: 58.46), thickness: 0.8, round: false),
            .line(from: CGPoint(x: 10.4, y: 58.46), to: CGPoint(x: 10.4, y: 0.4), thickness: 0.8, round: false),
        ], size: CGSize(width: 44, height: 59))
    }

    func testStackWithoutARuleHasNoBar() throws {
        check(try formula("1 \\atop 2"), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 31.26)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: 0, y: 4)),
        ], size: CGSize(width: 10, height: 46))
    }

    func testRadicalBarStartsAtTheSignAndHasARoundCap() throws {
        let formula = try formula("\\sqrt[3]{1}")
        check(formula, [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 20.44, y: 5.12)),
            .text("3", size: 20, at: .zero, origin: CGPoint(x: 5.56, y: 13.856)),
            .glyphs([formula.drawing.font.glyph(named: "radical.v1")], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 4.44, y: 23.2)),
            .line(from: CGPoint(x: 20.44, y: 23.6), to: CGPoint(x: 30.44, y: 23.6), thickness: 0.8, round: true),
        ], size: CGSize(width: 31, height: 25))
    }

    func testTextDisplaysKeepRangesWithoutRetainingSourceAtoms() throws {
        let font = try XCTUnwrap(MTFont(fonts: FakeFormulaFonts(), size: 20))
        weak var digit: MTMathAtom?
        weak var lastVariable: MTMathAtom?
        let line: MTMathListDisplay
        do {
            let list = try XCTUnwrap(MTMathListBuilder.buildForAuthoring(fromString: "1+xy"))
            list.finalize()
            digit = list.atoms.first
            lastVariable = list.atoms.last
            line = try XCTUnwrap(MTTypesetter.createLineForMathList(list, font: font, style: .display, cramped: false))
        }

        XCTAssertNil(digit)
        XCTAssertNil(lastVariable)
        let runs = line.subDisplays.compactMap { $0 as? MTCTLineDisplay }
        XCTAssertEqual(runs.map(\.text), ["1", "+", "𝑥𝑦"])
        XCTAssertEqual(runs.map(\.range), [NSMakeRange(0, 1), NSMakeRange(1, 1), NSMakeRange(2, 2)])
    }

    func testRadicalDegreeKeepsSourceRangesAfterCombiningDigits() throws {
        let font = try XCTUnwrap(MTFont(fonts: FakeFormulaFonts(), size: 20))
        let list = try XCTUnwrap(MTMathListBuilder.buildForAuthoring(fromString: #"\sqrt[12+3]{x}"#))
        let line = MTTypesetter.createLineForMathList(list, font: font, style: .display)
        let radical = try XCTUnwrap(line?.subDisplays.first as? MTRadicalDisplay)
        XCTAssertEqual(radical.degree?.subDisplays.map(\.range), [NSMakeRange(0, 2), NSMakeRange(2, 1), NSMakeRange(3, 1)])
    }

    func testScriptsUseTheSmallerSizeAtTheRightEdge() throws {
        check(try formula("1^2_3"), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 8.92)),
            .text("2", size: 14, at: .zero, origin: CGPoint(x: 10, y: 18.6)),
            .text("3", size: 14, at: .zero, origin: CGPoint(x: 10, y: 2.8)),
        ], size: CGSize(width: 17, height: 29))
    }

    func testIntegralOffsetsOnlyTheUpperScriptAndLeavesSpaceBeforeTheNextLetter() throws {
        let formula = try XCTUnwrap(MTMathRenderer.render(latex: #"\int_0^1x"#, fontSize: 20, fonts: Platform.headless().formulaFonts))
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
        let formula = try formula("\\sum^1_2")
        check(formula, [
            .text("1", size: 14, at: .zero, origin: CGPoint(x: 1.5, y: 40.74)),
            .text("2", size: 14, at: .zero, origin: CGPoint(x: 1.5, y: 2.8)),
            .glyphs([formula.drawing.font.glyph(named: "summation.v1")], offsets: [.zero], size: 20, stretch: 1, at: CGPoint(x: 0, y: 19.94)),
        ], size: CGSize(width: 10, height: 51))
    }

    func testStretchedAccentFollowsItsContent() throws {
        let formula = try formula("1\\overrightarrow{234}")
        check(formula, [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 4)),
            .text("234", size: 20, at: .zero, origin: CGPoint(x: 10, y: 4)),
            .glyphs([formula.drawing.font.glyph(named: "uni27F6")], offsets: [.zero], size: 20, stretch: 5.0 / 3, at: CGPoint(x: 10, y: 18)),
        ], size: CGSize(width: 40, height: 24))
    }

    func testVectorStaysShortWhileArrowsStretchInTheirOwnDirection() throws {
        let fonts = Platform.headless().formulaFonts
        let arrows = [
            ("vec", "uni20D7.h1"), ("overleftarrow", "uni27F5"),
            ("overrightarrow", "uni27F6"), ("overleftrightarrow", "uni27F7")
        ]
        for (command, name) in arrows {
            let latex = "\\\(command){123456}"
            let drawing = try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: 20, fonts: fonts)).drawing
            guard case let .glyphs(ids, _, _, stretch, point) = drawing.marks.last else { return XCTFail(latex) }
            XCTAssertEqual(ids.map(drawing.font.name(of:)), [name], latex)
            if command == "vec" {
                XCTAssertEqual(stretch, 1)
                XCTAssertGreaterThan(point.x, 0)
            } else {
                XCTAssertGreaterThan(stretch, 1, latex)
                XCTAssertEqual(point.x, 0, latex)
            }
        }
    }

    func testOnlyWideHatsAndTildesStretchOverLongBases() throws {
        for (command, name) in [("hat", "circumflex"), ("tilde", "tilde")] {
            let regular = try formula("\\\(command){123456}")
            let wide = try formula("\\wide\(command){123456}")
            guard case let .glyphs(_, _, _, fixed, _) = regular.drawing.marks.last,
                  case let .glyphs(ids, _, _, stretched, _) = wide.drawing.marks.last else { return XCTFail(command) }
            XCTAssertEqual(ids.map(wide.drawing.font.name(of:)), [name], command)
            XCTAssertEqual(fixed, 1, command)
            XCTAssertEqual(stretched, 6.2, accuracy: 0.0001, command)
        }
    }

    func testTallDelimiterIsAssembledFromItsParts() throws {
        let formula = try formula("\\left(\\begin{matrix}1\\\\2\\\\3\\end{matrix}\\right.")
        let parts = ["uni239D", "uni239C", "uni239B"].map(formula.drawing.font.glyph(named:))
        let column = 10 + 20.0 / 9
        check(formula, [
            .glyphs(parts, offsets: [.zero, CGPoint(x: 0, y: 25.52), CGPoint(x: 0, y: 31.1)], size: 20, stretch: 1, at: CGPoint(x: 0, y: 2.5)),
            .text("1", size: 20, at: .zero, origin: CGPoint(x: column, y: 52)),
            .text("2", size: 20, at: .zero, origin: CGPoint(x: column, y: 28)),
            .text("3", size: 20, at: .zero, origin: CGPoint(x: column, y: 4)),
        ], size: CGSize(width: 23, height: 66))
    }

    func testBraceAddsExtendersOnBothSidesOnlyBeyondTheConnectorLimit() throws {
        let font = try XCTUnwrap(MTFont(fonts: FakeFormulaFonts(), size: 1000))
        let typesetter = MTTypesetter(withFont: font, style: .display, cramped: false)
        let brace = font.typeface.glyph(named: "braceleft")
        for (height, expected): (CGFloat, [CGFloat]) in [
            (5124, [0, 730, 1084, 1812, 3292, 3646, 4374]),
            (5125, [0, 641.625, 907.25, 1172.875, 1812.5, 3204.125, 3469.75, 3735.375, 4375])
        ] {
            let display = try XCTUnwrap(typesetter.constructGlyph(brace, withHeight: height))
            var marks: [PlatformFormulaMark] = []
            display.appendMarks(to: &marks, origin: .zero, at: .zero)
            guard case let .glyphs(ids, offsets, _, _, _) = marks.first else { return XCTFail() }
            let extenders = Array(repeating: "braceleft.ex", count: (expected.count - 3) / 2)
            let names = ["uni23A9"] + extenders + ["uni23A8"] + extenders + ["uni23A7"]
            XCTAssertEqual(ids.map(font.typeface.name(of:)), names)
            XCTAssertEqual(offsets.map(\.y), expected)
            XCTAssertEqual(display.ascent, height)
        }
    }

    func testUnderlineIsBelowItsContent() throws {
        check(try formula("\\underline{1}"), [
            .text("1", size: 20, at: .zero, origin: CGPoint(x: 0, y: 8)),
            .line(from: CGPoint(x: 0, y: 1.6), to: CGPoint(x: 10, y: 1.6), thickness: 0.8, round: false),
        ], size: CGSize(width: 10, height: 22))
    }

    func testRejectsAFormulaOverTheWidthOrAreaLimit() throws {
        XCTAssertEqual(try formula(String(repeating: "1", count: 819)).size.width, 8190)
        XCTAssertNil(MTMathRenderer.render(latex: String(repeating: "1", count: 820), fontSize: 20, fonts: FakeFormulaFonts()))
        XCTAssertEqual(try formula("1", fontSize: 2000).size, CGSize(width: 1000, height: 1800))
        XCTAssertNil(MTMathRenderer.render(latex: "1", fontSize: 4000, fonts: FakeFormulaFonts()))
    }

    func testRendersNothingWithoutAFont() {
        XCTAssertNil(MTMathRenderer.renderForAuthoring(latex: "1", fontSize: 20, fonts: NoFormulaFonts()))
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
