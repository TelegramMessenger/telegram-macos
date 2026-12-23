import DocumentRecords
import Foundation
import XCTest

final class DocumentFormulaRasterTests: XCTestCase {
    private func makePreview(pixels: [UInt8], width: Int, height: Int, size: CGSize) -> DocumentImagePreview {
        DocumentImagePreview(data: Data(pixels), width: width, height: height, size: size)
    }

    func testValidationChecksImageMetricsAndBounds() {
        let preview = makePreview(pixels: [0, 0, 0, 255, 0, 0, 0, 128], width: 2, height: 1, size: CGSize(width: 20, height: 10))
        XCTAssertTrue(DocumentFormulaRaster(image: preview, fontSize: 20, ascent: 8, descent: 2).isValid)
        XCTAssertTrue(DocumentFormulaRaster(image: preview, fontSize: 1, ascent: 0, descent: 0).isValid)
        XCTAssertTrue(DocumentFormulaRaster(image: preview, fontSize: 256, ascent: 8, descent: 3).isValid)

        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: 0.5, ascent: 8, descent: 2).isValid)
        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: 257, ascent: 8, descent: 2).isValid)
        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: .nan, ascent: 8, descent: 2).isValid)
        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: .infinity, ascent: 8, descent: 2).isValid)
        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: 20, ascent: -0.1, descent: 2).isValid)
        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: 20, ascent: 8, descent: -0.1).isValid)
        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: 20, ascent: .nan, descent: 2).isValid)
        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: 20, ascent: 8, descent: .infinity).isValid)
        XCTAssertFalse(DocumentFormulaRaster(image: preview, fontSize: 20, ascent: 8, descent: 3.1).isValid)

        let badImage = makePreview(pixels: [0, 0, 0], width: 1, height: 1, size: CGSize(width: 10, height: 10))
        XCTAssertFalse(DocumentFormulaRaster(image: badImage, fontSize: 20, ascent: 5, descent: 2).isValid)
    }

    func testCodableRoundTripPreservesFields() throws {
        let preview = makePreview(pixels: [10, 20, 30, 200], width: 1, height: 1, size: CGSize(width: 12, height: 14))
        let original = DocumentFormulaRaster(image: preview, fontSize: 20, ascent: 9.5, descent: 3.25)
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(DocumentFormulaRaster.self, from: encoded)
        XCTAssertTrue(decoded.isValid)
        XCTAssertEqual(decoded.image.data, original.image.data)
        XCTAssertEqual(decoded.image.width, 1)
        XCTAssertEqual(decoded.image.height, 1)
        XCTAssertEqual(Double(decoded.image.size.width), 12)
        XCTAssertEqual(Double(decoded.image.size.height), 14)
        XCTAssertEqual(decoded.fontSize, 20)
        XCTAssertEqual(decoded.ascent, 9.5)
        XCTAssertEqual(decoded.descent, 3.25)
    }

    func testTintedPresentationScalesMetricsAndPreservesAlphaMask() throws {
        let pixels: [UInt8] = [
            99, 88, 77, 0,
            10, 20, 30, 128,
            0, 0, 0, 255,
            50, 50, 50, 64,
        ]
        let preview = makePreview(pixels: pixels, width: 2, height: 2, size: CGSize(width: 40, height: 20))
        let raster = DocumentFormulaRaster(image: preview, fontSize: 20, ascent: 14, descent: 4)

        let light = try XCTUnwrap(raster.tintedPresentation(fontSize: 16, red: 0, green: 0, blue: 0, alpha: 1))
        let dark = try XCTUnwrap(raster.tintedPresentation(fontSize: 24, red: 1, green: 1, blue: 1, alpha: 1))

        XCTAssertEqual(Double(dark.size.width) / Double(light.size.width), 1.5, accuracy: 0.0001)
        XCTAssertEqual(Double(dark.size.height) / Double(light.size.height), 1.5, accuracy: 0.0001)
        XCTAssertEqual(dark.ascent / light.ascent, 1.5, accuracy: 0.0001)
        XCTAssertEqual(dark.descent / light.descent, 1.5, accuracy: 0.0001)
        XCTAssertEqual(Double(light.size.width), 40 * (16 * 1.12 / 20), accuracy: 0.0001)
        XCTAssertEqual(light.ascent, 14 * (16 * 1.12 / 20), accuracy: 0.0001)
        XCTAssertEqual(light.descent, 4 * (16 * 1.12 / 20), accuracy: 0.0001)

        XCTAssertEqual(Array(light.image.data), [
            0, 0, 0, 0,
            0, 0, 0, 128,
            0, 0, 0, 255,
            0, 0, 0, 64,
        ])
        XCTAssertEqual(Array(dark.image.data), [
            0, 0, 0, 0,
            128, 128, 128, 128,
            255, 255, 255, 255,
            64, 64, 64, 64,
        ])
        XCTAssertNotEqual(light.image.data, dark.image.data)
        XCTAssertEqual(
            light.image.data.enumerated().filter { $0.offset % 4 == 3 }.map(\.element),
            dark.image.data.enumerated().filter { $0.offset % 4 == 3 }.map(\.element)
        )
    }

    func testTintedPresentationPremultipliesTranslucentColorsAndClampsOutOfGamut() throws {
        let preview = makePreview(pixels: [0, 0, 0, 255, 0, 0, 0, 100], width: 2, height: 1, size: CGSize(width: 10, height: 10))
        let raster = DocumentFormulaRaster(image: preview, fontSize: 10, ascent: 7, descent: 2)

        let translucent = try XCTUnwrap(raster.tintedPresentation(fontSize: 10, red: 1, green: 0.5, blue: 0, alpha: 0.5))
        XCTAssertEqual(Array(translucent.image.data), [
            128, 64, 0, 128,
            50, 25, 0, 50,
        ])

        let clamped = try XCTUnwrap(raster.tintedPresentation(fontSize: 10, red: -0.5, green: 2.0, blue: 0.25, alpha: 1.5))
        XCTAssertEqual(Array(clamped.image.data), [
            0, 255, 64, 255,
            0, 100, 25, 100,
        ])

        let largeScale = try XCTUnwrap(DocumentFormulaRaster(image: preview, fontSize: 1, ascent: 7, descent: 2).tintedPresentation(fontSize: 256, red: 1, green: 1, blue: 1, alpha: 1))
        XCTAssertEqual(Double(largeScale.image.size.width), 10)
        XCTAssertEqual(Double(largeScale.size.width), 10 * 256 * 1.12, accuracy: 0.001)
    }

    func testTintedPresentationRejectsInvalidInputs() {
        let preview = makePreview(pixels: [0, 0, 0, 255], width: 1, height: 1, size: CGSize(width: 10, height: 10))
        let valid = DocumentFormulaRaster(image: preview, fontSize: 20, ascent: 6, descent: 2)
        XCTAssertNil(valid.tintedPresentation(fontSize: 0, red: 0, green: 0, blue: 0, alpha: 1))
        XCTAssertNil(valid.tintedPresentation(fontSize: 257, red: 0, green: 0, blue: 0, alpha: 1))
        XCTAssertNil(valid.tintedPresentation(fontSize: .nan, red: 0, green: 0, blue: 0, alpha: 1))
        XCTAssertNil(valid.tintedPresentation(fontSize: 20, red: .nan, green: 0, blue: 0, alpha: 1))
        XCTAssertNil(valid.tintedPresentation(fontSize: 20, red: 0, green: .infinity, blue: 0, alpha: 1))
        XCTAssertNil(valid.tintedPresentation(fontSize: 20, red: 0, green: 0, blue: -.infinity, alpha: 1))
        XCTAssertNil(valid.tintedPresentation(fontSize: 20, red: 0, green: 0, blue: 0, alpha: .nan))

        let invalid = DocumentFormulaRaster(image: preview, fontSize: 0, ascent: 6, descent: 2)
        XCTAssertNil(invalid.tintedPresentation(fontSize: 20, red: 0, green: 0, blue: 0, alpha: 1))
    }
}
