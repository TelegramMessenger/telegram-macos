import Foundation
import XCTest
@testable import LottieFrameStorage

final class LottieFrameCodecTests: XCTestCase {
    private struct Generator {
        var state: UInt32

        mutating func next() -> UInt8 {
            state = state &* 1664525 &+ 1013904223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
    }

    private func frame(width: Int, height: Int) -> [UInt8] {
        let bytesPerRow = (width * 4 + 63) & ~63
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        for y in 0 ..< height {
            for x in 0 ..< width where (x - width / 2) * (x - width / 2) + (y - height / 2) * (y - height / 2) < width * height / 5 {
                let index = y * bytesPerRow + x * 4
                bytes[index] = UInt8(truncatingIfNeeded: y * 2)
                bytes[index + 1] = UInt8(truncatingIfNeeded: (x ^ y) & 0x1f)
                bytes[index + 2] = 200
                bytes[index + 3] = 255
            }
        }
        return bytes
    }

    private func encode(_ frame: [UInt8]) -> [UInt8]? {
        var destination = [UInt8](repeating: 0, count: frame.count)
        return LottieFrameCodec.encode(frame, frameSize: frame.count, into: &destination).map { [UInt8]($0) }
    }

    private func decode(_ stored: [UInt8], frameSize: Int) -> [UInt8]? {
        var destination = [UInt8](repeating: 0xaa, count: frameSize)
        return LottieFrameCodec.decode(stored, count: stored.count, frameSize: frameSize, into: &destination) ? destination : nil
    }

    func testFramesOfEverySmallSizeReadBackUnchanged() throws {
        var generator = Generator(state: 7)
        for size in 2 ... 300 {
            let flat = [UInt8](repeating: 9, count: size)
            let mixed = (0 ..< size).map { $0 % 11 < 6 ? 0 : generator.next() }
            for pixels in [flat, mixed] {
                let stored = try XCTUnwrap(encode(pixels))
                XCTAssertLessThanOrEqual(stored.count, size)
                XCTAssertEqual(decode(stored, frameSize: size), pixels, "size \(size)")
            }
        }
    }

    func testStickerShapedFramesShrinkAndReadBack() throws {
        for (width, height) in [(37, 23), (64, 64), (160, 160), (320, 320)] {
            let pixels = frame(width: width, height: height)
            let stored = try XCTUnwrap(encode(pixels))
            XCTAssertLessThan(stored.count, pixels.count / 2)
            XCTAssertEqual(decode(stored, frameSize: pixels.count), pixels)
        }
    }

    func testRepeatsFartherThanTheWindowReadBack() throws {
        var generator = Generator(state: 99)
        let block = (0 ..< 40_000).map { _ in generator.next() }
        let pixels = block + [UInt8](repeating: 0, count: 65_536) + block + block
        let stored = try XCTUnwrap(encode(pixels))
        XCTAssertLessThan(stored.count, pixels.count)
        XCTAssertEqual(decode(stored, frameSize: pixels.count), pixels)
    }

    func testBlockWrittenByTheReferenceLibraryDecodes() {
        let clear = [UInt8](repeating: 0, count: 80)
        let filled = (0 ..< 20).flatMap { _ in [10, 20, 30, 255] as [UInt8] }
        let pixels = clear + filled + clear + [1, 2, 3, 4, 5, 6, 7, 8]
        var stored: [UInt8] = [31, 0, 1, 0, 60, 79, 10, 20, 30, 255, 4, 0, 57, 15, 159, 0, 60, 144, 0, 1, 2, 3, 4, 5, 6, 7, 8]
        XCTAssertEqual(decode(stored, frameSize: pixels.count), pixels)
        let lastToken = stored.count - 10
        XCTAssertEqual(stored[lastToken], 0x90)
        stored[lastToken] = 0x91
        XCTAssertNil(decode(stored, frameSize: pixels.count))
    }

    func testIncompressibleFramesAreStoredRawAndReadBack() throws {
        var generator = Generator(state: 12345)
        let pixels = (0 ..< 4096).map { _ in generator.next() }
        XCTAssertEqual(try XCTUnwrap(encode(pixels)), pixels)
        XCTAssertEqual(decode(pixels, frameSize: pixels.count), pixels)
    }

    func testDecodeRejectsMalformedBlocks() throws {
        let pixels = frame(width: 64, height: 64)
        let stored = try XCTUnwrap(encode(pixels))
        XCTAssertNil(decode([], frameSize: pixels.count))
        XCTAssertNil(decode(stored, frameSize: 1))
        XCTAssertNil(decode(stored, frameSize: pixels.count - 4))
        XCTAssertNil(decode(stored, frameSize: pixels.count + 4))
        XCTAssertNil(decode([UInt8](repeating: 0, count: pixels.count + 1), frameSize: pixels.count))
        XCTAssertNil(decode([0x10, 7, 0, 0], frameSize: 64))
        XCTAssertNil(decode([0x10, 7, 2, 0], frameSize: 64))
        XCTAssertNil(decode([0xf0] + [UInt8](repeating: 255, count: 40), frameSize: 64))
        for length in 0 ..< stored.count {
            XCTAssertNil(decode(Array(stored.prefix(length)), frameSize: pixels.count), "prefix \(length)")
        }
        var small = [UInt8](repeating: 0, count: 16)
        XCTAssertFalse(LottieFrameCodec.decode(stored, count: stored.count, frameSize: pixels.count, into: &small))
        var destination = [UInt8](repeating: 0, count: pixels.count)
        XCTAssertFalse(LottieFrameCodec.decode(stored, count: stored.count + 1, frameSize: pixels.count, into: &destination))
    }

    func testDamagedBlocksNeverReadOrWriteOutsideTheirBuffers() throws {
        let pixels = frame(width: 40, height: 40)
        let stored = try XCTUnwrap(encode(pixels))
        var generator = Generator(state: 3)
        for round in 0 ..< 4000 {
            var damaged = stored
            for _ in 0 ... round % 4 {
                let position = (Int(generator.next()) << 8 | Int(generator.next())) % damaged.count
                damaged[position] = generator.next()
            }
            if let decoded = decode(damaged, frameSize: pixels.count) { XCTAssertEqual(decoded.count, pixels.count) }
        }
    }

    func testEncodeRejectsShortFramesAndBuffers() {
        let pixels = frame(width: 16, height: 4)
        var destination = [UInt8](repeating: 0, count: pixels.count)
        XCTAssertNil(LottieFrameCodec.encode(pixels, frameSize: pixels.count + 1, into: &destination))
        XCTAssertNil(LottieFrameCodec.encode(pixels, frameSize: 1, into: &destination))
        var short = [UInt8](repeating: 0, count: 8)
        XCTAssertNil(LottieFrameCodec.encode(pixels, frameSize: pixels.count, into: &short))
    }
}
