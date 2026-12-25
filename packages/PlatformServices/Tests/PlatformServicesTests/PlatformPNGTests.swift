import XCTest
@testable import PlatformServices

final class PlatformPNGTests: XCTestCase {
    func testPicturesKeepEveryPixel() throws {
        var random = SeededBytes()
        for (width, height) in [(1, 1), (1, 70), (70, 1), (3, 5), (128, 128), (5461, 3), (16_384, 3), (257, 300)] {
            let count = width * height
            let noise: [UInt8] = (0 ..< count * 4).map { $0 % 4 == 3 ? 255 : random.next() }
            let flat = [UInt8](repeating: 255, count: count * 4)
            let ramp: [UInt8] = (0 ..< count).flatMap { [UInt8(truncatingIfNeeded: $0 % width), UInt8(truncatingIfNeeded: $0 / width), 7, 255] }
            for pixels in [noise, flat, ramp] {
                let png = try XCTUnwrap(PlatformPNG.encode(width: width, height: height, premultipliedRGBA: pixels))
                XCTAssertEqual(try decoded(png, width: width, height: height), pixels, "\(width) x \(height)")
                let slice = PlatformPixels(premultipliedRGBA: (Data([0]) + Data(pixels)).dropFirst())
                XCTAssertEqual(PlatformPNG.encode(width: width, height: height, pixels: slice), png)
            }
        }
    }

