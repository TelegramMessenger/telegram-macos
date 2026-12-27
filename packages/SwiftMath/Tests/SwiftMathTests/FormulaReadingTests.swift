import XCTest
import PlatformServices
@testable import SwiftMath

final class FormulaReadingTests: XCTestCase {
    func testExtensibleArrowAndMatrixOptionsIgnoreLeadingWhitespace() throws {
        try check(#"1\xrightarrow [2]{3}4"#, drawnAs: #"1\xrightarrow[2]{3}4"#)
        try check(#"\begin{matrix*} [r]1\\222\end{matrix*}"#, drawnAs: #"\begin{matrix*}[r]1\\222\end{matrix*}"#)
    }

    func testParserRejectsMalformedOptionsUnicodeNotAndUnclosedGroups() {
        for formula in [#"\cfrac[l{1}{2}"#, #"1\not α=2"#, #"\left({1\right)"#, #"\substack{1\\2"#] {
            XCTAssertNil(MTMathListBuilder.buildForAuthoring(fromString: formula), formula)
        }
    }

    func testSizedDelimitersKeepTheirHeightAndSide() throws {
        let list = try XCTUnwrap(MTMathListBuilder.buildForAuthoring(fromString: #"\big(\Bigl[\biggm|\Biggr)"#))
        let delimiters = list.atoms.compactMap { $0 as? MTInner }
        XCTAssertEqual(delimiters.map { $0.leftBoundary?.nucleus }, ["(", "[", "|", ""])
        XCTAssertEqual(delimiters.map { $0.rightBoundary?.nucleus }, ["", "", "", ")"])
        XCTAssertEqual(delimiters.map { $0.delimiterHeight }, [1, 1.4, 1.8, 2.2])
    }

    func testTextAndDelimitersKeepTheirPositionsAndSourceRanges() throws {
        let font = try XCTUnwrap(MTFont(fonts: FakeFormulaFonts(), size: 20))
        let word = MTMathAtom(type: .ordinary, value: "ab")
        word.fontStyle = .roman
        let list = MTMathList(atoms: [
            MTMathAtom(type: .open, value: "("), word, MTMathAtom(type: .close, value: ")"),
            MTMathAtom(type: .punctuation, value: ","), MTMathAtom(type: .variable, value: "x")
        ])
        let line = try XCTUnwrap(MTTypesetter.createLineForMathList(list, font: font, style: .text))
        let runs = line.subDisplays.compactMap { $0 as? MTCTLineDisplay }
        XCTAssertEqual(runs.map(\.text), ["(", "a", "b", ")", ",", "𝑥"])
        XCTAssertEqual(runs.map(\.position), [0, 10, 20, 30, 40, 50].map { CGPoint(x: $0, y: 0) })
        XCTAssertEqual(runs.map(\.range), [0, 1, 1, 2, 3, 4].map { NSMakeRange($0, 1) })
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
        guard case let .glyphs(_, _, _, _, point) = sum.drawing.marks.last else { return XCTFail() }
        XCTAssertEqual(point.x, -2.64, accuracy: 0.001)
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
        for latex in ["\\not", "\\not1", "\\not e", "\\not i", "\\not\\alpha"] {
            XCTAssertNil(MTMathRenderer.render(latex: latex, fontSize: 20, fonts: FakeFormulaFonts()), latex)
        }
    }

    func testFractionCommandsPreserveStyleAndAlignment() throws {
        let cases: [(String, MTLineStyle?, String?)] = [
            ("frac", nil, nil), ("dfrac", .display, nil), ("tfrac", .text, nil), ("cfrac[r]", nil, "r")
        ]
        for (command, style, alignment) in cases {
            let list = MTMathListBuilder.buildForAuthoring(fromString: "\\\(command){1}2")
            let fraction = try XCTUnwrap(list?.atoms.first as? MTFraction, command)
            XCTAssertEqual(fraction.isContinuedFraction, alignment != nil, command)
            XCTAssertEqual(fraction.alignment, alignment ?? "c", command)
            XCTAssertEqual((fraction.numerator?.atoms.first as? MTMathStyle)?.style, style, command)
            XCTAssertEqual((fraction.denominator?.atoms.first as? MTMathStyle)?.style, style, command)
            XCTAssertEqual(fraction.numerator?.atoms.last?.nucleus, "1", command)
            XCTAssertEqual(fraction.denominator?.atoms.last?.nucleus, "2", command)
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
                var error: NSError?
                let table = MTMathListBuilder.build(fromString: body, error: &error)
                XCTAssertEqual(table != nil, rows == 250)
                XCTAssertEqual(error?.code, rows == 250 ? nil : MTParseErrors.tableTooLarge.rawValue)
            }
        }
    }

    func testRejectsTwoRowBreaksInsideOneCell() {
        var error: NSError?
        let input = #"\begin{matrix}{x\\y\\z\end{matrix}"#
        XCTAssertNil(MTMathListBuilder.build(fromString: input, error: &error))
        XCTAssertEqual(error?.code, MTParseErrors.invalidTableState.rawValue)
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
        XCTAssertEqual(relation, [5.56, 5.56])
        XCTAssertEqual(binary, [4.44, 4.44])
        XCTAssertEqual(try gaps("2=^13", around: "=").first, 0)
        XCTAssertEqual(try XCTUnwrap(texts(#"2\\3"#).last).x, 21.111, accuracy: 0.001)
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

    func testEveryASCIICharacterHasItsKind() {
        let kinds: [(MTMathAtomType, String)] = [(.open, "(["), (.close, ")]!?"), (.punctuation, ",;"), (.relation, "=<>:"), (.binaryOperator, "+-*"),
                                                 (.number, ".0123456789"), (.ordinary, "'\"/@`|")]
        for code in UInt8(0) ..< 128 {
            let character = Character(Unicode.Scalar(code))
            let kind = character.isLetter ? .variable : kinds.first { $0.1.contains(character) }?.0
            XCTAssertEqual(MTMathAtomFactory.atom(forCharacter: character)?.type, kind, "\(code)")
        }
    }

    func testOnlyASingleASCIICharacterIsReadAsASCII() throws {
        for skipped in ["\u{212A}", "\u{37E}", "q\u{301}", "+\u{301}", "\r\n", "\u{7F}"] {
            try check("1\(skipped)+2", drawnAs: "1+2")
        }
        XCTAssertEqual(try line("1\u{411}\u{301}+2"), "1\u{411}\u{301}+2")
        XCTAssertEqual(Array(changeFont("\u{212A}", fontStyle: .roman).unicodeScalars), ["\u{212A}"])
        try check("\\piq\u{301}+2", drawnAs: "\\pi+2")
    }

    func testEveryStyleOfALatinCharacterIsTheStyledCharacter() {
        let text = "ABCEFHILMRZabeghoz0189."
        for style in (0...).lazy.map(MTFontStyle.init(rawValue:)).prefix(while: { $0 != nil }).compactMap({ $0 }) {
            let styled = String(String.UnicodeScalarView(text.map { Unicode.Scalar(styleCharacter($0, fontStyle: style))! }))
            XCTAssertEqual(changeFont(text, fontStyle: style), styled, "\(style)")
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
            "\\overline{\\overline{1-}^{2-}}_{3-}": "1−@0 2@200 −@301 3@371 −@472",
            "\\underline{\\hat{1-}^{2-}}_{3-}": "1−@0 2−@200 3−@340",
            "1^23^4-\\frac{1-}{2-}": "1@0 2@100 3@181 4@281 −@407 1−@551 2−@551",
            "\\sqrt[3-]{1-}+\\left(-2-\\right)": "1−@304 3−@56 +@549 −2−@816",
            "\\begin{matrix}-1&2-\\\\3-4&f'\\end{matrix}": "−@94 1@239 2@589 −@733 3@0 −@144 4@289 𝑓'@611",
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

    func testFinalizingANestedFormulaTakesTimeInProportionToItsDepth() {
        func time(depth: Int) -> UInt64 {
            return (0 ..< 7).map { _ in
                let formula = (0 ..< depth).reduce(MTMathList(atom: MTMathAtom(type: .number, value: "1"))) { inner, _ in
                    let fraction = MTFraction()
                    fraction.numerator = inner
                    return MTMathList(atom: fraction)
                }
                let start = DispatchTime.now().uptimeNanoseconds
                formula.finalize()
                XCTAssertEqual(formula.atoms.count, 1)
                return DispatchTime.now().uptimeNanoseconds - start
            }.min()!
        }
        XCTAssertLessThan(time(depth: 400), 20 * time(depth: 50))
    }
}
