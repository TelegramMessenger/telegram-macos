import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioCardTests: XCTestCase {
    func testCodeOriginCentresTheCodeInTheCardWidth() {
        XCTAssertEqual(QrStudioCardMetrics.codeOrigin.x, (QrStudioCardMetrics.width - QrStudioCardMetrics.codeSide) * 0.5, accuracy: 0.001)
        XCTAssertEqual(QrStudioCardMetrics.codeOrigin.y, 50.0, accuracy: 0.001)
        XCTAssertEqual(QrStudioCodeView.size, CGSize(width: QrStudioCardMetrics.codeSide, height: QrStudioCardMetrics.codeSide))
    }

    func testExportPlanePixelSideNeedsADrawnCode() {
        XCTAssertNil(QrStudioCodeView().exportPlanePixelSide(scale: 2.0))
    }
}
