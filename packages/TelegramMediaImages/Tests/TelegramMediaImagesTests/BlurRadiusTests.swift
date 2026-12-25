import LoomUI
import XCTest
@testable import TelegramMediaImages

final class BlurRadiusTests: XCTestCase {
    func testZeroRadiusReturnsTheSourceImage() throws {
        let image = try XCTUnwrap(LoomPictureDrawing(size: CGSize(width: 5, height: 5), space: deviceColorSpace).image())
        XCTAssertTrue(blurredImage(image, radius: 0) === image)
        XCTAssertTrue(blurredImage(image, radius: 3, iterations: 0) === image)
        XCTAssertNil(blurredImage(image, radius: .nan))
        XCTAssertNil(blurredImage(image, radius: 3, iterations: -1))
    }
}
