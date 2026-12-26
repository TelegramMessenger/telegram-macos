import XCTest
import PlatformServices
@testable import SwiftMath

final class BundledFontTests: XCTestCase {
    private func formula(_ latex: String) throws -> MTMathRenderedFormula {
        try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: 20), latex)
    }

    func testFormulasHaveTheSizesOfTheCoreTextLayout() throws {
        for (latex, width, ascent, descent) in [
            ("x^2", 18.44, 16.584, 0.22),
            ("x_1", 18.44, 8.834, 4.94),
            ("x^2_1", 18.44, 16.584, 5.264),
            ("\\sqrt{1}", 26.66, 19.34, 1.46),
            ("\\frac{1}{3}", 10, 26.86, 14.16),
            ("1 \\atop 3", 10, 26.86, 14.16),
            ("\\overline{1}", 10, 17.32, 0),
            ("\\underline{1}", 10, 13.32, 4),
        ] {
            let formula = try formula(latex)
            XCTAssertEqual(formula.width, width, accuracy: 0.01, latex)
            XCTAssertEqual(formula.ascent, ascent, accuracy: 0.01, latex)
            XCTAssertEqual(formula.descent, descent, accuracy: 0.01, latex)
        }
    }

    func testLargeSignsUseTheirOwnGlyphs() throws {
        for (latex, expected) in [
            ("\\sum_{i=0}^{n} i^2", [["summation.v1"]]),
            ("\\int_0^\\infty e^{-x}dx", [["integral.v1"]]),
            ("\\left(\\frac{\\frac{a}{b}}{c}\\right)", [["uni239D", "uni239C", "uni239C", "uni239B"], ["uni23A0", "uni239F", "uni239F", "uni239E"]]),
            (#"\left/\begin{matrix}1\\2\\3\\4\\5\\6\\7\\8\\9\\0\end{matrix}\right/"#, [["slash.v7"], ["slash.v7"]]),
        ] {
            let drawing = try formula(latex).drawing
            let names = drawing.marks.compactMap { mark -> [String]? in
                guard case let .glyphs(glyphs, _, _, _, _) = mark else { return nil }
                return glyphs.map(drawing.font.name(of:))
            }
            XCTAssertEqual(names, expected, latex)
        }
    }
}
