import XCTest
import WidgetRenderCore

final class WidgetColorMatrixCoreTests: XCTestCase {
    func testOnlyBoundedNineValueMatricesAreAccepted() {
        XCTAssertNil(WidgetColorMatrix(nil))
        for count in [0, 8, 10] {
            XCTAssertNil(WidgetColorMatrix(Array(repeating: 1, count: count)))
        }
        for value in [Double.nan, .infinity, -.infinity, 4.0.nextUp, (-4.0).nextDown] {
            XCTAssertNil(WidgetColorMatrix([1, 0, 0, 0, 1, 0, 0, 0, value]))
        }
    }

    func testRGBRowsBecomeBGRASourceCoefficients() throws {
        let halfStep = 0.5 / Double(WidgetColorMatrix.divisor)
        let matrix = try XCTUnwrap(WidgetColorMatrix([1, 2, 3, 4, 0, -4, halfStep, -halfStep, 0.25]))
        XCTAssertEqual(matrix.coefficients, [
            256, -4096, 3072, 0,
            -1, 0, 2048, 0,
            1, 4096, 1024, 0,
            0, 0, 0, 1024
        ])
    }

    func testEqualityDistinguishesSettingsThatRoundToTheSameCoefficients() throws {
        let identity = try XCTUnwrap(WidgetColorMatrix([1, 0, 0, 0, 1, 0, 0, 0, 1]))
        let changed = try XCTUnwrap(WidgetColorMatrix([1, 0, 0, 0, 1, 0, 0, 0, 1.0.nextDown]))
        XCTAssertEqual(identity.coefficients, changed.coefficients)
        XCTAssertNotEqual(identity, changed)
    }
}
