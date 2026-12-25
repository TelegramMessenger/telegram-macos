import FastBlur
import XCTest

final class FastBlurTests: XCTestCase {
    private let sizes = [(1, 1), (3, 9), (7, 8), (8, 8), (9, 20), (16, 16), (40, 15), (150, 97)]

    func testFastBlursAreTentFilters() {
        for (width, height) in sizes {
            let stride = width * 4 + 12, source = noise(stride * height)
            var fast = source, more = source
            telegramFastBlur(Int32(width), Int32(height), Int32(stride), &fast)
            telegramFastBlurMore(Int32(width), Int32(height), Int32(stride), &more)
            XCTAssertEqual(fast, tent(source, width, height, stride, radius: 3), "\(width)x\(height)")
            XCTAssertEqual(more, tent(source, width, height, stride, radius: 7), "\(width)x\(height)")
        }
    }

    func testStickerBlurAveragesNineNeighbours() {
        for (width, height) in sizes {
            let stride = width * 4 + 12, source = noise(stride * height)
            var blurred = source, expected = source
            stickerThumbnailAlphaBlur(Int32(width), Int32(height), Int32(stride), &blurred)
            for y in 0..<height {
                for x in 0..<width * 4 {
                    var sum = 4
                    for dy in -1...1 {
                        for dx in -1...1 {
                            let row = clamp(y + dy, height), column = clamp(x / 4 + dx, width)
                            sum += Int(source[row * stride + column * 4 + x % 4])
                        }
                    }
                    expected[y * stride + x] = UInt8(sum / 9)
                }
            }
            XCTAssertEqual(blurred, expected, "\(width)x\(height)")
        }
    }

    private func tent(_ source: [UInt8], _ width: Int, _ height: Int, _ stride: Int, radius: Int) -> [UInt8] {
        guard radius * 2 + 1 < min(width, height) else { return source }
        var result = source
        for (dx, dy) in [(1, 0), (0, 1)] {
            let input = result
            for y in 0..<height {
                for x in 0..<width {
                    for channel in 0..<3 {
                        var sum = 0
                        for i in -radius...radius {
                            let row = clamp(y + dy * i, height), column = clamp(x + dx * i, width)
                            sum += (radius + 1 - abs(i)) * Int(input[row * stride + column * 4 + channel])
                        }
                        result[y * stride + x * 4 + channel] = UInt8(sum / ((radius + 1) * (radius + 1)))
                    }
                }
            }
        }
        return result
    }

    private func clamp(_ value: Int, _ count: Int) -> Int { min(max(value, 0), count - 1) }

    private func noise(_ count: Int) -> [UInt8] {
        var state: UInt32 = 7
        return (0..<count).map { _ in
            state = state &* 1664525 &+ 1013904223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
    }
}
