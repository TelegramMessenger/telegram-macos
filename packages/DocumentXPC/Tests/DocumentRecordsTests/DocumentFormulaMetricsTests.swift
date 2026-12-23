import DocumentRecords
import XCTest

final class DocumentFormulaMetricsTests: XCTestCase {
    private let tolerance = 1e-9

    func testValidationAcceptsValidBoundsAndExactAllowance() {
        XCTAssertTrue(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 1, ascent: 14, descent: 6))
        XCTAssertTrue(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 256, ascent: 0, descent: 0))
        XCTAssertTrue(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 20, ascent: 15, descent: 6))
        XCTAssertTrue(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 12.5, fontSize: 16, ascent: 10.5, descent: 3))
    }

    func testValidationRejectsInvalidImageAndNumericBounds() {
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: false, imageHeight: 20, fontSize: 20, ascent: 10, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: .nan, fontSize: 20, ascent: 10, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: .infinity, fontSize: 20, ascent: 10, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 0.99, ascent: 10, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 256.01, ascent: 10, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: .nan, ascent: 10, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: .infinity, ascent: 10, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 20, ascent: .nan, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 20, ascent: 10, descent: .infinity))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 20, ascent: -0.1, descent: 5))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 20, ascent: 10, descent: -0.1))
        XCTAssertFalse(DocumentFormulaMetrics.isValid(imageValid: true, imageHeight: 20, fontSize: 20, ascent: 15, descent: 6.01))
    }

    func testPresentationMetricsScaling() throws {
        let metrics = try XCTUnwrap(
            DocumentFormulaMetrics.presentationMetrics(
                targetFontSize: 15,
                baseFontSize: 20,
                imageWidth: 80,
                imageHeight: 40,
                ascent: 30,
                descent: 10
            )
        )
        let expectedScale = 15.0 * 1.12 / 20.0
        XCTAssertEqual(metrics.width, 80 * expectedScale, accuracy: tolerance)
        XCTAssertEqual(metrics.height, 40 * expectedScale, accuracy: tolerance)
        XCTAssertEqual(metrics.ascent, 30 * expectedScale, accuracy: tolerance)
        XCTAssertEqual(metrics.descent, 10 * expectedScale, accuracy: tolerance)
    }

    func testPresentationMetricsRejectsInvalidFontSizes() {
        XCTAssertNil(DocumentFormulaMetrics.presentationMetrics(targetFontSize: 0.5, baseFontSize: 20, imageWidth: 80, imageHeight: 40, ascent: 30, descent: 10))
        XCTAssertNil(DocumentFormulaMetrics.presentationMetrics(targetFontSize: 257, baseFontSize: 20, imageWidth: 80, imageHeight: 40, ascent: 30, descent: 10))
        XCTAssertNil(DocumentFormulaMetrics.presentationMetrics(targetFontSize: .nan, baseFontSize: 20, imageWidth: 80, imageHeight: 40, ascent: 30, descent: 10))
        XCTAssertNil(DocumentFormulaMetrics.presentationMetrics(targetFontSize: .infinity, baseFontSize: 20, imageWidth: 80, imageHeight: 40, ascent: 30, descent: 10))
        XCTAssertNil(DocumentFormulaMetrics.presentationMetrics(targetFontSize: 16, baseFontSize: 0, imageWidth: 80, imageHeight: 40, ascent: 30, descent: 10))
        XCTAssertNil(DocumentFormulaMetrics.presentationMetrics(targetFontSize: 16, baseFontSize: -10, imageWidth: 80, imageHeight: 40, ascent: 30, descent: 10))
        XCTAssertNil(DocumentFormulaMetrics.presentationMetrics(targetFontSize: 16, baseFontSize: .nan, imageWidth: 80, imageHeight: 40, ascent: 30, descent: 10))
        XCTAssertNil(DocumentFormulaMetrics.presentationMetrics(targetFontSize: 16, baseFontSize: .infinity, imageWidth: 80, imageHeight: 40, ascent: 30, descent: 10))
    }
}
