import LoomAppKit
import XCTest
@testable import ImageCanvasUI

final class EditImageCutoutTests: XCTestCase {
    func testCutoutLandsInItsPlaceOnAClearCanvas() throws {
        let subject = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data(1 ... 8))))
        let canvas = try XCTUnwrap(editImageCanvasCutoutImage(subject, in: CGRect(x: 1 / 3.0, y: 0.5, width: 2 / 3.0, height: 0.5)))
        XCTAssertEqual([canvas.width, canvas.height], [3, 2])
        XCTAssertEqual(canvas.pixels?.premultipliedRGBA, Data(count: 4) + Data(1 ... 8) + Data(count: 12))
        let clipped = try XCTUnwrap(editImageCanvasCutoutImage(subject, in: CGRect(x: 0.6, y: 0.5, width: 2 / 3.0, height: 0.5)))
        XCTAssertEqual(clipped.pixels?.premultipliedRGBA, Data(count: 8) + Data(1 ... 4) + Data(count: 12))
        XCTAssertNil(editImageCanvasCutoutImage(subject, in: CGRect(x: .nan, y: 0.5, width: 2 / 3.0, height: 0.5)))
        XCTAssertNil(editImageCanvasCutoutImage(subject, in: CGRect(x: 0, y: 0, width: 1, height: 1e-9)))
    }
}
