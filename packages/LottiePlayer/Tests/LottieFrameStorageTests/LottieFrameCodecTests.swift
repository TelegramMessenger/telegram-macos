import Foundation
import XCTest
@testable import LottieFrameStorage

final class LottieFrameCodecTests: XCTestCase {
    private func bytes(_ pixels: [UInt32]) -> [UInt8] {
        pixels.flatMap { pixel in (0 ..< 4).map { UInt8(truncatingIfNeeded: pixel >> UInt32($0 * 8)) } }
    }

    private func decode(_ stored: [UInt8], count: Int? = nil, frameSize: Int) -> [UInt8]? {
        var destination = [UInt8](repeating: 7, count: frameSize)
        guard LottieFrameCodec.decode(stored, count: count ?? stored.count, frameSize: frameSize, into: &destination) else { return nil }
        return destination
    }

    private func assertRoundTrip(_ frame: [UInt8], line: UInt = #line) throws {
        let stored = [UInt8](try XCTUnwrap(LottieFrameCodec.encode(frame, frameSize: frame.count), line: line))
        XCTAssertLessThanOrEqual(stored.count, frame.count, line: line)
        XCTAssertEqual(decode(stored, frameSize: frame.count), frame, line: line)
    }

    private func picture(width: Int, height: Int) -> [UInt8] {
        let row = (width * 4 + 63) & ~63
        var frame = [UInt8](repeating: 0, count: row * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let dx = x - width / 2, dy = y - height / 2
                let alpha = max(0, min(255, (width * width / 5 - dx * dx - dy * dy) * 4))
                let color = y < height / 3 ? [40, 200, 90] : [x * 3 & 255, y * 5 & 255, (x ^ y) & 63]
                for c in 0 ..< 3 { frame[y * row + x * 4 + c] = UInt8((color[c] * alpha + 127) / 255) }
                frame[y * row + x * 4 + 3] = UInt8(alpha)
            }
        }
        return frame
    }

    private func noise(_ count: Int) -> [UInt8] {
        var state: UInt32 = 12345
        return (0 ..< count).map { _ in
            state = state &* 1664525 &+ 1013904223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
    }

    func testFramesRoundTripAtSizesWithAndWithoutRowPadding() throws {
        for (width, height) in [(1, 1), (16, 4), (37, 23), (64, 64), (100, 100)] { try assertRoundTrip(picture(width: width, height: height)) }
        try assertRoundTrip([UInt8](repeating: 0, count: 4096))
        try assertRoundTrip([UInt8](repeating: 255, count: 4096))
        #if compiler(>=6.4) && _endian(little)
        XCTAssertEqual(LottieFrameCodec.encode(picture(width: 100, height: 100), frameSize: 41600)?.count, 11714)
        #endif
    }

    func testTheFormatNameTellsIfFramesAreCompressed() {
        let stored = LottieFrameCodec.encode([UInt8](repeating: 0, count: 4096), frameSize: 4096)
        XCTAssertEqual(LottieFrameCodec.format, stored?.count == 4096 ? "raw" : "pixels")
    }

    func testColorStateAndLengthLimitsRoundTrip() throws {
        func scaled(_ color: UInt32, _ alpha: UInt32) -> UInt32 {
            (0 ..< 4).reduce(UInt32(0)) { (partial: UInt32, index: Int) -> UInt32 in
                let shift = UInt32(index * 8)
                let channel: UInt32 = (color >> shift) & 255
                return partial | (((channel * alpha + 127) / 255) << shift)
            }
        }
        let zeros = [UInt32](repeating: 0, count: 9), color: UInt32 = 0xFF10_80F0, faint: UInt32 = 0xFE10_80F0
        try assertRoundTrip(bytes([color, 0x6464_6464] + zeros))
        try assertRoundTrip(bytes([0, faint, 0, scaled(faint, 100), scaled(faint, 60)] + zeros))
        try assertRoundTrip(bytes([color] + (0 ... 255).map { scaled(color, $0) }))
        try assertRoundTrip(bytes([UInt32](repeating: color, count: 271) + [0x0102_0304, 0x5060_7080]))
        try assertRoundTrip(bytes([0x1122_3344, 0xA5B6_C7D8, 0, 0]))
    }

    func testEveryShortPixelCountRoundTrips() throws {
        let source = picture(width: 64, height: 64), start = 64 * 4 * 20 + 40
        for count in 1 ... 70 {
            try assertRoundTrip(Array(source[start ..< start + count * 4]))
            try assertRoundTrip([UInt8](repeating: 0, count: count * 4))
        }
    }

    func testMatchesAtTheLimitsOfEachDistanceCodeRoundTrip() throws {
        let block = noise(48)
        for distance in [65535, 65536, 65537] {
            try assertRoundTrip(block + [UInt8](repeating: 0, count: distance * 4 - block.count) + block)
        }
        let source = [UInt8](repeating: 0, count: 4000) + noise(4000)
        for change in [-129, -128, -127, 127, 128, 129] {
            var frame = source
            for distance in [400, 400 + change] {
                let start = frame.count - distance * 4
                frame += frame[start ..< start + 48] + noise(52).suffix(4)
            }
            try assertRoundTrip(frame)
        }
    }

    func testFramesThatDoNotShrinkOrHavePartialPixelsAreStoredRaw() throws {
        for count in [2, 4, 4095, 4096] {
            let frame = noise(count)
            let stored = [UInt8](try XCTUnwrap(LottieFrameCodec.encode(frame, frameSize: count)))
            XCTAssertEqual(stored, frame)
            XCTAssertEqual(decode(stored, frameSize: count), frame)
        }
    }

    func testEncodeUsesOnlyTheFrameAndRejectsShortFrames() {
        let frame = picture(width: 16, height: 4)
        XCTAssertEqual(LottieFrameCodec.encode(frame + noise(64), frameSize: frame.count), LottieFrameCodec.encode(frame, frameSize: frame.count))
        XCTAssertNil(LottieFrameCodec.encode(frame, frameSize: frame.count + 1))
        XCTAssertNil(LottieFrameCodec.encode(frame, frameSize: 1))
    }

    func testDecodeRejectsWrongSizesAndEveryTruncation() throws {
        let frame = picture(width: 37, height: 23)
        let stored = [UInt8](try XCTUnwrap(LottieFrameCodec.encode(frame, frameSize: frame.count)))
        XCTAssertEqual(decode(stored + [9, 9], count: stored.count, frameSize: frame.count), frame)
        for count in 0 ..< stored.count {
            XCTAssertNil(decode(stored, count: count, frameSize: frame.count))
            if count < stored.count - 3 { XCTAssertNil(decode(stored[..<count] + [0, 0, 0], frameSize: frame.count)) }
        }
        XCTAssertNil(decode(stored, count: stored.count + 1, frameSize: frame.count))
        XCTAssertNil(decode(stored + [0], frameSize: frame.count))
        for size in [1, 4, frame.count - 4, frame.count - 1, frame.count + 4] { XCTAssertNil(decode(stored, frameSize: size)) }
        XCTAssertNil(decode([UInt8](repeating: 0, count: frame.count + 1), frameSize: frame.count))
        for size in [0, 16, frame.count - 4, frame.count + 1, frame.count + 4] {
            var destination = [UInt8](repeating: 0, count: size)
            XCTAssertFalse(LottieFrameCodec.decode(stored, count: stored.count, frameSize: frame.count, into: &destination))
            XCTAssertEqual(destination.count, size)
        }
    }

    func testDamagedStreamsNeverTrapOrResizeTheDestination() throws {
        let frame = picture(width: 37, height: 23)
        let stored = [UInt8](try XCTUnwrap(LottieFrameCodec.encode(frame, frameSize: frame.count)))
        var destination = [UInt8](repeating: 0, count: frame.count)
        for index in stored.indices {
            for change in [1, 2, 4, 8, 16, 32, 64, 128, 255] as [UInt8] {
                var damaged = stored
                damaged[index] ^= change
                _ = LottieFrameCodec.decode(damaged, count: damaged.count, frameSize: frame.count, into: &destination)
                XCTAssertEqual(destination.count, frame.count)
            }
        }
        XCTAssertNil(decode(Array("bvx2".utf8) + noise(60), frameSize: frame.count))
    }

    #if compiler(>=6.4) && _endian(little)
    private let colors: [UInt32] = (1 ... 9).map { 0x8000_0000 | $0 &* 0x0013_5721 }

    private func stream(_ tail: [UInt8], padding: [UInt8] = [0, 0, 0]) -> [UInt8] {
        var out = bytes([colors[0]])
        out += [0x30 | tail[0], 5, 255] + bytes(Array(colors[1 ..< 5]))
        out += [255] + bytes(Array(colors[5 ..< 9]))
        return out + tail.dropFirst() + padding
    }

    private func pixels(_ stream: [UInt8], count: Int) -> [UInt32]? {
        guard #available(macOS 10.14.4, *) else { return nil }
        let source = ContiguousArray(stream)
        var target = ContiguousArray<UInt32>(repeating: 7, count: count)
        var span = target.mutableSpan
        guard LottiePixelStream.decode(source.span.bytes, into: &span) else { return nil }
        return Array(target)
    }

    func testCopiesAndRunsMatchAPixelByPixelModelAtEveryEnding() {
        for distance in 1 ... 9 {
            for length in 1 ... 70 {
                for rest in [0, 1, 7, 8, 9] {
                    var expected = colors
                    for _ in 0 ..< length { expected.append(expected[expected.count - distance]) }
                    expected += [UInt32](repeating: 0, count: rest)
                    var tail = [0xC0 | UInt8(min(length - 1, 15)), UInt8(distance), 0]
                    if length > 15 { tail.append(UInt8(length - 16)) }
                    if rest > 0 { tail += [0x80 | UInt8(rest - 1), 0] }
                    XCTAssertEqual(pixels(stream(tail), count: expected.count), expected, "\(distance) \(length) \(rest)")
                }
            }
        }
        XCTAssertEqual(pixels(stream([0x02]), count: 12), colors + [UInt32](repeating: colors[8], count: 3))
    }

    func testMalformedTokensAreRejected() {
        XCTAssertEqual(pixels([1, 2, 3, 4, 0, 0, 0], count: 1), [0x0403_0201])
        XCTAssertNotNil(pixels(stream([0x80, 130]), count: 10))
        XCTAssertNil(pixels(stream([0x80, 127]), count: 10), "relative distance zero")
        XCTAssertNil(pixels(stream([0x80, 1]), count: 10), "negative distance")
        XCTAssertNil(pixels(stream([0xC0, 0, 0]), count: 10), "distance zero")
        XCTAssertNil(pixels(stream([0xC0, 10, 0]), count: 10), "distance before the frame")
        XCTAssertNil(pixels(stream([0x01]), count: 10), "run after the end")
        XCTAssertNil(pixels(stream([0x80]), count: 10), "missing distance")
        XCTAssertNotNil(pixels(stream([0x00]), count: 9))
        XCTAssertNotNil(pixels(stream([0x00]), count: 10))
        XCTAssertNil(decode(stream([0x00]), frameSize: 40), "stream longer than the frame")
        XCTAssertNil(pixels(stream([0x01]), count: 9), "copy bits after the last pixel")
        XCTAssertNil(pixels([9, 8, 7, 255, 0x60, 0, 1, 2, 0, 0, 0], count: 3), "copy kind after the last pixel")
        XCTAssertNil(pixels([9, 8, 7, 255, 0xC7, 1, 0, 0, 0], count: 9), "distance that ends in the padding")
        XCTAssertNil(pixels(stream([0x00], padding: [0, 1, 0]), count: 10), "padding")
        XCTAssertNil(pixels(stream([0x00, 0]), count: 10), "trailing byte")
        XCTAssertNil(pixels(stream([0x0F] + [UInt8](repeating: 255, count: 4000)), count: 2048), "endless length")
        XCTAssertNil(pixels(bytes([1]) + [0x30] + [UInt8](repeating: 255, count: 4000), count: 2048), "endless literal count")
    }
    #endif
}
