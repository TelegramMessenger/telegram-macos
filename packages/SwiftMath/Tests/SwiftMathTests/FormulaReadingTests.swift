import XCTest
import PlatformServices
@testable import SwiftMath

final class FormulaReadingTests: XCTestCase {
    private func marks(_ latex: String, file: StaticString = #filePath, line: UInt = #line) throws -> [PlatformFormulaMark] {
        try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: 20, fonts: FakeFormulaFonts()), "\(latex) is not drawn", file: file, line: line).drawing.marks
    }

    private func check(_ latex: String, drawnAs other: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try marks(latex, file: file, line: line), try marks(other, file: file, line: line), "\(latex) differs from \(other)", file: file, line: line)
    }

    private func texts(_ latex: String, file: StaticString = #filePath, line: UInt = #line) throws -> [(text: String, x: CGFloat, y: CGFloat)] {
        try marks(latex, file: file, line: line).compactMap { mark in
            guard case let .text(text, _, point, origin) = mark else { return nil }
            return (text, point.x + origin.x, point.y + origin.y)
        }
    }

    private func line(_ latex: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        try texts(latex, file: file, line: line).map(\.text).joined()
    }

    func testColouredPartsAreDrawn() throws {
        try check("1+\\textcolor{red}{2}+3", drawnAs: "1+2+3")
        try check("\\color{#ff0000}{1}=5", drawnAs: "1=5")
        try check("\\color{blue}1+2", drawnAs: "1+2")
        try check("\\colorbox{yellow}{12}=5", drawnAs: "12=5")
        try check("1^{\\color{red}{2}}", drawnAs: "1^{2}")
        try check("\\frac{\\textcolor{red}{1}}{2}", drawnAs: "\\frac{1}{2}")
        try check("\\sqrt[\\color{red}{3}]{8}", drawnAs: "\\sqrt[3]{8}")
        try check("\\textcolor{red}{1}^2", drawnAs: "1^2")
    }

    func testACommandNameEndsAtTheFirstCharacterThatIsNotALatinLetter() throws {
        try check("\\pi*r^2", drawnAs: "\\pi *r^2")
        try check("\\alpha\u{0436}", drawnAs: "\\alpha \u{0436}")
        try check("\\operatorname*{ab}_1", drawnAs: "\\operatorname* {ab}_1")
        XCTAssertNotEqual(try marks("\\operatorname*{ab}_1"), try marks("\\operatorname{ab}_1"))
    }

    func testNotNegatesACharacterAndEveryRelationWithANegatedSymbol() throws {
        try check("1\\not=2", drawnAs: "1\\neq 2")
        try check("1 \\not = 2", drawnAs: "1\\neq 2")
        try check("1\\not<2", drawnAs: "1\\nless 2")
        try check("1\\not>2", drawnAs: "1\\ngtr 2")
        try check("1\\not\\leq 2", drawnAs: "1\\nleq 2")
        try check("1\\not\\ge 2", drawnAs: "1\\ngeq 2")
        try check("1\\not\\mid 2", drawnAs: "1\\nmid 2")
        try check("\\not\\exists 1", drawnAs: "\\nexists 1")
        try check("1\\not\\in 2", drawnAs: "1\\notin 2")
        for latex in ["\\not", "\\not1", "\\not e", "\\not i", "\\not\\alpha"] {
            XCTAssertNil(MTMathRenderer.render(latex: latex, fontSize: 20, fonts: FakeFormulaFonts()), latex)
        }
    }

    func testCommonSymbolsAreDrawn() throws {
        try check("1\\impliedby 2", drawnAs: "1\\Longleftarrow 2")
        XCTAssertEqual(try line("1\\bmod 2"), "1mod2")
        try check("\\dbinom{1}{2}+\\tbinom{3}{4}", drawnAs: "\\binom{1}{2}+\\binom{3}{4}")
        try check("1\\thinspace 2", drawnAs: "1\\,2")
        for (name, character) in [("lesssim", "\u{2272}"), ("rightleftharpoons", "\u{21CC}"), ("rightharpoonup", "\u{21C0}"), ("vDash", "\u{22A8}"), ("triangleq", "\u{225C}"),
                                  ("coloneqq", "\u{2254}"), ("nrightarrow", "\u{219B}"), ("bigcirc", "\u{25EF}"), ("blacksquare", "\u{25A0}"), ("S", "\u{00A7}")] {
            XCTAssertEqual(try line("1\\\(name) 2"), "1\(character)2", name)
        }
    }

    func testAnArrayAlignsEveryColumnByItsLetter() throws {
        try check("\\begin{array}{cc}1&2\\\\3&4\\end{array}", drawnAs: "\\begin{matrix}1&2\\\\3&4\\end{matrix}")
        try check("\\left(\\begin{array}{ll}1&2\\\\33&4\\end{array}\\right)", drawnAs: "\\left(\\begin{matrix*}[l]1&2\\\\33&4\\end{matrix*}\\right)")
        let cells = try texts("\\begin{array}{lr}1&1\\\\22&22\\end{array}")
        XCTAssertEqual(cells.map(\.text), ["1", "1", "22", "22"])
        XCTAssertEqual(cells[0].x, cells[2].x, accuracy: 0.001)
        XCTAssertEqual(cells[1].x + 10, cells[3].x + 20, accuracy: 0.001)
        try check("\\begin{equation}1=2\\end{equation}", drawnAs: "\\begin{gather}1=2\\end{gather}")
        XCTAssertNil(MTMathRenderer.render(latex: "\\begin{array}1\\end{array}", fontSize: 20, fonts: FakeFormulaFonts()))
        XCTAssertNil(MTMathRenderer.render(latex: "\\begin{array}{p{1cm}}1\\end{array}", fontSize: 20, fonts: FakeFormulaFonts()))
    }

    func testTextIsPlacedAboveAndBelowASymbolAndAnArrow() throws {
        for (latex, count, isAbove) in [("\\overset{1}{2}", 2, true), ("\\stackrel{1}{2}", 2, true), ("\\underset{1}{2}", 2, false)] {
            let parts = try texts(latex)
            XCTAssertEqual(parts.count, count, latex)
            let small = try XCTUnwrap(parts.first { $0.text == "1" }), base = try XCTUnwrap(parts.first { $0.text == "2" })
            XCTAssertEqual(small.y > base.y, isAbove, latex)
            XCTAssertNotEqual(small.y, base.y, latex)
        }
        XCTAssertEqual(Set(try texts("\\xrightarrow{1}").map(\.text)), ["1", "\u{27F6}"])
        XCTAssertEqual(Set(try texts("\\xleftarrow[2]{1}").map(\.text)), ["1", "2", "\u{27F5}"])
        XCTAssertEqual(try texts("3^{\\overset{1}{2}}").count, 3)
    }

    private func gaps(_ latex: String, around symbol: String) throws -> [CGFloat] {
        let parts = try texts(latex), middle = try XCTUnwrap(parts.first { $0.text == symbol }), last = try XCTUnwrap(parts.last { $0.text == "3" })
        return [middle.x - 10, last.x - middle.x - CGFloat(symbol.count) * 10].map { ($0 * 100).rounded() / 100 }
    }

    func testTextAroundARelationKeepsItsSpaces() throws {
        let relation = try gaps("2=3", around: "="), binary = try gaps("2+3", around: "+")
        XCTAssertEqual(try gaps("2\\overset{1}{=}3", around: "="), relation)
        XCTAssertEqual(try gaps("2\\underset{1}{=}3", around: "="), relation)
        XCTAssertEqual(try gaps("2\\xrightarrow{1}3", around: "\u{27F6}"), relation)
        XCTAssertEqual(try gaps("2\\overset{1}{+}3", around: "+"), binary)
        XCTAssertEqual(try gaps("2\\bmod 3", around: "mod"), binary)
    }

    func testEverySpaceHasItsOwnWidth() throws {
        let start = try XCTUnwrap(texts("1x2").first).x + 10
        let widths = try ["!", "negthinspace ", ",", "thinspace ", ">", "medspace ", ";", "thickspace ", "enspace ", "quad ", "qquad "].map { space in
            let digit = try XCTUnwrap(texts("1\\\(space)2").last { $0.text == "2" })
            return ((digit.x - start) * 18 / 20).rounded()
        }
        XCTAssertEqual(widths, [-3, -3, 3, 3, 4, 4, 5, 5, 9, 18, 36])
    }

    func testABoxedAnswerIsDrawnInsideFourLines() throws {
        let boxed = try marks("\\boxed{12}"), plain = try marks("12")
        XCTAssertEqual(boxed.count, plain.count + 4)
        XCTAssertEqual(try line("\\boxed{12}"), "12")
        XCTAssertEqual(boxed.filter { if case .line = $0 { true } else { false } }.count, 4)
    }

    func testRowSpacingIsNotDrawn() throws {
        try check("\\begin{cases}1&2\\\\[4pt]3&4\\end{cases}", drawnAs: "\\begin{cases}1&2\\\\3&4\\end{cases}")
        try check("\\begin{aligned}1&=2\\\\[-0.5 ex]3&=4\\end{aligned}", drawnAs: "\\begin{aligned}1&=2\\\\3&=4\\end{aligned}")
        try check("\\substack{1\\\\[.2em]2}", drawnAs: "\\substack{1\\\\2}")
        XCTAssertEqual(try line("\\begin{matrix}1\\\\[2]\\end{matrix}"), "1[2]")
        XCTAssertEqual(try line("\\begin{matrix}1\\\\[2,3]\\end{matrix}"), "1[2,3]")
        XCTAssertNil(MTMathRenderer.renderForAuthoring(latex: "1\\\\[4pt]2", fontSize: 20, fonts: FakeFormulaFonts()))
    }

    func testAStarredMatrixAlignsItsColumns() throws {
        XCTAssertEqual(try line("\\begin{matrix*}[2]\\end{matrix*}"), "[2]")
        func edges(_ argument: String) throws -> (left: CGFloat, right: CGFloat) {
            let cells = try texts("\\begin{pmatrix*}\(argument)1\\\\222\\end{pmatrix*}")
            XCTAssertEqual(cells.map(\.text), ["1", "222"])
            return (cells[0].x - cells[1].x, cells[1].x + 30 - cells[0].x - 10)
        }
        XCTAssertEqual(try edges("[l]").left, 0, accuracy: 0.001)
        XCTAssertEqual(try edges("[r]").right, 0, accuracy: 0.001)
        XCTAssertEqual(try edges("[c]").left, 10, accuracy: 0.001)
        XCTAssertEqual(try edges("").left, 10, accuracy: 0.001)
        XCTAssertEqual(try line("\\begin{pmatrix}[r]\\end{pmatrix}"), "[\u{1D45F}]")
    }

    func testSpacesAfterACommandAreNotItsArgument() throws {
        try check("\\sqrt [3]{8}", drawnAs: "\\sqrt[3]{8}")
        try check("\\text {if }1", drawnAs: "\\text{if }1")
        try check("\\sqrt ", drawnAs: "\\sqrt{}")
    }

    func testTextKeepsItsSpacesAndPunctuation() throws {
        XCTAssertEqual(try line("\\text{non-negative: a/b, c}"), "non-negative: a/b, c")
        XCTAssertEqual(try line("\\text{a\nb~c}"), "a b c")
        XCTAssertEqual(try line("\\textrm{for all }1"), "for all 1")
        XCTAssertEqual(try line("\\textbf{1 2}"), "\u{1D7CF} \u{1D7D0}")
        XCTAssertEqual(try line("\\textbf{\u{603B}\u{548C}}=5"), "\u{603B}\u{548C}=5")
        XCTAssertEqual(try line("\\mathrm{a b}"), "ab")
        XCTAssertEqual(try line("\\operatorname{arg\\,max}1"), "arg max1")
        try check("1~2", drawnAs: "1\\ 2")
        try check("1-2:3", drawnAs: "1 - 2 : 3")
    }

    func testACharacterWithAnyNumberOfMarksIsSkippedInAFormulaAndDrawnInText() throws {
        for count in [1, 5_000] {
            let character = "\u{20AC}" + String(repeating: "\u{E01EF}", count: count)
            try check("1\(character)+2", drawnAs: "1+2")
            try check("\\left\(character)(1\\right)", drawnAs: "\\left(1\\right)")
            XCTAssertEqual(try line("\\text{\(character)}"), character)
        }
    }

    func testCommonNamesAreDrawn() throws {
        XCTAssertEqual(try line("a\\&b"), "𝑎&𝑏")
        XCTAssertEqual(try line("\\text{R\\&D}"), "R&D")
        XCTAssertEqual(try line("\\begin{matrix}\\&&2\\end{matrix}"), "&2")
        XCTAssertEqual(try line("\\therefore 1\\because 2"), "∴1∵2")
        try check("a\\:b", drawnAs: "a\\>b")
        try check("1,\\dots,2", drawnAs: "1,\\ldots,2")
        try check("1+\\dotsb+2", drawnAs: "1+\\cdots+2")
        XCTAssertEqual(try line("\\lvert 1\\rvert"), "|1|")
        XCTAssertEqual(try line("\\lVert 1\\rVert"), "\u{2016}1\u{2016}")
        try check("\\left\\lVert\\frac12\\right\\rVert", drawnAs: "\\left\\|\\frac12\\right\\|")
        try check("\\left\\lvert\\frac12\\right\\rvert", drawnAs: "\\left|\\frac12\\right|")
        try check("\\begin{align*}1&=2\\\\3&=4\\end{align*}", drawnAs: "\\begin{aligned}1&=2\\\\3&=4\\end{aligned}")
        try check("\\begin{align}1&=2\\end{align}", drawnAs: "\\begin{aligned}1&=2\\end{aligned}")
        try check("\\begin{gather*}1\\\\2\\end{gather*}", drawnAs: "\\begin{gather}1\\\\2\\end{gather}")
    }
}
