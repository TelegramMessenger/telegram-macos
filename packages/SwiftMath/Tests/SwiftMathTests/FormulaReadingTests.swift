import XCTest
import PlatformServices
import SwiftMath

final class FormulaReadingTests: XCTestCase {
    func testParserRejectsMalformedOptionsUnicodeNotAndUnclosedGroups() {
        for formula in [#"\cfrac[l{1}{2}"#, #"\not"#, #"\left({1\right)"#, #"\substack{1\\2"#, #"1\\[4pt]2"#] {
            XCTAssertNil(MTMathRenderer.render(latex: formula, fontSize: 20, fonts: FakeFormulaFonts(), isAuthoring: true), formula)
        }
    }

    func testLettersOfATextAndDelimitersKeepTheirPositions() throws {
        let parts = try texts(#"(\text{ab}),x"#)
        XCTAssertEqual(parts.map(\.text), ["(", "a", "b", ")", ",", "𝑥"])
        for (part, x) in zip(parts, [0, 7.78, 17.78, 28.9, 36.68, 42.24]) { XCTAssertEqual(part.x, x, accuracy: 0.001, part.text) }
        XCTAssertEqual(Set(parts.map(\.y)).count, 1)
    }

    func testSpaceAloneMakesAnEmptyLineButStyleAloneDoesNot() throws {
        XCTAssertTrue(try marks(#"\quad"#).isEmpty)
        XCTAssertNil(MTMathRenderer.render(latex: #"\displaystyle"#, fontSize: 20, fonts: FakeFormulaFonts()))
    }

    private func marks(_ latex: String, file: StaticString = #filePath, line: UInt = #line) throws -> [PlatformFormulaMark] {
        try XCTUnwrap(MTMathRenderer.render(latex: latex, fontSize: 20, fonts: FakeFormulaFonts()), "\(latex) is not drawn", file: file, line: line).drawing.marks
    }

    private func texts(_ latex: String, file: StaticString = #filePath, line: UInt = #line) throws -> [(text: String, x: CGFloat, y: CGFloat)] {
        try marks(latex, file: file, line: line).compactMap { mark in
            guard case let .text(text, _, point, origin) = mark else { return nil }
            return (text, point.x + origin.x, point.y + origin.y)
        }
    }
}