    func testFilesKeepTheirExactBytes() throws {
        var random = SeededBytes(), hashes = [UInt64]()
        for (width, height) in [(1, 1), (97, 61), (640, 200), (5461, 3)] {
            let count = width * height
            let noise: [UInt8] = (0 ..< count * 4).map { _ in random.next() }
            let opaque: [UInt8] = (0 ..< count * 4).map { index in
                let value = random.next() % 4 &+ UInt8(truncatingIfNeeded: index / 4 % width / 3)
                return index % 4 == 3 ? 255 : value
            }
            let repeats: [UInt8] = (0 ..< count * 4).map { index in
                let column = index / 4 % 37, band = index / 4 / width / 5
                return UInt8(truncatingIfNeeded: column * band + 128)
            }
            for pixels in [noise, opaque, repeats] {
                for compressed in [true, false] {
                    let png = try XCTUnwrap(PlatformPNG.encode(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels)), compressed: compressed))
                    hashes.append(png.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 })
                }
            }
        }
        XCTAssertEqual(hashes, [
            0xF862_E591_0EC4_FA13, 0xF862_E591_0EC4_FA13, 0x361F_66BB_529F_B2B3, 0x361F_66BB_529F_B2B3,
            0xDB4F_47B7_6A76_71EA, 0xDB4F_47B7_6A76_71EA, 0x8BB5_B373_8A23_6EF9, 0x79FD_0483_3D15_8691,
            0x4D55_B79C_60E2_34DF, 0xA164_BD66_D0C5_B10B, 0x4B51_7B23_50E7_5D66, 0x9F22_8EF1_6E34_10B9,
            0xB655_A629_C634_E0E7, 0x5649_9CA2_CD99_C0A4, 0xE5D8_4284_2205_7FC9, 0xD54E_7370_A061_6601,
            0x26BC_D6A7_407E_51AD, 0x1C4B_065E_59DD_0971, 0x248A_5EFE_70F5_8236, 0x905D_B6FE_ABF3_DC7A,
            0xD49E_12CD_8C30_186A, 0x10CF_58E2_8F9C_D9E9, 0x4322_A472_2C1C_D855, 0x4E27_BB5C_4518_6C70,
        ])
    }

    func testEveryColourAndAlphaIsDividedAndRounded() throws {
        var pixels = [UInt8](), expected = [UInt8]()
        for color in 0 ..< 256 {
            for alpha in 0 ..< 256 {
                let divided = alpha == 0 ? 0 : min(255, (color * 255 + alpha / 2) / alpha)
                pixels += [UInt8(color), 0, UInt8(color), UInt8(alpha)]
                expected += [UInt8(divided), 0, UInt8(divided), UInt8(alpha)]
            }
        }
        let png = try XCTUnwrap(PlatformPNG.encode(width: 256, height: 256, premultipliedRGBA: pixels))
        XCTAssertEqual(try decoded(png, width: 256, height: 256), expected)
    }

    func testUncompressedPicturesKeepEveryPixelAndAreStored() throws {
        let ramp: [UInt8] = (0 ..< 300 * 70).flatMap { [UInt8(truncatingIfNeeded: $0 % 300), UInt8(truncatingIfNeeded: $0 / 300), 7, 255] }
        let png = try XCTUnwrap(PlatformPNG.encode(width: 300, height: 70, pixels: PlatformPixels(premultipliedRGBA: Data(ramp)), compressed: false))
        XCTAssertEqual(try decoded(png, width: 300, height: 70), ramp)
        XCTAssertGreaterThan(png.count, ramp.count)
        XCTAssertEqual(Set(try filteredRows(png).enumerated().filter { $0.offset % (300 * 4 + 1) == 0 }.map(\.element)), [0])
    }

    func testTransparentPixelsAreWrittenWithStraightAlpha() throws {
        let png = try XCTUnwrap(PlatformPNG.encode(width: 3, height: 1, premultipliedRGBA: [64, 32, 200, 128, 9, 9, 9, 0, 10, 20, 30, 255]))
        XCTAssertEqual(try decoded(png, width: 3, height: 1), [128, 64, 255, 128, 0, 0, 0, 0, 10, 20, 30, 255])
    }

    func testPlainPicturesAreSmallAndNoiseDoesNotGrow() throws {
        var random = SeededBytes()
        let bytes = 512 * 512 * 4
        let flat = try XCTUnwrap(PlatformPNG.encode(width: 512, height: 512, premultipliedRGBA: [UInt8](repeating: 255, count: bytes)))
        XCTAssertLessThan(flat.count, bytes / 300)
        let noise: [UInt8] = (0 ..< bytes).map { $0 % 4 == 3 ? 255 : random.next() }
        XCTAssertLessThan(try XCTUnwrap(PlatformPNG.encode(width: 512, height: 512, premultipliedRGBA: noise)).count, bytes)
    }

    func testEachRowUsesTheFilterThatSuitsIt() throws {
        var random = SeededBytes()
        let side = 256
        let starts = (0 ..< side * 3).map { _ in Int(random.next()) }, steps = (0 ..< side * 3).map { _ in Int(random.next()) % 16 }
        func picture(_ value: (Int, Int, Int) -> Int) -> [UInt8] {
            (0 ..< side * side * 4).map { $0 % 4 == 3 ? 255 : UInt8(truncatingIfNeeded: value($0 / 4 % side, $0 / 4 / side, $0 % 4)) }
        }
        let down = picture { starts[$0 * 3 + $2] + steps[$0 * 3 + $2] * $1 }
        let across = picture { starts[$1 * 3 + $2] + steps[$1 * 3 + $2] * $0 }
        let both = picture { column, row, _ in column / 8 * 40 + row * 20 }
        for (pixels, filter) in [(down, 2), (across, 1), (both, 4)] {
            let png = try XCTUnwrap(PlatformPNG.encode(width: side, height: side, premultipliedRGBA: pixels))
            XCTAssertEqual(try decoded(png, width: side, height: side), pixels)
            let rows = try filteredRows(png)
            let used = (1 ..< side).filter { Int(rows[$0 * (side * 4 + 1)]) == filter }
            XCTAssertGreaterThan(used.count, side / 2, "filter \(filter)")
        }
    }

    func testRareLongRepeatsKeepTheirBytes() throws {
        var random = SeededBytes()
        var bytes = [UInt8](), nextFar = 20_000
        while bytes.count < 300_000 {
            for _ in 0 ..< 6 { bytes.append(random.next() & 63) }
            let near = bytes.count - 6 - Int(random.next()) % 12
            if near >= 0 { bytes += bytes[near ..< near + 5] }
            if bytes.count > nextFar {
                nextFar += 2_000
                let far = bytes.count - 17_000 - Int(random.next()) * 8
                bytes += bytes[far ..< far + 140 + Int(random.next()) % 110]
            }
        }
        let packed = Self.deflate(bytes, isRaw: true)
        XCTAssertLessThan(packed.count, bytes.count)
        var reader = Inflate(bytes: packed)
        XCTAssertEqual(try reader.read(), bytes)
    }

    func testRawOutputIsTheSameWithoutTheHeaderAndTheChecksum() {
        for bytes in [[], [7], (0 ..< 200_000).map { UInt8($0 >> 9 & 255) }] as [[UInt8]] {
            let packed = Self.deflate(bytes)
            XCTAssertEqual(Array(packed.prefix(2)), [0x78, 0x01])
            XCTAssertEqual(Self.deflate(bytes, isRaw: true), Array(packed[2 ..< packed.count - 4]))
        }
    }

    private static func deflate(_ bytes: [UInt8], isRaw: Bool = false) -> [UInt8] {
        var deflate = PlatformDeflate(isRaw: isRaw)
        deflate.write(bytes)
        deflate.finish()
        return deflate.takeOutput()
    }

    func testChecksumsAreTheStandardOnesHoweverTheBytesAreSplit() {
        let bytes = Array("123456789".utf8)
        for length in 0 ... bytes.count {
            var crc = PlatformCRC32()
            crc.update(Array(bytes.prefix(length)))
            crc.update(Array(bytes.dropFirst(length)))
            XCTAssertEqual(crc.value, 0xCBF4_3926, "\(length)")
        }
    }

    func testCodeLengthsStayWithinTheLimit() {
        var frequencies = [1, 1]
        while frequencies.count < 40 { frequencies.append(frequencies[frequencies.count - 1] + frequencies[frequencies.count - 2]) }
        for (limit, count) in [(7, 19), (15, 40), (15, 2)] {
            let lengths = PlatformDeflate.codeLengths(Array(frequencies.prefix(count)), limit: limit)
            XCTAssertEqual(lengths.map { 1 << (limit - Int($0)) }.reduce(0, +), 1 << limit)
            XCTAssertTrue(lengths.allSatisfy { 1 ... limit ~= Int($0) })
            XCTAssertEqual(lengths, lengths.sorted(by: >))
        }
    }

    func testRejectsInvalidDimensionsAndByteCounts() {
        let pixels = PlatformPixels(premultipliedRGBA: Data(count: 4))
        for (width, height) in [(0, 1), (1, -1), (Int.max, 2), (1, Int.max), (2, 1)] {
            XCTAssertNil(PlatformPNG.encode(width: width, height: height, premultipliedRGBA: [0, 0, 0, 0]))
            XCTAssertNil(PlatformPNG.encode(width: width, height: height, pixels: pixels))
        }
    }
}

