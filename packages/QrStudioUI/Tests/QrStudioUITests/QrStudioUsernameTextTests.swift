import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioUsernameTextTests: QrStudioPictureTestCase {
    private let cardSize = CGSize(width: QrStudioCardMetrics.width, height: QrStudioCardMetrics.height(showsUsername: true))

    func testUsernamePlacementKeepsTheLegacyBaselineAndBounds() throws {
        let plan = QrStudioCardState.usernamePlacement("telegram", cardSize: self.cardSize)
        let x = try XCTUnwrap(plan["x"]?.asDouble)
        let sign = try XCTUnwrap(plan["sign"]?.asDouble)
        let body = try XCTUnwrap(plan["body"]?.asDouble)
        let width = try XCTUnwrap(plan["width"]?.asDouble)
        let signTop = try XCTUnwrap(plan["signTop"]?.asDouble)
        let top = try XCTUnwrap(plan["top"]?.asDouble)
        XCTAssertEqual(plan["text"]?.asString, "TELEGRAM")
        XCTAssertEqual(plan["size"]?.asDouble, 24)
        XCTAssertLessThan(abs(signTop - top), 1.0)
        XCTAssertGreaterThanOrEqual(x, 20.0 - 0.001)
        XCTAssertLessThanOrEqual(x + sign + body, 20.0 + width + 2.0)
    }

    func testUsernamePlacementIsCentredInTheCard() throws {
        let plan = QrStudioCardState.usernamePlacement("telegram", cardSize: self.cardSize)
        let x = try XCTUnwrap(plan["x"]?.asDouble)
        let sign = try XCTUnwrap(plan["sign"]?.asDouble)
        let body = try XCTUnwrap(plan["body"]?.asDouble)
        XCTAssertEqual(x + (sign + body) * 0.5, Double(self.cardSize.width) * 0.5, accuracy: 1.5)
    }
}
