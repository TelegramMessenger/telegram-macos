@testable import MediaDecodeValidation
import XCTest

final class MediaWideColorTests: XCTestCase {
    private func buffer(_ format: MediaPlaneBuffer.Format, _ width: Int, _ height: Int, _ bytes: [UInt8], _ primaries: Int64, _ transfer: Int64, matrix: Int64 = 3) throws -> MediaPlaneBuffer {
        let buffer = try XCTUnwrap(MediaPlaneBuffer(format: format, width: width, height: height, bytes: bytes))
        buffer.color = MediaPlaneBuffer.Color(matrix: matrix, primaries: primaries, transfer: transfer)
        return buffer
    }

    private func noise(_ format: MediaPlaneBuffer.Format, _ width: Int, _ height: Int) -> [UInt8] {
        (0 ..< MediaPlaneBuffer.byteCount(format, width: width, height: height)).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) }
    }

    func testKnownColorsLookLikeOnTheMacScreen() throws {
        let films: [(transfer: Int64, limit: Int, patches: [[Int]])] = [
            (1, 1, [[38, 128, 128, 26, 26, 26], [104, 128, 128, 102, 102, 102], [169, 128, 128, 178, 178, 178], [235, 128, 128, 255, 255, 255], [67, 112, 184, 192, 0, 13], [119, 96, 87, 0, 161, 16], [63, 186, 118, 0, 49, 188], [144, 112, 146, 201, 135, 110], [177, 76, 138, 217, 190, 36], [100, 154, 153, 163, 62, 159]]),
            (3, 16, [[30, 128, 128, 9, 9, 9], [73, 128, 128, 53, 53, 53], [116, 128, 128, 128, 128, 128], [152, 128, 128, 198, 198, 198], [235, 128, 128, 255, 255, 255], [49, 118, 164, 126, 0, 1], [83, 107, 101, 0, 107, 0], [47, 165, 121, 0, 14, 139], [99, 118, 140, 153, 68, 50], [121, 94, 134, 169, 133, 0], [71, 145, 144, 103, 13, 109], [82, 170, 193, 255, 0, 185]]),
            (4, 16, [[38, 128, 128, 21, 21, 21], [104, 128, 128, 89, 89, 89], [169, 128, 128, 159, 159, 159], [235, 128, 128, 255, 255, 255], [67, 112, 184, 163, 0, 17], [119, 96, 87, 0, 139, 23], [63, 186, 118, 0, 43, 164], [144, 112, 146, 189, 112, 94], [177, 76, 138, 212, 169, 18], [100, 154, 153, 138, 57, 138]])
        ]
        for (transfer, limit, patches) in films {
            var total = 0
            for patch in patches {
                let pixel = try buffer(.videoRange, 1, 1, patch[0 ..< 3].map { UInt8($0) }, 3, transfer).bgra()
                XCTAssertEqual(pixel[3], 255)
                for (index, value) in patch[3...].enumerated() {
                    total += abs(Int(pixel[2 - index]) - value)
                    XCTAssertEqual(Int(pixel[2 - index]), value, accuracy: limit, "transfer \(transfer), \(patch), \(pixel)")
                }
            }
            XCTAssertLessThan(Double(total) / Double(patches.count * 3), 5, "transfer \(transfer)")
        }
    }

    func testOtherFilmsKeepTheirBytes() throws {
        for format in [MediaPlaneBuffer.Format.videoRange, .fullRange, .videoRangeAlpha] {
            let bytes = noise(format, 33, 17)
            for matrix in 0 ... 3 as ClosedRange<Int64> {
                let plain = try buffer(format, 33, 17, bytes, 0, 0, matrix: matrix)
                for primaries in [-1, 0, 1, 2, 3, 4, .min, .max] as [Int64] where primaries != 3 || format == .videoRangeAlpha {
                    for transfer in [-1, 0, 1, 2, 3, 4, 5, .min, .max] as [Int64] {
                        let film = try buffer(format, 33, 17, bytes, primaries, transfer, matrix: matrix)
                        XCTAssertEqual(film.bgra(), plain.bgra(), "\(format), \(film.color)")
                        XCTAssertEqual(film.bgra(premultiplied: false), plain.bgra(premultiplied: false), "\(format), \(film.color)")
                    }
                }
            }
        }
    }

    func testEveryPixelUsesItsOwnSamples() throws {
        for (width, height) in [(1, 1), (2, 1), (1, 2), (5, 3), (16, 9), (17, 32)] {
            for format in [MediaPlaneBuffer.Format.videoRange, .fullRange] {
                let bytes = noise(format, width, height), row = (width + 1) / 2 * 2
                for transfer in [1, 3, 4, .max] as [Int64] {
                    let pixels = try buffer(format, width, height, bytes, 3, transfer).bgra()
                    XCTAssertEqual(pixels.count, width * height * 4)
                    for index in 0 ..< width * height {
                        let chroma = width * height + index / width / 2 * row + index % width / 2 * 2
                        XCTAssertEqual(Array(pixels[index * 4 ..< index * 4 + 4]), try buffer(format, 1, 1, [bytes[index], bytes[chroma], bytes[chroma + 1]], 3, transfer).bgra())
                    }
                }
            }
        }
    }

    func testALargePictureIsTheSameAsItsRowsAlone() throws {
        let width = 1537, height = 771, row = width + 1, luma = width * height, alpha = luma + row * ((height + 1) / 2)
        for format in [MediaPlaneBuffer.Format.videoRange, .fullRange, .videoRangeAlpha] {
            let bytes = noise(format, width, height)
            for primaries in [1, 3] as [Int64] {
                let film = try buffer(format, width, height, bytes, primaries, 3)
                for premultiplied in [true, false] where premultiplied || format == .videoRangeAlpha {
                    var rows: [UInt8] = []
                    for top in stride(from: 0, to: height, by: 2) {
                        let lines = top * width ..< min(height, top + 2) * width, chroma = luma + top / 2 * row
                        var part = Array(bytes[lines] + bytes[chroma ..< chroma + row])
                        if format == .videoRangeAlpha { part += bytes[alpha + lines.lowerBound ..< alpha + lines.upperBound] }
                        rows += try buffer(format, width, lines.count / width, part, primaries, 3).bgra(premultiplied: premultiplied)
                    }
                    for processors in [1, 4] {
                        XCTAssertTrue(film.bgra(premultiplied: premultiplied, processors: processors) == rows, "\(format), primaries \(primaries), premultiplied \(premultiplied), \(processors) processors")
                    }
                }
            }
        }
    }

    func testLargePicturesAreSplitBetweenTheProcessors() {
        for (width, height, processors, count) in [(640, 360, 16, 1), (1920, 1080, 16, 7), (3840, 2160, 16, 8), (3840, 2160, 4, 4), (3840, 2160, 1, 1), (8192, 65, 16, 2), (1537, 771, 16, 4), (1, 1, 16, 1)] {
            let bands = MediaPlaneBuffer.bands(width: width, height: height, processors: processors)
            XCTAssertEqual(bands.count, count, "\(width)x\(height)")
            XCTAssertEqual(bands.flatMap { Array($0) }, Array(0 ..< height), "\(width)x\(height)")
            XCTAssertTrue(bands.allSatisfy { $0.lowerBound % 2 == 0 && !$0.isEmpty }, "\(width)x\(height)")
        }
    }

    func testGrayStaysGrayAndNeverGetsDarker() throws {
        for transfer in [1, 3, 4] as [Int64] {
            let pixels = try buffer(.fullRange, 256, 1, (0 ... 255).map { UInt8($0) } + [UInt8](repeating: 128, count: 256), 3, transfer).bgra()
            for index in 0 ... 255 {
                let pixel = pixels[index * 4 ..< index * 4 + 3].map { Int($0) }
                XCTAssertLessThanOrEqual((pixel.max() ?? 0) - (pixel.min() ?? 0), 1)
                if index > 0 { XCTAssertGreaterThanOrEqual(pixels[index * 4 + 1], pixels[index * 4 - 3], "transfer \(transfer), gray \(index)") }
            }
            XCTAssertEqual(pixels.prefix(4), [0, 0, 0, 255])
            XCTAssertEqual(pixels.suffix(4), [255, 255, 255, 255])
        }
    }

    func testEveryPossibleSampleIsConverted() throws {
        let lumas = (0 ... 255).map { UInt8($0) }
        for transfer in [1, 3, 4] as [Int64] {
            for cb in stride(from: 0, through: 255, by: 17) {
                for cr in stride(from: 0, through: 255, by: 17) {
                    let chroma = (0 ..< 128).flatMap { _ in [UInt8(cb), UInt8(cr)] }
                    XCTAssertEqual(try buffer(.videoRange, 256, 1, lumas + chroma, 3, transfer).bgra().count, 1024)
                }
            }
        }
    }
}
