import XCTest
import PlatformServices
import SwiftMath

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
            ("\\sum_{i=0}^{n} i^2", [[2308]]),
            ("\\int_0^\\infty e^{-x}dx", [[2297]]),
            ("\\left(\\frac{\\frac{a}{b}}{c}\\right)", [[1781, 1782, 1782, 1783], [1784, 1785, 1785, 1786]]),
            (#"\left/\begin{matrix}1\\2\\3\\4\\5\\6\\7\\8\\9\\0\end{matrix}\right/"#, [[1980], [1980]]),
        ] as [(String, [[UInt16]])] {
            let signs = try formula(latex).drawing.marks.compactMap { mark -> [UInt16]? in
                guard case let .glyphs(glyphs, _, _, _, _) = mark else { return nil }
                return glyphs
            }
            XCTAssertEqual(signs, expected, latex)
        }
    }
}
