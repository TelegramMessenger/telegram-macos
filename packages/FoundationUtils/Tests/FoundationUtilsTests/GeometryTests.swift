import Foundation
import XCTest
import FoundationUtils

final class GeometryTests: XCTestCase {
    func testFittingAndFillingUseTheSameRoundingAsThePreview() {
        let image = CGSize(width: 8, height: 3)
        let box = CGSize(width: 5, height: 5)
        XCTAssertEqual(image.fitted(box), CGSize(width: 5, height: 2))
        XCTAssertEqual(image.aspectFitted(box), CGSize(width: 5, height: 1))
        XCTAssertEqual(image.aspectFilled(box), CGSize(width: 14, height: 5))
        XCTAssertEqual(CGSize.zero.aspectFitted(box), .zero)
    }

    func testFittingDoesNotExceedFractionalGalleryViewport() {
        let photo = CGSize(width: 1920, height: 1080)
        let viewport = CGSize(width: 800.25, height: 450.9)
        XCTAssertEqual(photo.fitted(viewport), viewport)
    }

    func testFocusUsesLocalBoundsAndRoundsHalfPointsAwayFromZero() {
        let frame = CGRect(x: 70, y: -3, width: 10, height: 8)
        let size = CGSize(width: 5, height: 11)
        XCTAssertEqual(size.bounds, CGRect(x: 0, y: 0, width: 5, height: 11))
        XCTAssertEqual(frame.focus(size), CGRect(x: 3, y: -2, width: 5, height: 11))
        XCTAssertEqual(size.centered(in: frame), size.centered(around: frame.center))
    }

    func testScalingRoundsTheOriginAndSizeIndependently() {
        let rect = CGRect(x: -1.25, y: 1.5, width: 5.25, height: 2.5)
        XCTAssertEqual(rect.apply(multiplier: CGSize(width: 2, height: 3)),
                       CGRect(x: -3, y: 5, width: 11, height: 8))
    }

    func testRectanglesWithNegativeSizesCoverTheSameArea() {
        let flipped = CGRect(origin: CGPoint(x: 14, y: 9), size: CGSize(width: -10, height: -6))
        let plain = CGRect(x: 4, y: 3, width: 10, height: 6)
        XCTAssertEqual(flipped.center, plain.center)
        XCTAssertEqual(flipped.focus(CGSize(width: 4, height: 4)), plain.focus(CGSize(width: 4, height: 4)))
        XCTAssertEqual(flipped.apply(multiplier: CGSize(width: 2, height: 3)), plain.apply(multiplier: CGSize(width: 2, height: 3)))
        XCTAssertEqual(CGSize(width: 4, height: 2).centered(in: flipped), CGRect(x: 17, y: 11, width: 4, height: 2))
    }
}
