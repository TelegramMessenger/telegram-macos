import Foundation
import XCTest
@testable import PlatformServices

final class MediaFramePixelsTests: XCTestCase {
    private let looks = [PlatformVideoFrame.Matrix.bt601, .bt709].flatMap { matrix in
        [false, true].map { PlatformVideoFrame.Look(matrix: matrix, isFullRange: $0) }
    }
    private let sizes = [(1, 1), (1, 7), (6, 1), (2, 2), (5, 4), (33, 35), (64, 48)]

    func testPicturesOfFramesFollowTheFormula() throws {
        var random = RandomBytes()
        for look in looks {
            for (width, height) in sizes {
                let planes = (0 ..< PlatformVideoFrame.bytes(width: width, height: height)).map { _ in random.next() }
                try check(try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: look, planes: planes)))
            }
            let lights: [UInt8] = [0, 16, 235, 255], side = 512, chroma = 0 ..< 65_536
            var planes = [UInt8]()
            for place in 0 ..< side * side {
                let column = place % 2, row = place / side % 2
                planes.append(lights[column + row * 2])
            }
            for pair in chroma { planes.append(UInt8(pair & 255)) }
            for pair in chroma { planes.append(UInt8(pair >> 8)) }
            try check(try XCTUnwrap(PlatformVideoFrame(width: side, height: side, look: look, planes: planes)))
        }
    }

    func testFramesOfPicturesFollowTheFormula() throws {
        var random = RandomBytes()
        for look in looks {
            for (width, height) in sizes + [(256, 256)] {
                let bytes = (0 ..< width * height * 4).map { _ in random.next() }
                let image = try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes))))
                let frame = try XCTUnwrap(PlatformVideoFrame(image, look: look))
                XCTAssertEqual(frame.planes, planes(of: bytes, width, height, look), "\(width) x \(height)")
            }
        }
    }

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

    private func weights(_ look: PlatformVideoFrame.Look) -> (red: Double, green: Double, blue: Double, luma: Double, chroma: Double, base: Int) {
        let (red, blue) = look.matrix == .bt709 ? (0.2126, 0.0722) : (0.299, 0.114)
        return look.isFullRange ? (red, 1 - red - blue, blue, 1, 1, 0) : (red, 1 - red - blue, blue, 219.0 / 255, 224.0 / 255, 16)
    }

    private func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }

    private func check(_ frame: PlatformVideoFrame) throws {
        let w = weights(frame.look), row = (frame.width + 1) / 2, u = frame.width * frame.height, v = u + row * ((frame.height + 1) / 2)
        let gain = fixed(1 / w.luma), red = fixed(2 * (1 - w.red) / w.chroma), blue = fixed(2 * (1 - w.blue) / w.chroma)
        let greenRed = fixed(2 * (1 - w.red) * w.red / w.green / w.chroma), greenBlue = fixed(2 * (1 - w.blue) * w.blue / w.green / w.chroma)
        var expected = [UInt8]()
        for y in 0 ..< frame.height {
            for x in 0 ..< frame.width {
                let place = y / 2 * row + x / 2, luma = (Int(frame.planes[y * frame.width + x]) - w.base) * gain
                let cb = Int(frame.planes[u + place]) - 128, cr = Int(frame.planes[v + place]) - 128
                for value in [luma + cr * red, luma - cr * greenRed - cb * greenBlue, luma + cb * blue] {
                    expected.append(UInt8(min(255, max(0, (value + 32768) >> 16))))
                }
                expected.append(255)
            }
        }
        let pixels = try XCTUnwrap(frame.image?.pixels)
        XCTAssertEqual([UInt8](pixels.premultipliedRGBA), expected, "\(frame.width) x \(frame.height), \(frame.look)")
    }

    private func planes(of bytes: [UInt8], _ width: Int, _ height: Int, _ look: PlatformVideoFrame.Look) -> [UInt8] {
        let w = weights(look), scales = [w.red, w.green, w.blue]
        let luma = stride(from: 0, to: bytes.count, by: 4).map { start -> UInt8 in
            let sum = (0 ..< 3).reduce(0) { $0 + Int(bytes[start + $1]) * fixed(scales[$1] * w.luma) }
            return UInt8(min(255, w.base + (sum + 32768) >> 16))
        }
        func chroma(_ channel: Int) -> [UInt8] {
            let scale = fixed(w.chroma / 2 / (1 - scales[channel]))
            var result = [UInt8]()
            for y in stride(from: 0, to: height, by: 2) {
                for x in stride(from: 0, to: width, by: 2) {
                    var sums = [0, 0, 0]
                    for place in [y * width + x, y * width + min(x + 1, width - 1), min(y + 1, height - 1) * width + x, min(y + 1, height - 1) * width + min(x + 1, width - 1)] {
                        for index in 0 ..< 3 { sums[index] += Int(bytes[place * 4 + index]) }
                    }
                    let gray = (0 ..< 3).reduce(0) { $0 + sums[$1] * fixed(scales[$1]) }
                    let difference = Double(sums[channel] << 16 - gray) * Double(scale) / 17_179_869_184
                    result.append(UInt8(min(255, max(0, 128 + Int(difference.rounded())))))
                }
            }
            return result
        }
        return luma + chroma(2) + chroma(0)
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
