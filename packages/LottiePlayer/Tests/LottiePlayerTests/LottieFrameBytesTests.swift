import XCTest
import Cocoa
import CommonCrypto
@testable import LottiePlayer

final class LottieFrameBytesTests: XCTestCase {
    private func frame(width: Int, height: Int) -> [UInt8] {
        let bytesPerRow = (width * 4 + 63) & ~63
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let i = y * bytesPerRow + x * 4
                bytes[i] = UInt8(truncatingIfNeeded: x * 3)
                bytes[i + 1] = UInt8(truncatingIfNeeded: y * 5)
                bytes[i + 2] = UInt8(truncatingIfNeeded: (x ^ y) & 0x3f)
                bytes[i + 3] = (x + y) % 7 == 0 ? 0 : 255
            }
        }
        return bytes
    }

    private func sha256(_ bytes: [UInt8]) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(bytes, CC_LONG(bytes.count), &digest)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func encode(_ frame: [UInt8]) -> Data? {
        var destination = [UInt8](repeating: 0, count: frame.count)
        var scratch = [UInt8](repeating: 0, count: LottieFrameCodec.encodeScratchSize)
        return LottieFrameCodec.encode(frame, frameSize: frame.count, into: &destination, scratch: &scratch)
    }

    private func decode(_ stored: [UInt8], count: Int, frameSize: Int) -> [UInt8]? {
        var destination = [UInt8](repeating: 0, count: frameSize)
        var scratch = [UInt8](repeating: 0, count: LottieFrameCodec.decodeScratchSize)
        return LottieFrameCodec.decode(stored, count: count, frameSize: frameSize, into: &destination, scratch: &scratch) ? destination : nil
    }

    func testEncodedFramesMatchTheBaseCodec() throws {
        let cases: [(Int, Int, Int, String, String)] = [
            (64, 64, 13052, "a6ce1dbdaa249413c2f121f173733feb855b1b6278e5e5332e0307ce55123152", "16f643fcfdc22f03756a74d48d8df2e60f7d688427833972ae415800b137c6b8"),
            (37, 23, 2601, "84b3e8b818fa7140b6df852d590b982d3f975d78db606f86f85d19f1a46ba26e", "1238a78f211765b9947e50846af8543d1dbbc1a3ccba4bc94615195abc535a8b"),
        ]
        for (width, height, storedCount, frameHash, storedHash) in cases {
            let pixels = frame(width: width, height: height)
            XCTAssertEqual(sha256(pixels), frameHash)
            let stored = try XCTUnwrap(encode(pixels))
            XCTAssertEqual(stored.count, storedCount)
            XCTAssertEqual(sha256([UInt8](stored)), storedHash)
            XCTAssertEqual(decode([UInt8](stored), count: stored.count, frameSize: pixels.count), pixels)
        }
    }

    func testIncompressibleFramesAreStoredRawAndReadBack() throws {
        var state: UInt32 = 12345
        let pixels: [UInt8] = (0 ..< 4096).map { _ in
            state = state &* 1664525 &+ 1013904223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
        let stored = try XCTUnwrap(encode(pixels))
        XCTAssertEqual([UInt8](stored), pixels)
        XCTAssertEqual(decode([UInt8](stored), count: stored.count, frameSize: pixels.count), pixels)
    }

    func testDecodeRejectsEmptyTruncatedOversizedAndCorruptInput() throws {
        let pixels = frame(width: 64, height: 64)
        let stored = [UInt8](try XCTUnwrap(encode(pixels)))
        XCTAssertNil(decode([], count: 0, frameSize: pixels.count))
        XCTAssertNil(decode(stored, count: stored.count + 1, frameSize: pixels.count))
        XCTAssertNil(decode(Array(stored.prefix(stored.count / 2)), count: stored.count / 2, frameSize: pixels.count))
        XCTAssertNil(decode([UInt8](repeating: 0, count: pixels.count + 1), count: pixels.count + 1, frameSize: pixels.count))
        XCTAssertNil(decode([1, 2, 3, 4, 5, 6, 7, 8], count: 8, frameSize: pixels.count))
        XCTAssertNil(decode(stored, count: stored.count, frameSize: 1))
        var small = [UInt8](repeating: 0, count: 16)
        var scratch = [UInt8](repeating: 0, count: LottieFrameCodec.decodeScratchSize)
        XCTAssertFalse(LottieFrameCodec.decode(stored, count: stored.count, frameSize: pixels.count, into: &small, scratch: &scratch))
        var noScratch: [UInt8] = []
        var destination = [UInt8](repeating: 0, count: pixels.count)
        XCTAssertFalse(LottieFrameCodec.decode(stored, count: stored.count, frameSize: pixels.count, into: &destination, scratch: &noScratch))
    }

    func testEncodeRejectsShortFramesAndBuffers() {
        let pixels = frame(width: 16, height: 4)
        var destination = [UInt8](repeating: 0, count: pixels.count)
        var scratch = [UInt8](repeating: 0, count: LottieFrameCodec.encodeScratchSize)
        XCTAssertNil(LottieFrameCodec.encode(pixels, frameSize: pixels.count + 1, into: &destination, scratch: &scratch))
        XCTAssertNil(LottieFrameCodec.encode(pixels, frameSize: 1, into: &destination, scratch: &scratch))
        var shortDestination = [UInt8](repeating: 0, count: 8)
        XCTAssertNil(LottieFrameCodec.encode(pixels, frameSize: pixels.count, into: &shortDestination, scratch: &scratch))
        var shortScratch = [UInt8](repeating: 0, count: 8)
        XCTAssertNil(LottieFrameCodec.encode(pixels, frameSize: pixels.count, into: &destination, scratch: &shortScratch))
    }

    func testMirroredRowsMatchTheBaseReflection() {
        var wide = frame(width: 64, height: 64)
        mirrorFrameRows(&wide, width: 64, height: 64, bytesPerRow: 256)
        XCTAssertEqual(sha256(wide), "bb0691017bb77e945e2372aee5e07f1557cc3df3e24df8cb61512af2e3b89eb1")
        var odd = frame(width: 37, height: 23)
        mirrorFrameRows(&odd, width: 37, height: 23, bytesPerRow: 192)
        XCTAssertEqual(sha256(odd), "8da53c8674210fa2565b7d3b0c703148edc434fa6a4f3ca367194283abf15e4a")
    }

    func testMirrorLeavesShortOrMalformedBuffersUntouched() {
        let original = frame(width: 8, height: 2)
        var short = Array(original.prefix(100))
        mirrorFrameRows(&short, width: 8, height: 2, bytesPerRow: 64)
        XCTAssertEqual(short, Array(original.prefix(100)))
        var narrow = original
        mirrorFrameRows(&narrow, width: 8, height: 2, bytesPerRow: 16)
        XCTAssertEqual(narrow, original)
        var empty: [UInt8] = []
        mirrorFrameRows(&empty, width: 0, height: 0, bytesPerRow: 0)
        XCTAssertTrue(empty.isEmpty)
    }

    func testDirectFrameImagesKeepTheFrameBytesAndRejectShortSources() throws {
        let pixels = frame(width: 37, height: 23)
        let image = try XCTUnwrap(makeDirectFrameImage(source: pixels, width: 37, height: 23, bytesPerRow: 192))
        XCTAssertEqual(image.width, 37)
        XCTAssertEqual(image.height, 23)
        XCTAssertEqual(image.bytesPerRow, 192)
        XCTAssertEqual(image.dataProvider?.data as Data?, Data(pixels))
        XCTAssertNil(makeDirectFrameImage(source: Array(pixels.prefix(pixels.count - 1)), width: 37, height: 23, bytesPerRow: 192))
        XCTAssertNil(makeDirectFrameImage(source: pixels, width: 37, height: 23, bytesPerRow: 100))
        XCTAssertNil(makeDirectFrameImage(source: [], width: 0, height: 0, bytesPerRow: 0))
        XCTAssertNil(makeDirectFrameImage(source: pixels, width: 37, height: Int.max / 2, bytesPerRow: 192))
    }

    func testPoolHandsOutExactSizesAndIgnoresMismatchedReturns() throws {
        let pool = LottieFrameBufferPool(byteLimit: 64 * 1024, idleTrim: 10)
        let buffer = try XCTUnwrap(pool.take(1000))
        XCTAssertEqual(buffer.count, 1000)
        XCTAssertEqual(try XCTUnwrap(pool.take(0)).count, 1)
        pool.give([UInt8](repeating: 0, count: 999), size: 1000)
        XCTAssertEqual(pool.pooled, 0)
        pool.give(buffer, size: 1000)
        XCTAssertEqual(pool.pooled, 1000)
        XCTAssertEqual(try XCTUnwrap(pool.take(1000)).count, 1000)
        XCTAssertEqual(pool.pooled, 0)
        pool.give([UInt8](repeating: 0, count: 128 * 1024), size: 128 * 1024)
        XCTAssertEqual(pool.pooled, 0)
    }
}
