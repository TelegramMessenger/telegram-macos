#if compiler(>=6.4) && _endian(little)
import XCTest
@testable import LottieFrameStorage

@available(macOS 10.14.4, *)
struct LottieFrameMaker {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func next(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(truncatingIfNeeded: (state &* 0x2545_F491_4F6C_DD1D) >> 33) % limit
    }

    private mutating func color() -> UInt32 { UInt32(truncatingIfNeeded: next(1 << 24)) | UInt32([255, 255, 254, 128, 1, 0][next(6)]) << 24 }

    private func scaled(_ color: UInt32, _ alpha: UInt32) -> UInt32 {
        (0 ..< 4).reduce(0) { $0 | (((color >> UInt32($1 * 8) & 255) * alpha + 127) / 255) << UInt32($1 * 8) }
    }

    private mutating func length() -> Int {
        [1, 2, 3, 4, 5, 15, 16, 17, 18, 63, 64, 65, 66, 270, 271, 272, 526, 527, 1 + next(8), 1 + next(80), 1 + next(900)][next(21)]
    }

    mutating func frame(_ count: Int) -> [UInt32] {
        var pixels = [color()]
        let palette = (0 ..< 1 + next(6)).map { _ in color() }, styles = 1 + next(8)
        var last = 1
        while pixels.count < count {
            let length = length(), end = min(count, pixels.count + length)
            switch next(styles) {
            case 0:
                let pixel = [0, pixels.last!, palette[next(palette.count)]][next(3)]
                while pixels.count < end { pixels.append(pixel) }
            case 1:
                let near = max(1, last + [-129, -128, -127, -1, 0, 1, 126, 127, 128, 129][next(10)])
                last = min(pixels.count, [near, near, 1 + next(8), 1 + next(700), 65535, 65536, 1 + next(pixels.count)][next(7)])
                while pixels.count < end { pixels.append(pixels[pixels.count - last]) }
            case 2:
                let base = palette[0] | 0xFF00_0000
                pixels.append(base)
                while pixels.count < end { pixels.append(scaled(base, UInt32(next(256)))) }
            case 3:
                while pixels.count < end {
                    let left = pixels.last!
                    pixels.append((0 ..< 4).reduce(UInt32(0)) { $0 | ((left >> UInt32($1 * 8) &+ UInt32(next(17)) &- 8) & 255) << UInt32($1 * 8) })
                }
            case 4:
                while pixels.count < end { pixels.append(palette[next(palette.count)]) }
            case 5:
                while pixels.count < end { pixels.append(pixels.last! & 0xFF00_0000 | UInt32(next(1 << 24))) }
            case 6:
                for _ in 0 ..< 4 where pixels.count < end { pixels.append(color()) }
            default:
                while pixels.count < end { pixels.append(UInt32(next(1 << 31)) << 1 | UInt32(next(2))) }
            }
        }
        return Array(pixels.prefix(count))
    }
}

@available(macOS 10.14.4, *)
final class LottiePixelEncoderTests: XCTestCase {
    private func assertSameBytes(_ frame: [UInt32], _ message: @autoclosure () -> String = "", line: UInt = #line) {
        let pixels = ContiguousArray(frame), stored = LottiePixelStream.encode(pixels.span)
        guard stored != LottieReferenceEncoder.encode(pixels.span) else { return }
        XCTFail("other bytes for \(pixels.count) pixels \(message())", line: line)
    }

    func testRandomFramesKeepTheirBytes() {
        for seed in 1 ... 1500 as ClosedRange<UInt64> {
            var maker = LottieFrameMaker(seed: seed)
            assertSameBytes(maker.frame([1 + maker.next(12), 1 + maker.next(300), 1 + maker.next(5000)][maker.next(3)]), "seed \(seed)")
        }
    }

    func testFramesWithFarCopiesKeepTheirBytes() {
        for seed in 1 ... 3 as ClosedRange<UInt64> {
            var maker = LottieFrameMaker(seed: seed)
            assertSameBytes(maker.frame(150_000 + maker.next(9)), "seed \(seed)")
        }
    }

    func testRunsAndLiteralsOfEveryLengthKeepTheirBytes() {
        var maker = LottieFrameMaker(seed: 7)
        let noise: [UInt32] = (0 ..< 600).map { _ in UInt32(maker.next(1 << 31)) << 1 | 1 }
        for length in Array(0 ... 290) + Array(505 ... 530) {
            for (before, after) in [(1, 0), (1, 1), (2, 5)] {
                let head = Array(noise[..<before]), tail = Array(noise[(600 - after)...])
                assertSameBytes(head + noise[10 ..< 10 + length] + [UInt32](repeating: 0, count: after), "literals \(length)")
                for pixel in [0, 0xFF12_3456, head[before - 1]] {
                    assertSameBytes(head + [UInt32](repeating: pixel, count: length) + tail, "run \(length)")
                }
            }
            let copy: [UInt32] = (0 ..< 20 + length).map { noise[$0 % 20] }
            assertSameBytes(copy + noise[30 ..< 32], "copy \(length)")
        }
    }

    func testCopiesFromTheFirstPixelAreFoundWhenItsPlaceIsForgotten() {
        func slot(_ first: UInt32, _ second: UInt32) -> UInt64 { ((UInt64(first) | UInt64(second) << 32) &* 0x9E37_79B9_7F4A_7C15) >> 52 }
        let a: UInt32 = 0x5011_2233, b: UInt32 = 0x90C0_4080
        let others = (0x4000_0000 ..< 0x4010_0000 as Range<UInt32>).filter { slot(0xA0F0_1070, $0) == slot(a, b) }
        for (first, second) in zip(others, others.dropFirst()) {
            assertSameBytes([a, b, 0xA0F0_1070, first, 0xA0F0_1070, second, a, a, b, 0x2001_0203])
        }
    }

    func testNoiseGrowsTheStreamAndKeepsItsBytes() {
        var maker = LottieFrameMaker(seed: 9)
        for count in [1, 2, 3, 63, 64, 65, 4096, 60_000] {
            assertSameBytes((0 ..< count).map { _ in UInt32(maker.next(1 << 31)) << 1 | UInt32(maker.next(2)) })
        }
        XCTAssertEqual(LottiePixelStream.encode(ContiguousArray<UInt32>().span), [])
    }
}
#endif
