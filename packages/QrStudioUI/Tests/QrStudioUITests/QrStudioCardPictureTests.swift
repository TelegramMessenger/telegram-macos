import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioCardPictureTests: QrStudioPictureTestCase {
    private let cardSize = CGSize(width: QrStudioCardMetrics.width, height: QrStudioCardMetrics.height(showsUsername: true))

    func testCardExportPrintsInkFillAndUsername() throws {
        let code = QrStudioCode(matrix: try XCTUnwrap(qrCodeMatrix(string: "https://t.me/telegram", ecl: "Q")))
        XCTAssertGreaterThan(code.logoDiameter, 20)
        let label = QrStudioUsernameLabel.make(username: "telegram", cardSize: self.cardSize)
        for (fill, expected) in [(nil, [26, 51, 77]), ([QrStudioColor(1.0, 0.5, 0.0)], [179, 89, 0])] as [([QrStudioColor]?, [Int])] {
            let state = QrStudioCardState(size: self.cardSize, ink: QrStudioColor(0.1, 0.2, 0.3), fillColors: fill, username: label)
            let image = try XCTUnwrap(qrStudioCardImage(state: state, code: code, plane: nil, scale: 2.0))
            XCTAssertEqual([image.width, image.height], [600, 638])
            let data = try XCTUnwrap(image.qrStudioTestBytes)
            func pixel(_ x: Int, _ y: Int) -> [Int] { (0 ..< 3).map { Int(data[y * image.bytesPerRow + x * 4 + 2 - $0]) } }
            XCTAssertEqual(data[3], 0)
            XCTAssertEqual(pixel(60, 300), [255, 255, 255])
            for (x, y) in [(300, 300), (150, 102)] { for (value, wanted) in zip(pixel(x, y), expected) { XCTAssertLessThanOrEqual(abs(value - wanted), 2) } }
            XCTAssertTrue((538 ..< 600).contains { y in (200 ..< 400).contains { x in zip(pixel(x, y), expected).allSatisfy { abs($0 - $1) <= 2 } } })
            XCTAssertNotNil(qrStudioCardImage(state: state, code: nil, plane: nil, scale: 1.0))
        }
        XCTAssertNil(qrStudioCardImage(state: QrStudioCardState(size: .zero, ink: QrStudioColor(0.0, 0.0, 0.0), fillColors: nil, username: nil), code: code, plane: nil, scale: 2.0))
    }

    func testLargestCodePrintsEveryModule() throws {
        let matrix = try XCTUnwrap(qrCodeMatrix(string: String(repeating: "a", count: 1663), ecl: "Q"))
        XCTAssertEqual(matrix.size, 177)
        let state = QrStudioCardState(size: self.cardSize, ink: QrStudioColor(0.0, 0.0, 0.0), fillColors: nil, username: nil)
        let image = try XCTUnwrap(qrStudioCardImage(state: state, code: QrStudioCode(matrix: matrix), plane: nil, scale: 4.425))
        let data = try XCTUnwrap(image.qrStudioTestBytes)
        for (x, y) in (0 ..< 177 * 177).map({ ($0 % 177, $0 / 177) }) where hypot(Double(x) - 88.0, Double(y) - 88.0) > 25.0 {
            if [0, 6, 170, 176].contains(x), [0, 6, 170, 176].contains(y) { continue }
            let value = data[(223 + y * 5) * image.bytesPerRow + (223 + x * 5) * 4]
            XCTAssertEqual(value < 128, matrix[x, y], "\(x) \(y)")
        }
    }
}
