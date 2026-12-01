import XCTest
import CoreVideo
import CoreMedia
import CoreImage
@testable import MediaDecodeXPC
@testable import MediaImages

final class ImagesTests: XCTestCase {
    func input() -> CIImage {
        CIImage(color: CIColor(red: 1, green: 0, blue: 0, alpha: 1)).cropped(to: CGRect(x: 0, y: 0, width: 20, height: 10))
    }

    func testThumbnailMaximumDoesNotUpscaleSmallInput() throws {
        let image = try XCTUnwrap(isolatedMediaPreparedImage(input(), rotation: 0, aspect: 1, maximumSize: CGSize(width: 800, height: 800)))
        XCTAssertEqual(image.extent.width, 20, accuracy: 0.001)
        XCTAssertEqual(image.extent.height, 10, accuracy: 0.001)
    }

    func testRotationAndPixelAspectAreAppliedBeforeBounding() throws {
        let image = try XCTUnwrap(isolatedMediaPreparedImage(input(), rotation: .pi / 2, aspect: 2, maximumSize: CGSize(width: 10, height: 10)))
        XCTAssertEqual(image.extent.height, 10, accuracy: 0.001)
        XCTAssertEqual(image.extent.width, 3, accuracy: 0.001)
    }

    func testInvalidTargetDoesNotCreateAnImage() {
        XCTAssertNil(isolatedMediaPreparedImage(input(), rotation: 0, aspect: 1, maximumSize: .zero))
    }

    func testStickerRenderingCanExplicitlyUpscale() throws {
        let image = try XCTUnwrap(isolatedMediaPreparedImage(input(), rotation: 0, aspect: 1, maximumSize: CGSize(width: 40, height: 40), allowUpscaling: true))
        XCTAssertEqual(image.extent.width, 40, accuracy: 0.001)
        XCTAssertEqual(image.extent.height, 20, accuracy: 0.001)
    }
}
