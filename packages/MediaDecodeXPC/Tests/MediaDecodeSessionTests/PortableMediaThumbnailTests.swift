#if !os(macOS)
import Foundation
import MediaDecodeValidation
import XCTest
@testable import MediaDecodeServer
@testable import MediaDecodeXPC

final class PortableMediaThumbnailTests: XCTestCase {
    private var seed: UInt64 = 0x2545F4914F6CDD1D

    private func random(_ bound: Int) -> Int {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        return Int((seed >> 24) % UInt64(bound))
    }

    private func info(_ width: Int, _ height: Int, aspect: Double, matrix: [Double]) -> MediaDecodeInfo? {
        let words = [Int64(width), Int64(height), 0, 0, 1000, 1000]
        let numbers = [0, aspect] + matrix + [0, 0]
        return MediaDecodeInfo(wire: MediaDecodeWire.encode(words + numbers.map(MediaDecodeWire.word) + [1, MediaDecodeWire.word(30)]))
    }

    private func formula(_ source: MediaPlaneBuffer, _ info: MediaDecodeInfo, maximum: CGSize) -> (size: CGSize, output: CGSize, planes: [UInt8])? {
        guard let matrix = info.displayMatrix else { return nil }
        let aspectWidth = Double(info.width) * info.sampleAspectRatio
        let a = matrix.a * aspectWidth, b = matrix.b * aspectWidth
        let c = matrix.c * Double(info.height), d = matrix.d * Double(info.height)
        let left = min(0, a) + min(0, c), top = min(0, b) + min(0, d), determinant = a * d - b * c
        guard determinant != 0, let size = MediaDecodeFirstFrame.validatedSourceSize(CGSize(width: abs(a) + abs(c), height: abs(b) + abs(d))),
              let output = MediaDecodeFramePlan.fit(size, within: maximum)?.size else { return nil }
        let outputWidth = Int(output.width), outputHeight = Int(output.height)
        var result: [UInt8] = [], offset = 0
        for plane in 0 ..< (source.format == .videoRangeAlpha ? 3 : 2) {
            func halved(_ value: Int) -> Int { plane == 1 ? (value + 1) / 2 : value }
            let width = halved(source.width), height = halved(source.height), columns = halved(outputWidth), rows = halved(outputHeight), element = plane == 1 ? 2 : 1
            let grid = max(1, Int((Double(width * height) / Double(columns * rows)).squareRoot().rounded()))
            for row in 0 ..< rows {
                for column in 0 ..< columns {
                    var sums = [0, 0], count = 0
                    for sample in 0 ..< grid * grid {
                        let across = (Double(column) + (Double(sample % grid) + 0.5) / Double(grid)) * Double(size.width) / Double(columns)
                        let down = (Double(row) + (Double(sample / grid) + 0.5) / Double(grid)) * Double(size.height) / Double(rows)
                        let x = left + across, y = top + down
                        let u = (d * x - c * y) / determinant, v = (a * y - b * x) / determinant
                        guard (0 ..< 1).contains(u), (0 ..< 1).contains(v) else { continue }
                        let line = min(height - 1, Int(v * Double(height))), place = min(width - 1, Int(u * Double(width)))
                        let from = offset + (line * width + place) * element
                        for index in 0 ..< element { sums[index] += Int(source.bytes[from + index]) }
                        count += 1
                    }
                    for index in 0 ..< element { result.append(count == 0 ? (plane == 1 ? 128 : 0) : UInt8((sums[index] + count / 2) / count)) }
                }
            }
            offset += width * height * element
        }
        return (size, output, result)
    }

    private func check(_ format: MediaPlaneBuffer.Format, _ width: Int, _ height: Int, shown: (Int, Int), aspect: Double, matrix: [Double], maximum: CGSize, line: UInt = #line) throws {
        let count = MediaPlaneBuffer.byteCount(format, width: width, height: height)
        let source = try XCTUnwrap(MediaPlaneBuffer(format: format, width: width, height: height, bytes: (0 ..< count).map { _ in UInt8(random(256)) }), line: line)
        source.color.matrix = Int64(random(4))
        let details = try XCTUnwrap(info(shown.0, shown.1, aspect: aspect, matrix: matrix), line: line)
        let answer = source.thumbnail(details, maximum: maximum)
        let text = "\(format) \(width)x\(height) shown \(shown) aspect \(aspect) matrix \(matrix) within \(maximum)"
        guard let expected = formula(source, details, maximum: maximum) else { return XCTAssertNil(answer, text, line: line) }
        let planes = try XCTUnwrap(MediaPlaneBuffer(format: format, width: Int(expected.output.width), height: Int(expected.output.height), bytes: expected.planes), line: line)
        planes.color = source.color
        XCTAssertEqual(answer?.surface?.bytes, planes.bgra(), text, line: line)
        let words = [0, MediaDecodeWire.word(Double(expected.size.width)), MediaDecodeWire.word(Double(expected.size.height))]
        XCTAssertEqual(answer?.reply.data, MediaDecodeReply(.picture, values: words).data, text, line: line)
    }

    private let straightAndTurned: [[Double]] = [
        [1, 0, 0, 1], [0, 1, -1, 0], [-1, 0, 0, -1], [0, -1, 1, 0],
        [-1, 0, 0, 1], [1, 0, 0, -1], [0, 1, 1, 0], [0, -1, -1, 0],
        [0.5, 0, 0, 2], [0, -3, 0.25, 0], [-32768, 0, 0, 0.000001], [0, 0.000001, -32768, 0]
    ]
    private let slanted: [[Double]] = [[0.7071067811865476, 0.7071067811865476, -0.7071067811865476, 0.7071067811865476], [1, 0.25, 0, 1], [1, 0, -0.5, 1], [0, 1, -1, 0.0001]]

    func testEveryByteFollowsTheFormulaForAllTurnsMirrorsAndShapes() throws {
        let formats = [MediaPlaneBuffer.Format.videoRange, .fullRange, .videoRangeAlpha]
        let aspects = [1, 4.0 / 3, 0.5, 64.0 / 45, 8.0 / 9, 2.39, 0.01, 100]
        for matrix in straightAndTurned + slanted {
            for _ in 0 ..< 300 {
                let width = 1 + random(48), height = 1 + random(48)
                let shown = random(3) == 0 ? (1 + random(48), 1 + random(48)) : (width, height)
                let aspect = random(2) == 0 ? aspects[random(aspects.count)] : Double(1 + random(4000)) / 1000
                let maximum = CGSize(width: 1 + random(40), height: 1 + random(40))
                try check(formats[random(3)], width, height, shown: shown, aspect: aspect, matrix: matrix, maximum: maximum)
            }
        }
    }

    func testFilmSizesKeepTheirBytes() throws {
        for matrix in straightAndTurned.prefix(4) {
            try check(.videoRange, 641, 359, shown: (641, 359), aspect: 1, matrix: matrix, maximum: CGSize(width: 90, height: 90))
            try check(.videoRangeAlpha, 320, 240, shown: (320, 240), aspect: 4.0 / 3, matrix: matrix, maximum: CGSize(width: 100, height: 60))
        }
    }
}
#endif
