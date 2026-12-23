import Foundation
import GalleryRecognitionModel
import XCTest

final class RecognitionOverlayTests: XCTestCase {
    func testPointUsesTheImageCoordinateSystem() {
        let bounds = CGRect(x: 0, y: 0, width: 120, height: 80)
        let point = CGPoint(x: 30, y: 20)
        XCTAssertEqual(RecognitionOverlay.normalizedPoint(point, in: bounds, flipped: true), CGPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(RecognitionOverlay.normalizedPoint(point, in: bounds, flipped: false), CGPoint(x: 0.25, y: 0.25))
        XCTAssertEqual(RecognitionOverlay.normalizedPoint(.zero, in: bounds, flipped: true), CGPoint(x: 0, y: 1))
        for point in [CGPoint(x: 120, y: 20), CGPoint(x: 30, y: 80), CGPoint(x: -1, y: 0), CGPoint(x: 0, y: -1)] {
            XCTAssertNil(RecognitionOverlay.normalizedPoint(point, in: bounds, flipped: false))
        }
        XCTAssertNil(RecognitionOverlay.normalizedPoint(.zero, in: .zero, flipped: true))
    }

    func testRangesCountUTF16WithoutInterveningSeparators() {
        let request = RecognitionOverlay.request(["A😀", "", "e\u{301}", "字"])
        XCTAssertEqual(request.text, "A😀e\u{301}字")
        XCTAssertEqual(request.ranges, [0..<3, 3..<3, 3..<5, 5..<6])
    }

    func testFilteredTranslationsKeepTheirOriginalPositions() throws {
        let blocks = ["one", "٢٣", "same", "two", "missing"]
        let items = try XCTUnwrap(RecognitionOverlay.translations(of: blocks, result: "😀99same二", ranges: [0..<2, 2..<4, 4..<8, 8..<9]))
        XCTAssertEqual(items.map(\.index), [0, 3])
        XCTAssertEqual(items.map(\.text), ["😀", "二"])
    }

    func testEmptyAndUnusableRepliesFallBackToRecognition() {
        for ranges in [[], [-1..<0], [0..<4], [0..<1, 1..<3]] as [[Range<Int>]] {
            XCTAssertNil(RecognitionOverlay.translations(of: ["one"], result: "uno", ranges: ranges))
        }
        XCTAssertNil(RecognitionOverlay.translations(of: ["one"], result: "", ranges: [0..<0]))
        XCTAssertEqual(RecognitionOverlay.translations(of: ["one"], result: "one", ranges: [0..<3])?.count, 0)
    }
}