private struct SeededBytes {
    private var state: UInt32 = 1

    mutating func next() -> UInt8 {
        state = state &* 1_664_525 &+ 1_013_904_223
        return UInt8(state >> 24)
    }
}

private struct BadPNG: Error {}

private func bigEndian(_ file: [UInt8], _ index: Int) -> Int {
    file[index ..< index + 4].reduce(0) { $0 << 8 | Int($1) }
}

private func filteredRows(_ png: Data) throws -> [UInt8] {
    let file = [UInt8](png)
    guard file.count > 57, 41 + bigEndian(file, 33) + 16 == file.count else { throw BadPNG() }
    var reader = Inflate(bytes: Array(file[43 ..< 41 + bigEndian(file, 33) - 4]))
    return try reader.read()
}

private func decoded(_ png: Data, width: Int, height: Int) throws -> [UInt8] {
    let file = [UInt8](png)
    guard file.count > 57, bigEndian(file, 16) == width, bigEndian(file, 20) == height else { throw BadPNG() }
    let rows = try filteredRows(png)
    let stride = width * 4
    guard rows.count == height * (stride + 1) else { throw BadPNG() }
    var low = 1, high = 0
    for byte in rows { low = (low + Int(byte)) % 65521; high = (high + low) % 65521 }
    guard bigEndian(file, 41 + bigEndian(file, 33) - 4) == high << 16 | low else { throw BadPNG() }
    var pixels = [UInt8]()
    for row in 0 ..< height {
        for column in 0 ..< stride {
            let left = column < 4 ? 0 : Int(pixels[pixels.count - 4]), above = row == 0 ? 0 : Int(pixels[pixels.count - stride])
            let corner = row == 0 || column < 4 ? 0 : Int(pixels[pixels.count - stride - 4])
            let nearest = [left, above, corner].min { abs(left + above - corner - $0) < abs(left + above - corner - $1) } ?? 0
            let base = [0, left, above, (left + above) / 2, nearest][Int(rows[row * (stride + 1)])]
            pixels.append(rows[row * (stride + 1) + 1 + column] &+ UInt8(base))
        }
    }
    return pixels
}

private struct Inflate {
    let bytes: [UInt8]
    var position = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func bits(_ count: Int) throws -> Int {
        guard position + count <= bytes.count * 8 else { throw BadPNG() }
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
        throw BadPNG()
    }

    mutating func read() throws -> [UInt8] {
        var output = [UInt8](), isLast = false
        while !isLast {
            isLast = try bits(1) == 1
            if try bits(2) == 0 {
                position = (position + 7) / 8 * 8
                let length = try bits(16)
                guard try bits(16) == length ^ 0xFFFF else { throw BadPNG() }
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
                guard distance <= output.count else { throw BadPNG() }
                for _ in 0 ..< length { output.append(output[output.count - distance]) }
            }
        }
        return output
    }
}
