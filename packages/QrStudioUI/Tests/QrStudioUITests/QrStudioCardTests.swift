import Cocoa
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
        XCTAssertEqual(qrStudioCardGradient([QrStudioColor(1.0, 1.0, 1.0), QrStudioColor(0.0, 0.0, 1.0)]).count, 2)
    }

    func testCodeOriginCentresTheCodeInTheCardWidth() {
        XCTAssertEqual(QrStudioCardMetrics.codeOrigin.x, (QrStudioCardMetrics.width - QrStudioCardMetrics.codeSide) * 0.5, accuracy: 0.001)
        XCTAssertEqual(QrStudioCardMetrics.codeOrigin.y, 50.0, accuracy: 0.001)
        XCTAssertEqual(QrStudioCodeView.size, CGSize(width: QrStudioCardMetrics.codeSide, height: QrStudioCardMetrics.codeSide))
    }

    func testUsernameLabelStaysInsideTheCardMargins() {
        let short = QrStudioUsernameLabel.make(username: "telegram", cardSize: self.cardSize)
        XCTAssertEqual(short.fontSize, 24.0, accuracy: 0.001)
        XCTAssertEqual(short.frame.minX, 20.0, accuracy: 0.001)
        XCTAssertEqual(short.frame.width, self.cardSize.width - 40.0, accuracy: 0.001)

        let long = QrStudioUsernameLabel.make(username: "averyveryverylongusernameforthecard", cardSize: self.cardSize)
        XCTAssertLessThan(long.fontSize, 24.0)
        XCTAssertGreaterThanOrEqual(long.fontSize, 12.0)
    }

    func testUsernameHostTextKeepsTheLegacyBaseline() throws {
        let label = QrStudioUsernameLabel.make(username: "telegram", cardSize: self.cardSize)
        let text = label.hostText(color: .black)
        let layout = try XCTUnwrap(text.layout)
        let baseline = try XCTUnwrap(layout.origins.first?.y)
        XCTAssertEqual(text.origin.y + baseline, label.frame.minY + label.origin.y, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(text.origin.x, label.frame.minX - 0.001)
        XCTAssertLessThanOrEqual(text.origin.x + layout.size.width, label.frame.maxX + 1.0)
        XCTAssertEqual(text.attributed.string, "@TELEGRAM")
    }

    func testUsernameHostTextIsCentredInTheCard() throws {
        let label = QrStudioUsernameLabel.make(username: "telegram", cardSize: self.cardSize)
        let text = label.hostText(color: .black)
        let layout = try XCTUnwrap(text.layout)
        XCTAssertEqual(text.origin.x + layout.size.width * 0.5, self.cardSize.width * 0.5, accuracy: 1.0)
    }

    func testExportWithoutACodeStillDrawsTheCard() throws {
        let state = QrStudioCardState(size: self.cardSize, ink: QrStudioColor(0.1, 0.2, 0.3), fillColors: nil, username: QrStudioUsernameLabel.make(username: "telegram", cardSize: self.cardSize))
        let image = try XCTUnwrap(QrStudioCardExport.image(state: state, code: QrStudioCodeView(), scale: 2.0, plane: nil))
        XCTAssertEqual(image.width, Int(ceil(self.cardSize.width * 2.0)))
        XCTAssertEqual(image.height, Int(ceil(self.cardSize.height * 2.0)))
        XCTAssertNil(QrStudioCardExport.image(state: QrStudioCardState(size: .zero, ink: QrStudioColor(0.0, 0.0, 0.0), fillColors: nil, username: nil), code: QrStudioCodeView(), scale: 2.0, plane: nil))
    }

    func testExportPlanePixelSideNeedsADrawnCode() {
        XCTAssertNil(QrStudioCodeView().exportPlanePixelSide(scale: 2.0))
    }
}
