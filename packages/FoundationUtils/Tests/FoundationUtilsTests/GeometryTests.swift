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
}
