import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioCardTests: XCTestCase {
    private let cardSize = CGSize(width: QrStudioCardMetrics.width, height: QrStudioCardMetrics.height(showsUsername: true))

    func testFillGradientDimsEveryColourAndDoublesASingleOne() {
        let single = qrStudioCardGradientColors([QrStudioColor(1.0, 0.5, 0.0)])
        XCTAssertEqual(single.count, 2)
        XCTAssertEqual(single[0].rgb, single[1].rgb)
        XCTAssertEqual(single[0].r, 0.7, accuracy: 0.001)
        XCTAssertEqual(single[0].g, 0.35, accuracy: 0.001)
        XCTAssertEqual(single[0].b, 0.0, accuracy: 0.001)

        let pair = qrStudioCardGradientColors([QrStudioColor(1.0, 1.0, 1.0), QrStudioColor(0.0, 0.0, 1.0)])
        XCTAssertEqual(pair.count, 2)
    }

    func testCodeOriginCentresTheCodeInTheCardWidth() {
        XCTAssertEqual(QrStudioCardMetrics.codeOrigin.x, (QrStudioCardMetrics.width - QrStudioCardMetrics.codeSide) * 0.5, accuracy: 0.001)
        XCTAssertEqual(QrStudioCardMetrics.codeOrigin.y, 50.0, accuracy: 0.001)
        XCTAssertEqual(QrStudioCodeView.size, CGSize(width: QrStudioCardMetrics.codeSide, height: QrStudioCardMetrics.codeSide))
    }

    func testExportPlanePixelSideNeedsADrawnCode() {
        XCTAssertNil(QrStudioCodeView().exportPlanePixelSide(scale: 2.0))
    }
}
