import Foundation
import XCTest
import MediaDecodeValidation

final class MediaPlaneBufferTests: XCTestCase {
    private var seed: UInt64 = 0x9E3779B97F4A7C15

    private func random(_ bound: Int) -> Int {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        return Int((seed >> 24) % UInt64(bound))
    }

    private func bytes(_ count: Int) -> [UInt8] {
        let edges: [UInt8] = [0, 1, 15, 16, 17, 127, 128, 129, 235, 240, 254, 255]
        return (0 ..< count).map { _ in random(4) == 0 ? edges[random(edges.count)] : UInt8(random(256)) }
    }

    private func formula(_ buffer: MediaPlaneBuffer, premultiplied: Bool) -> [UInt8] {
        let width = buffer.width, height = buffer.height, matrix = buffer.color.matrix, bytes = buffer.bytes
        let chromaStart = width * height, chromaStride = (width + 1) / 2 * 2
        let alphaStart = chromaStart + chromaStride * ((height + 1) / 2)
        let red = matrix == 2 ? 1.5748 : matrix == 3 ? 1.4746 : 1.402
        let blue = matrix == 2 ? 1.8556 : matrix == 3 ? 1.8814 : 1.772
        let weights = matrix == 2 ? (0.2126, 0.0722) : matrix == 3 ? (0.2627, 0.0593) : (0.299, 0.114)
        let green = 1 - weights.0 - weights.1
        let gain = buffer.format == .fullRange ? (luma: 1.0, chroma: 1.0, base: 0.0) : (luma: 255.0 / 219, chroma: 255.0 / 224, base: 16.0)
        func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }
        let scale = fixed(gain.luma), base = Int(gain.base)
        let redFactor = fixed(red * gain.chroma), blueFactor = fixed(blue * gain.chroma)
        let greenRed = fixed(red * weights.0 / green * gain.chroma), greenBlue = fixed(blue * weights.1 / green * gain.chroma)
        func byte(_ value: Int) -> Int { min(255, max(0, (value + 32768) >> 16)) }
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let luma = (Int(bytes[y * width + x]) - base) * scale, chroma = chromaStart + y / 2 * chromaStride + x / 2 * 2
                let cb = Int(bytes[chroma]) - 128, cr = Int(bytes[chroma + 1]) - 128, target = (y * width + x) * 4
                var pixel = [byte(luma + cb * blueFactor), byte(luma - cb * greenBlue - cr * greenRed), byte(luma + cr * redFactor)]
                if buffer.format == .videoRangeAlpha {
                    let alpha = Int(bytes[alphaStart + y * width + x])
                    result[target + 3] = UInt8(alpha)
                    pixel = pixel.map { value in
                        if premultiplied { return (value * alpha + 127) / 255 }
                        return alpha == 0 ? 0 : min(255, (value * 255 + alpha / 2) / alpha)
                    }
                }
                for part in 0 ..< 3 { result[target + part] = UInt8(pixel[part]) }
            }
        }
        return result
    }

    private func check(_ format: MediaPlaneBuffer.Format, _ width: Int, _ height: Int, matrix: Int64, line: UInt = #line) throws {
        let count = MediaPlaneBuffer.byteCount(format, width: width, height: height)
        let buffer = try XCTUnwrap(MediaPlaneBuffer(format: format, width: width, height: height, bytes: bytes(count)), line: line)
        buffer.color.matrix = matrix
        for premultiplied in [true, false] {
            let converted = buffer.bgra(premultiplied: premultiplied)
            XCTAssertEqual(converted, formula(buffer, premultiplied: premultiplied), "\(format) \(width)x\(height) matrix \(matrix) premultiplied \(premultiplied)", line: line)
        }
    }

    func testEveryByteOfEveryPictureFollowsTheFormula() throws {
        var sizes = [(1, 1), (1, 2), (2, 1), (2, 2), (1, 7), (7, 1), (3, 3), (4, 5), (5, 4), (16, 9), (33, 17), (641, 3), (3, 359)]
        for _ in 0 ..< 200 { sizes.append((1 + random(40), 1 + random(40))) }
        for (width, height) in sizes {
            for format in [MediaPlaneBuffer.Format.videoRange, .fullRange, .videoRangeAlpha] {
                try check(format, width, height, matrix: Int64(random(4)))
            }
        }
        for matrix in 0 ... 3 {
            for format in [MediaPlaneBuffer.Format.videoRange, .fullRange, .videoRangeAlpha] { try check(format, 257, 129, matrix: Int64(matrix)) }
        }
    }

    func testEveryAlphaMeetsEveryColor() throws {
        let width = 512, height = 256
        let luma = (0 ..< width * height).map { UInt8($0 % width / 2) }
        let chroma = [UInt8](repeating: 128, count: width * height / 2)
        let alpha = (0 ..< width * height).map { UInt8($0 / width) }
        let buffer = try XCTUnwrap(MediaPlaneBuffer(format: .videoRangeAlpha, width: width, height: height, bytes: luma + chroma + alpha))
        for premultiplied in [true, false] { XCTAssertEqual(buffer.bgra(premultiplied: premultiplied), formula(buffer, premultiplied: premultiplied)) }
    }

    func testReadyPixelsAreKeptAndWrongSizesAreRefused() throws {
        let pixels = bytes(3 * 2 * 4)
        XCTAssertEqual(try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 3, height: 2, bytes: pixels)).bgra(), pixels)
        for format in [MediaPlaneBuffer.Format.bgra, .videoRange, .fullRange, .videoRangeAlpha] {
            let count = MediaPlaneBuffer.byteCount(format, width: 3, height: 5)
            for wrong in [0, count - 1, count + 1] {
                XCTAssertNil(MediaPlaneBuffer(format: format, width: 3, height: 5, bytes: bytes(wrong)))
            }
            XCTAssertNil(MediaPlaneBuffer(format: format, width: 0, height: 5, bytes: []))
            XCTAssertNil(MediaPlaneBuffer(format: format, width: 3, height: 0, bytes: []))
        }
    }
}
