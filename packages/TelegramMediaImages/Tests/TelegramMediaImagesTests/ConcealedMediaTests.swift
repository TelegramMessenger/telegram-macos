import LoomApp
import LoomUI
import XCTest
@testable import TelegramMediaImages

final class ConcealedMediaTests: XCTestCase {
    func testACoveredPictureIsBlurredToTwentyThenToAHundredAndKeepsNoSharpEdge() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 200, height: 100))
        for x in 0 ..< 200 { drawing.fill(CGRect(x: x, y: 0, width: 1, height: 100), x % 2 == 0 ? .white : .black, blend: .copy) }
        let sharp = try XCTUnwrap(drawing.image())
        let small = try XCTUnwrap(blurredMediaImage(sharp, size: CGSize(width: 40, height: 20), strong: false))
        let expected = try XCTUnwrap(blurredMediaImage(small, size: CGSize(width: 100, height: 50), strong: false))
        let concealed = try XCTUnwrap(concealedMediaImage(sharp))
        XCTAssertEqual(concealed.bytes, expected.bytes)
        let size = CGSize(width: 200, height: 100), arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
        let shown = try XCTUnwrap(drawConcealedMedia(concealed, size: size, arguments: arguments, scale: 1)?.makeImage())
        let row = try XCTUnwrap(shown.bytes).prefix(shown.width * 4).enumerated().filter { $0.offset % 4 == 0 }.map { Int($0.element) }
        XCTAssertLessThan(zip(row, row.dropFirst()).map { abs($0 - $1) }.max() ?? 255, 24)
    }
}
