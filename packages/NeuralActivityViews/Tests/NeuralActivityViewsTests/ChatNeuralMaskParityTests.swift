#if canImport(CoreGraphics)
import LoomCore
import LoomUI
import NeuralActivityMotion
import XCTest
@testable import NeuralActivityViews

final class ChatNeuralMaskParityTests: XCTestCase {
    func testPortableMaskMatchesTheMacRaster() throws {
        let side = 12
        let coverage = (0 ..< side * side).map { index in UInt8((index % side) * 20 + (index / side) * 2) }
        let glyph = try XCTUnwrap(LoomBitmap.image(coverage.flatMap { [$0, $0, $0, $0] }, width: side, height: side, bytesPerRow: side * 4, space: ChatNeuralBitmap.sRGB))
        let mac = try XCTUnwrap(ChatNeuralBitmap.mask(glyph, rect: CGRect(x: 2, y: 5, width: 6, height: 6), pixelSize: CGSize(width: 24, height: 28), scale: 2))
        let portable = try XCTUnwrap(ChatNeuralMask(coverage: coverage, width: side, height: side, in: CGRect(x: 4, y: 10, width: 12, height: 12), canvas: (24, 28)))
        for y in 0 ..< 28 {
            for x in 0 ..< 24 {
                XCTAssertEqual(mac.sample(Float(x) + 0.5, Float(y) + 0.5), portable.sample(Float(x) + 0.5, Float(y) + 0.5), accuracy: 2 / 255, "\(x) \(y)")
            }
        }
    }
}
#endif
