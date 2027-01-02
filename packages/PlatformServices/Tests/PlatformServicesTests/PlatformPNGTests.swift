import XCTest
@testable import PlatformServices

final class PlatformPNGTests: XCTestCase {
    func testSizeAndStraightPixelsReachTheFile() throws {
        let pixels: [UInt8] = [64, 32, 200, 128, 9, 9, 9, 0, 10, 20, 30, 255]
        let slice = PlatformPixels(premultipliedRGBA: (Data([0]) + Data(pixels)).dropFirst())
        let stored = try XCTUnwrap(PlatformPNG.encode(width: 3, height: 1, pixels: slice, compressed: false))
        XCTAssertEqual(stored[16 ..< 24], Data([0, 0, 0, 3, 0, 0, 0, 1]))
        XCTAssertNotNil(stored.range(of: Data([0, 128, 64, 255, 128, 0, 0, 0, 0, 10, 20, 30, 255])))
        XCTAssertEqual(PlatformPNG.encode(width: 3, height: 1, pixels: slice), PlatformPNG.encode(width: 3, height: 1, premultipliedRGBA: pixels))
    }

    func testOnlyACompressedPictureIsSmall() throws {
        let flat = [UInt8](repeating: 255, count: 512 * 512 * 4), pixels = PlatformPixels(premultipliedRGBA: Data(flat))
        XCTAssertLessThan(try XCTUnwrap(PlatformPNG.encode(width: 512, height: 512, premultipliedRGBA: flat)).count, flat.count / 300)
        XCTAssertLessThan(try XCTUnwrap(PlatformPNG.encode(width: 512, height: 512, pixels: pixels)).count, flat.count / 300)
        XCTAssertGreaterThan(try XCTUnwrap(PlatformPNG.encode(width: 512, height: 512, pixels: pixels, compressed: false)).count, flat.count)
    }

    func testRejectsInvalidDimensionsAndByteCounts() {
        let pixels = PlatformPixels(premultipliedRGBA: Data(count: 4))
        for (width, height) in [(0, 1), (1, -1), (Int.max, 2), (1, Int.max), (2, 1)] {
            XCTAssertNil(PlatformPNG.encode(width: width, height: height, premultipliedRGBA: [0, 0, 0, 0]))
            XCTAssertNil(PlatformPNG.encode(width: width, height: height, pixels: pixels))
        }
    }
}

private struct BadStream: Error {}

struct Inflate {
    let bytes: [UInt8]
    var position = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func bits(_ count: Int) throws -> Int {
        guard position + count <= bytes.count * 8 else { throw BadStream() }
        defer { position += count }
        return (0 ..< count).reduce(0) { $0 | Int(bytes[(position + $1) / 8] >> UInt8((position + $1) % 8) & 1) << $1 }
    }

    static func table(_ lengths: [Int]) -> [Int: Int] {
        var code = 0, table = [Int: Int]()
        for length in 1 ... 15 {
            code <<= 1
            for symbol in lengths.indices where lengths[symbol] == length {
                table[1 << length | code] = symbol
                code += 1
            }
        }
        return table
    }

    mutating func symbol(_ table: [Int: Int]) throws -> Int {
        var code = 1
        while code < 1 << 16 {
            code = code << 1 | (try bits(1))
            if let symbol = table[code] { return symbol }
        }
        throw BadStream()
    }

    mutating func read() throws -> [UInt8] {
        var output = [UInt8](), isLast = false
        while !isLast {
            isLast = try bits(1) == 1
            if try bits(2) == 0 {
                position = (position + 7) / 8 * 8
                let length = try bits(16)
                guard try bits(16) == length ^ 0xFFFF else { throw BadStream() }
                for _ in 0 ..< length { output.append(UInt8(try bits(8))) }
                continue
            }
            let literalCount = try bits(5) + 257, distanceCount = try bits(5) + 1, used = try bits(4) + 4
            var lengths = [Int](repeating: 0, count: 19)
            for index in [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15].prefix(used) { lengths[index] = try bits(3) }
            let codes = Self.table(lengths)
            lengths = []
            while lengths.count < literalCount + distanceCount {
                switch try symbol(codes) {
                case 16: lengths += Array(repeating: lengths[lengths.count - 1], count: try bits(2) + 3)
                case 17: lengths += Array(repeating: 0, count: try bits(3) + 3)
                case 18: lengths += Array(repeating: 0, count: try bits(7) + 11)
                case let length: lengths.append(length)
                }
            }
            let literals = Self.table(Array(lengths.prefix(literalCount))), distances = Self.table(Array(lengths.dropFirst(literalCount)))
            while true {
                let value = try symbol(literals)
                if value == 256 { break }
                if value < 256 { output.append(UInt8(value)); continue }
                let extra = value < 265 || value == 285 ? 0 : (value - 261) / 4
                let length = value == 285 ? 258 : value < 265 ? value - 254 : 3 + (4 + (value - 261) % 4) << extra + (try bits(extra))
                let slot = try symbol(distances), more = max(0, slot / 2 - 1)
                let distance = slot < 4 ? slot + 1 : 1 + (2 + slot % 2) << more + (try bits(more))
                guard distance <= output.count else { throw BadStream() }
                for _ in 0 ..< length { output.append(output[output.count - distance]) }
            }
        }
        return output
    }
}
