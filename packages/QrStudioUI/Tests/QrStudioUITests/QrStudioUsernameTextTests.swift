import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioUsernameTextTests: QrStudioPictureTestCase {
    private let cardSize = CGSize(width: QrStudioCardMetrics.width, height: QrStudioCardMetrics.height(showsUsername: true))

    func testUsernameHostTextKeepsTheLegacyBaseline() throws {
        let label = QrStudioUsernameLabel.make(username: "telegram", cardSize: self.cardSize)
        let text = label.hostText(color: .black)
        let layout = try XCTUnwrap(text.layout)
        let baseline = try XCTUnwrap(layout.origins.first?.y)
        XCTAssertEqual(text.origin.y + baseline, label.frame.minY + label.origin.y, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(text.origin.x, label.frame.minX - 0.001)
        XCTAssertLessThanOrEqual(text.origin.x + layout.size.width, label.frame.maxX + 1.0)
        XCTAssertEqual(text.string, "@TELEGRAM")
    }

    func testUsernameHostTextIsCentredInTheCard() throws {
        let label = QrStudioUsernameLabel.make(username: "telegram", cardSize: self.cardSize)
        let text = label.hostText(color: .black)
        let layout = try XCTUnwrap(text.layout)
        XCTAssertEqual(text.origin.x + layout.size.width * 0.5, self.cardSize.width * 0.5, accuracy: 1.0)
    }
}
