import XCTest
import PlatformServices
import SwiftMath

final class FormulaReadingTests: XCTestCase {
    func testExtensibleArrowAndMatrixOptionsIgnoreLeadingWhitespace() throws {
        try check(#"1\xrightarrow [2]{3}4"#, drawnAs: #"1\xrightarrow[2]{3}4"#)
        try check(#"\begin{matrix*} [r]1\\222\end{matrix*}"#, drawnAs: #"\begin{matrix*}[r]1\\222\end{matrix*}"#)
    }

    func testParserRejectsMalformedOptionsUnicodeNotAndUnclosedGroups() {
        for formula in [#"\cfrac[l{1}{2}"#, #"\not"#, #"\left({1\right)"#, #"\substack{1\\2"#] {
            XCTAssertNil(MTMathRenderer.render(latex: formula, fontSize: 20, fonts: FakeFormulaFonts(), isAuthoring: true), formula)
        }
    }

    func testSizedDelimitersKeepTheirHeightAndSide() throws {
        let formula = try XCTUnwrap(MTMathRenderer.render(latex: #"\big(\Bigl[\biggm|\Biggr)"#, fontSize: 20, fonts: Platform.headless().formulaFonts, isAuthoring: true))
        let signs = formula.drawing.marks.compactMap { mark -> String? in
            guard case let .glyphs(ids, _, _, _, _) = mark else { return nil }
            return ids.map(formula.drawing.font.name(of:)).joined()
        }
        XCTAssertEqual(signs, ["parenleft.v1", "bracketleft.v3", "divides.v4", "parenright.v6"])
    }

    func testLettersOfATextAndDelimitersKeepTheirPositions() throws {
        let parts = try texts(#"(\text{ab}),x"#)
        XCTAssertEqual(parts.map(\.text), ["(", "a", "b", ")", ",", "𝑥"])
        for (part, x) in zip(parts, [0, 7.78, 17.78, 28.9, 36.68, 42.24]) { XCTAssertEqual(part.x, x, accuracy: 0.001, part.text) }
        XCTAssertEqual(Set(parts.map(\.y)).count, 1)
    }

    func testItalicOverhangExtendsTheDrawingButNotTheAdvance() throws {
        let fonts = Platform.headless().formulaFonts
        let letter = try XCTUnwrap(MTMathRenderer.render(latex: "f", fontSize: 20, fonts: fonts))
        XCTAssertEqual(letter.width, 11.04, accuracy: 0.001)
        let sum = try XCTUnwrap(MTMathRenderer.render(latex: "f+1", fontSize: 20, fonts: fonts))
        guard case let .text("+", _, point, _) = sum.drawing.marks.dropFirst().first else { return XCTFail() }
        XCTAssertEqual(point.x, 9.8 + 40.0 / 9, accuracy: 0.001)
    }

    func testCenteredLimitsKeepTheAccentAlignedWithTheOperator() throws {
        let fonts = Platform.headless().formulaFonts
        let sum = try XCTUnwrap(MTMathRenderer.render(latex: #"\hat{\sum_i}"#, fontSize: 20, fonts: fonts))
        guard case let .glyphs(_, _, _, _, hat) = sum.drawing.marks.last, case let .glyphs(_, _, _, _, sign) = sum.drawing.marks.dropLast().last else { return XCTFail() }
        XCTAssertEqual(hat.x - sign.x, -2.64, accuracy: 0.001)
    }

    func testSpaceAloneMakesAnEmptyLineButStyleAloneDoesNot() throws {
        XCTAssertTrue(try marks(#"\quad"#).isEmpty)
        XCTAssertNil(MTMathRenderer.render(latex: #"\displaystyle"#, fontSize: 20, fonts: FakeFormulaFonts()))
    }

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
        for letter in ["1", "e", "i", "\\alpha"] {
            try check("\\not \(letter)", drawnAs: "\\cancel{\(letter)}")
        }
    }

    func testFractionCommandsPreserveStyleAndAlignment() throws {
        for (command, style) in [("dfrac", "displaystyle"), ("tfrac", "textstyle")] {
            for outer in ["", "\\textstyle"] {
                try check("\(outer)\\\(command){\\frac12}{3}", drawnAs: "\(outer)\\frac{\\\(style)\\frac12}{\\\(style)3}")
            }
        }
        XCTAssertNotEqual(try marks(#"\dfrac{\frac12}{3}"#), try marks(#"\tfrac{\frac12}{3}"#))
        for alignment in ["", "[l]", "[c]", "[r]"] {
            try check("\\cfrac\(alignment){1}{23}", drawnAs: "\\frac{1}{23}")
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

    func testLongSumsStayOnOneBaselinePerMatrixRow() throws {
        let sum = String(repeating: "1+", count: 40) + "2"
        let parts = try texts("\\begin{matrix}\(sum)\\\\3\\end{matrix}")
        XCTAssertEqual(parts.map(\.text).joined(), sum + "3")
        let first = try XCTUnwrap(parts.first)
        XCTAssertTrue(parts.dropLast().allSatisfy { $0.y == first.y })
        XCTAssertLessThan(try XCTUnwrap(parts.last).y, first.y)
    }

    func testNestedMatrixKeepsTheOuterRowAndColumn() throws {
        let cells = try texts(#"1&\begin{matrix}2\\3\end{matrix}\cr 4&5"#)
        XCTAssertEqual(cells.map(\.text), ["1", "2", "3", "4", "5"])
        guard cells.count == 5 else { return }
        XCTAssertEqual(cells[0].x, cells[3].x)
        XCTAssertEqual(cells[1].x, cells[4].x)
        XCTAssertGreaterThan(cells[1].y, cells[2].y)
        XCTAssertGreaterThan(cells[2].y, cells[3].y)
        XCTAssertEqual(cells[3].y, cells[4].y)
    }

    func testRaggedTablesAreBoundedByTheirWidestRow() {
        let wide = String(repeating: "&", count: 399)
        for wideFirst in [true, false] {
            for rows in [250, 251] {
                let breaks = String(repeating: #"\cr"#, count: rows - 1)
                let body = wideFirst ? wide + breaks : breaks + wide + "1"
                let table = MTMathRenderer.render(latex: body, fontSize: 1, fonts: FakeFormulaFonts())
                XCTAssertEqual(table != nil, rows == 250)
            }
        }
    }

    func testRejectsTwoRowBreaksInsideOneCell() {
        XCTAssertNil(MTMathRenderer.render(latex: #"\begin{matrix}{x\\y\\z\end{matrix}"#, fontSize: 20, fonts: FakeFormulaFonts()))
    }

    func testSmallMatrixStartsEachCellInScriptStyle() throws {
        try check(#"\begin{smallmatrix}-\frac12\\\frac34\end{smallmatrix}"#,
                  drawnAs: #"\begin{matrix}\scriptstyle-\frac12\\\scriptstyle\frac34\end{matrix}"#)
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
        XCTAssertEqual(try texts("\\xrightarrow{1}").map(\.text), ["1"])
        XCTAssertEqual(try texts("\\xleftarrow[2]{1}").sorted { $0.y > $1.y }.map(\.text), ["1", "2"])
        XCTAssertEqual(try texts("3^{\\overset{1}{2}}").count, 3)
    }

    private func gaps(_ latex: String, around symbol: String) throws -> [CGFloat] {
        let parts = try texts(latex), middle = try XCTUnwrap(parts.first { $0.text == symbol }), last = try XCTUnwrap(parts.last { $0.text == "3" })
        let width = try XCTUnwrap(MTMathRenderer.render(latex: "\\text{\(symbol)}", fontSize: 20, fonts: FakeFormulaFonts())).width
        return [middle.x - 10, last.x - middle.x - width].map { ($0 * 100).rounded() / 100 }
    }

    func testTextAroundARelationKeepsItsSpaces() throws {
        let relation = try gaps("2=3", around: "="), binary = try gaps("2+3", around: "+")
        XCTAssertEqual(relation, [5.56, 5.56])
        XCTAssertEqual(binary, [4.44, 4.44])
        XCTAssertEqual(try gaps("2=^13", around: "=").first, 0)
        XCTAssertEqual(try XCTUnwrap(texts(#"2\\3"#).last).x, 21.111, accuracy: 0.001)
        XCTAssertEqual(try gaps("2\\overset{1}{=}3", around: "="), relation)
        XCTAssertEqual(try gaps("2\\underset{1}{=}3", around: "="), relation)
        XCTAssertEqual(try texts("2\\xrightarrow{1}3").map { ($0.x * 100).rounded() / 100 }, [0, 26.75, 50.49])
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
        XCTAssertNil(MTMathRenderer.render(latex: "1\\\\[4pt]2", fontSize: 20, fonts: FakeFormulaFonts(), isAuthoring: true))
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

    func testOnlyASingleASCIICharacterIsReadAsASCII() throws {
        for skipped in ["+\u{301}", "\r\n", "\u{7F}"] { try check("1\(skipped)+2", drawnAs: "1+2") }
        for kept in ["1\u{212A}+2", "1\u{37E}+2"] { XCTAssertEqual(try line(kept), kept) }
        try check("1q\u{301}+2", drawnAs: "1\\acute{q}+2")
        XCTAssertEqual(try line("1\u{411}\u{301}+2"), "1\u{411}\u{301}+2")
        XCTAssertEqual(Array(try line("\\text{\u{212A}}").unicodeScalars), ["\u{212A}"])
        try check("\\piq\u{301}+2", drawnAs: "\\pi \\acute{q}+2")
    }

    func testEveryStyleOfALatinCharacterIsTheStyledCharacter() throws {
        for (command, styled) in [
            ("mathrm", "ABCEFHILMRZabeghoz0189."), ("mathbf", "𝐀𝐁𝐂𝐄𝐅𝐇𝐈𝐋𝐌𝐑𝐙𝐚𝐛𝐞𝐠𝐡𝐨𝐳𝟎𝟏𝟖𝟗."),
            ("mathcal", "𝒜ℬ𝒞ℰℱℋℐℒℳℛ𝒵𝑎𝑏ℯℊℎℴ𝑧0189."), ("mathtt", "𝙰𝙱𝙲𝙴𝙵𝙷𝙸𝙻𝙼𝚁𝚉𝚊𝚋𝚎𝚐𝚑𝚘𝚣𝟶𝟷𝟾𝟿."),
            ("mathit", "𝐴𝐵𝐶𝐸𝐹𝐻𝐼𝐿𝑀𝑅𝑍𝑎𝑏𝑒𝑔ℎ𝑜𝑧0189."), ("mathsf", "𝖠𝖡𝖢𝖤𝖥𝖧𝖨𝖫𝖬𝖱𝖹𝖺𝖻𝖾𝗀𝗁𝗈𝗓𝟢𝟣𝟪𝟫."),
            ("mathfrak", "𝔄𝔅ℭ𝔈𝔉ℌℑ𝔏𝔐ℜℨ𝔞𝔟𝔢𝔤𝔥𝔬𝔷0189."), ("mathbb", "𝔸𝔹ℂ𝔼𝔽ℍ𝕀𝕃𝕄ℝℤ𝕒𝕓𝕖𝕘𝕙𝕠𝕫𝟘𝟙𝟠𝟡."),
            ("bm", "𝑨𝑩𝑪𝑬𝑭𝑯𝑰𝑳𝑴𝑹𝒁𝒂𝒃𝒆𝒈𝒉𝒐𝒛𝟎𝟏𝟖𝟗."),
        ] {
            XCTAssertEqual(try line("\\\(command){ABCEFHILMRZabeghoz0189.}"), styled, command)
        }
    }

    func testDelimitersAroundAFormulaAreNotDrawn() throws {
        for latex in ["$$1+2$$", "\\[1+2\\]", " \n\\[1+2\\]\u{3000}"] {
            try check(latex, drawnAs: "1+2")
        }
        for latex in ["$1+\\frac12$", "\\(1+\\frac12\\)", "\t$1+\\frac12$ "] {
            try check(latex, drawnAs: "\\textstyle 1+\\frac12")
        }
        try check("{1\\choose 2}", drawnAs: "\\binom{1}{2}")
    }

    func testEveryPartOfANestedFormulaKeepsItsPlace() throws {
        let places = [
            "\\overline{\\overline{1-}^{2-}}_{3-}": "1−@0 2@256 −@357 3@466 −@567",
            "\\underline{\\hat{1-}^{2-}}_{3-}": "1−@0 2−@256 3−@435",
            "1^23^4-\\frac{1-}{2-}": "1@0 2@100 3@181 4@281 −@407 1−@607 2−@607",
            "\\sqrt[3-]{1-}+\\left(-2-\\right)": "1−@239 3−@56 +@539 −2−@839",
            "\\begin{matrix}-1&2-\\\\3-4&f'\\end{matrix}": "−@94 1@294 2@644 −@789 3@0 −@144 4@344 𝑓'@718",
        ]
        for (latex, expected) in places {
            XCTAssertEqual(try texts(latex).map { "\($0.text)@\(Int(($0.x * 10).rounded()))" }.joined(separator: " "), expected, latex)
        }
    }

    func testAlignedCellsKeepTheirOwnTextAndScripts() throws {
        XCTAssertEqual(try line(#"\begin{aligned}a&xy\\b&zt^2\end{aligned}"#), "𝑎𝑥𝑦𝑏𝑧𝑡2")
    }

    func testRedrawingAnAccentDoesNotRepeatLettersInTheRootDegree() throws {
        XCTAssertEqual(try line(#"\hat{\hat{\sqrt[xy]{x}}}^2"#), "𝑥𝑥𝑦2")
    }
}
