import Foundation
import XCTest
@testable import PlatformServices

final class MediaFramePixelsTests: XCTestCase {
    func testTurnedFramesMoveEveryPixel() throws {
        var random = RandomBytes()
        let turns: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(-1, 0, 0, -1), (-1, 0, 0, 1), (1, 0, 0, -1), (0, 1, 1, 0), (0, 1, -1, 0), (0, -1, 1, 0), (0, -1, -1, 0)]
        for (width, height) in [(2, 2), (70, 34), (34, 70)] {
            let planes = (0 ..< width * height * 3 / 2).map { _ in random.next() }
            let frame = try XCTUnwrap(PlatformVideoFrame(width: width, height: height, planes: planes))
            for (a, b, c, d) in turns {
                let turned = try XCTUnwrap(frame.turned(by: AffineTransform(m11: a, m12: b, m21: c, m22: d, tX: 0, tY: 0)))
                XCTAssertEqual(turned.width, a == 0 ? height : width)
                XCTAssertEqual(turned.height, a == 0 ? width : height)
                var expected = [UInt8]()
                for (start, row, rows) in [(0, width, height), (width * height, width / 2, height / 2), (width * height * 5 / 4, width / 2, height / 2)] {
                    for y in 0 ..< (a == 0 ? row : rows) {
                        for x in 0 ..< (a == 0 ? rows : row) {
                            let along = a + c > 0 ? x : (a == 0 ? rows : row) - 1 - x, over = b + d > 0 ? y : (a == 0 ? row : rows) - 1 - y
                            expected.append(planes[start + (a == 0 ? along * row + over : over * row + along)])
                        }
                    }
                }
                XCTAssertEqual(turned.planes, expected, "\(width) x \(height), \((a, b, c, d))")
            }
        }
    }
}

private struct RandomBytes {
    private var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    mutating func next() -> UInt8 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return UInt8(truncatingIfNeeded: state >> 32)
    }
}
