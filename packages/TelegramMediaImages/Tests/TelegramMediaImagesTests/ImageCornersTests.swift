import LoomUI
import XCTest
@testable import TelegramMediaImages

final class ImageCornersTests: XCTestCase {
    func testARoundCornerReachesTheEdgeAtEveryScale() throws {
        let size = CGSize(width: 40, height: 40), arguments = TransformImageArguments(corners: LoomImageOptions(radius: 11), imageSize: size, boundingSize: size)
        for scale in [1, 1.25, 1.5, 1.75, 2] as [CGFloat] {
            let image = try XCTUnwrap(arguments.picture(scale: scale) { $0.fill($0.bounds, .black) }?.makeImage()), bytes = try XCTUnwrap(image.bytes)
            let rows = (0 ..< image.height).map { y in (0 ..< image.width).map { bytes[y * image.bytesPerRow + $0 * 4 + 3] } }
            XCTAssertEqual([rows[0][0], rows[0].last, rows.last?[0], rows.last?.last], [0, 0, 0, 0], "\(scale)")
            XCTAssert(zip(rows.joined(), rows.joined().reversed()).allSatisfy { abs(Int($0) - Int($1)) <= 2 }, "\(scale)")
        }
    }
}
