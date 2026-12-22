import XCTest
@testable import SwiftMath

final class FormulaLayoutTests: XCTestCase {
    private func font() throws -> MTFont {
        try XCTUnwrap(MTFontManager.fontManager.latinModernFont(withSize: 18))
    }

    private func layout(_ latex: String) throws -> [MTDisplay] {
        var error: NSError?
        let formula = try XCTUnwrap(MTMathListBuilder.build(fromString: latex, error: &error))
        return try XCTUnwrap(MTTypesetter.createLineForMathList(formula, font: font(), style: .display)).subDisplays
    }

    func testMeasuresTextAndOperatorSpacing() throws {
        let calculator = MTElementWidthCalculator(font: try font(), style: .display)
        XCTAssertEqual(calculator.measureText(""), 0)
        XCTAssertGreaterThan(calculator.measureText("1"), 0)
        XCTAssertEqual(calculator.measureText("12"), calculator.measureText("1") * 2, accuracy: 0.001)
        XCTAssertEqual(calculator.measureOperator("+", type: .binaryOperator), calculator.measureText("+") + 8, accuracy: 0.001)
        XCTAssertEqual(calculator.measureOperator("=", type: .relation), calculator.measureText("=") + 10, accuracy: 0.001)
    }

    func testPlacesOperatorsBetweenTheirOperandsOnOneLine() throws {
        let displays = try layout("1+2=3")
        let font = try font()
        XCTAssertEqual(displays.map(\.position.y), [0, 0, 0, 0, 0])
        let digit = font.width(of: "1"), plus = font.width(of: "+"), equals = font.width(of: "=")
        let expected = [0, digit + 4, digit + plus + 8, digit * 2 + plus + 13, digit * 2 + plus + equals + 18]
        for (display, x) in zip(displays, expected) {
            XCTAssertEqual(display.position.x, x, accuracy: 0.001)
        }
    }

    func testPlacesScriptsAboveAndBelowTheSameEdge() throws {
        let displays = try layout("1^2_3")
        XCTAssertEqual(displays.count, 3)
        XCTAssertGreaterThan(displays[1].position.y, 0)
        XCTAssertLessThan(displays[2].position.y, 0)
        XCTAssertEqual(displays[1].position.x, displays[2].position.x, accuracy: 0.001)
        XCTAssertEqual(displays[1].position.x, try font().width(of: "1"), accuracy: 0.001)
    }
}
