import Foundation
import NeuralActivityMotion
import XCTest

final class ChatNeuralMaskTests: XCTestCase {
    private func values(_ coverage: [UInt8], _ width: Int, _ height: Int, _ target: CGRect, _ canvas: (width: Int, height: Int)) -> [Int]? {
        ChatNeuralMask(coverage: coverage, width: width, height: height, in: target, canvas: canvas).map { mask in
            (0 ..< canvas.height).flatMap { y in (0 ..< canvas.width).map { Int((mask.sample(Float($0) + 0.5, Float(y) + 0.5) * 255).rounded()) } }
        }
    }

    func testKeepsPixelsAtTheirPlace() {
        XCTAssertEqual(values([10, 20, 30, 40], 2, 2, CGRect(x: 1, y: 0, width: 2, height: 2), (3, 2)), [0, 10, 20, 0, 30, 40])
    }

    func testAveragesWhenShrinkingAndSplitsBetweenPixels() {
        XCTAssertEqual(values([0, 100, 200, 100], 2, 2, CGRect(x: 0, y: 0, width: 1, height: 1), (1, 1)), [100])
        XCTAssertEqual(values([200], 1, 1, CGRect(x: 0.5, y: 0, width: 1, height: 1), (2, 1)), [100, 100])
    }

    func testCutsTheTargetAtTheCanvas() {
        XCTAssertEqual(values([10, 20, 30, 40], 2, 2, CGRect(x: -1, y: -1, width: 2, height: 2), (1, 1)), [40])
        XCTAssertEqual(values([255], 1, 1, CGRect(x: 40, y: 40, width: 1, height: 1), (2, 1)), [0, 0])
        XCTAssertNil(values([255], 1, 1, CGRect(x: 0, y: 0, width: 0, height: 1), (2, 1)))
        XCTAssertNil(values([255], 2, 1, CGRect(x: 0, y: 0, width: 1, height: 1), (2, 1)))
    }
}
