import XCTest
import Foundation
#if os(macOS)
import zlib
#elseif !os(Windows)
import Zlib
#endif
import BoundedInflate
import BoundedInflateNative

final class BoundedInflateTests: XCTestCase {
    func testTheWrappersPassFormatsLimitsRangesAndFlags() {
        let text = Data("abc".utf8)
        let raw: [UInt8] = [1, 3, 0, 252, 255, 97, 98, 99]
        let zlib: [UInt8] = [0x78, 1] + raw + [0x02, 0x4d, 0x01, 0x27]
        let gzip: [UInt8] = [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3] + raw + [0xc2, 0x41, 0x24, 0x35, 3, 0, 0, 0]
        let streams: [(BoundedInflate.Format, NativeBoundedInflate.Format, [UInt8])] = [(.raw, .raw, raw), (.zlib, .zlib, zlib), (.gzip, .gzip, gzip), (.automatic, .automatic, zlib), (.automatic, .automatic, gzip)]
        for (format, nativeFormat, encoded) in streams {
            XCTAssertEqual(BoundedInflate.decompress(Data(encoded), format: format, maximumOutputSize: 3), text)
            XCTAssertEqual(NativeBoundedInflate.decompress(Data(encoded), format: nativeFormat, maximumOutputSize: 3), text)
            XCTAssertNil(BoundedInflate.decompress(Data(encoded), format: format, maximumOutputSize: 2))
            XCTAssertNil(NativeBoundedInflate.decompress(Data(encoded), format: nativeFormat, maximumOutputSize: 2))
            let framed = [9] + encoded + [7]
            XCTAssertEqual(BoundedInflate.decompress(framed, in: 1 ..< encoded.count + 1, format: format, maximumOutputSize: 3), Array(text))
            XCTAssertNil(BoundedInflate.decompress(framed, in: 1 ..< framed.count, format: format, maximumOutputSize: 3))
            XCTAssertEqual(BoundedInflate.decompress(framed, in: 1 ..< framed.count, format: format, maximumOutputSize: 3, allowsTrailingBytes: true), Array(text))
        }
        let damaged = [0] + raw.dropFirst() + [7]
        XCTAssertNil(BoundedInflate.decompress(damaged, in: 0 ..< damaged.count, format: .raw, maximumOutputSize: 3))
        XCTAssertEqual(BoundedInflate.decompress(damaged, in: 0 ..< damaged.count, format: .raw, maximumOutputSize: 3, keepsPartialOutput: true), Array(text))
        XCTAssertNil(BoundedInflate.decompress(raw, in: 0 ..< raw.count + 1, format: .raw, maximumOutputSize: 3))
        for limit in [-1, BoundedInflate.maximumOutputSize + 1] {
            XCTAssertNil(BoundedInflate.decompress(Data(raw), format: .raw, maximumOutputSize: limit))
            XCTAssertNil(NativeBoundedInflate.decompress(Data(raw), format: .raw, maximumOutputSize: limit))
        }
        for input in [Data(), Data(count: BoundedInflate.maximumInputSize + 1)] {
            XCTAssertNil(BoundedInflate.decompress(input, maximumOutputSize: 1))
            XCTAssertNil(NativeBoundedInflate.decompress(input, maximumOutputSize: 1))
        }
    }

#if !os(Windows)
    struct Random {
        var state: UInt64 = 0x103982ac67

        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }

    func compress(_ bytes: Data, window: Int32 = 31, level: Int32 = 6, strategy: Int32 = Z_DEFAULT_STRATEGY) throws -> Data {
        #if os(macOS)
        var stream = z_stream()
        XCTAssertEqual(deflateInit2_(&stream, level, Z_DEFLATED, window, 8, strategy, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)), Z_OK)
        defer { deflateEnd(&stream) }
        let source = CFDataCreateMutableCopy(nil, 0, bytes as CFData)!
        let output = CFDataCreateMutable(nil, 0)!
        CFDataSetLength(output, bytes.count * 2 + 1024)
        stream.next_in = CFDataGetMutableBytePtr(source)
        stream.avail_in = uInt(bytes.count)
        stream.next_out = CFDataGetMutableBytePtr(output)
        stream.avail_out = uInt(CFDataGetLength(output))
        let status = withExtendedLifetime(source) { deflate(&stream, Z_FINISH) }
        XCTAssertEqual(status, Z_STREAM_END)
        CFDataSetLength(output, Int(stream.total_out))
        return output as Data
        #else
        let input = [UInt8](bytes)
        var output = [UInt8](repeating: 0, count: bytes.count * 2 + 1024)
        var written = 0
        XCTAssertEqual(telegram_zlib_deflate(input, input.count, &output, output.count, window, level, strategy, &written), 1)
        return Data(output.prefix(written))
        #endif
    }

    func reference(_ input: Data, window: Int32 = 47, limit: Int = 1024 * 1024) -> Data? {
        #if os(macOS)
        var stream = z_stream()
        guard inflateInit2_(&stream, window, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        let source = CFDataCreateMutableCopy(nil, 0, input as CFData)!
        let output = CFDataCreateMutable(nil, 0)!
        CFDataSetLength(output, limit + 1)
        stream.next_in = CFDataGetMutableBytePtr(source)
        stream.avail_in = uInt(input.count)
        stream.next_out = CFDataGetMutableBytePtr(output)
        stream.avail_out = uInt(CFDataGetLength(output))
        let status = withExtendedLifetime(source) { inflate(&stream, Z_FINISH) }
        guard status == Z_STREAM_END, stream.avail_in == 0, stream.total_out <= limit else { return nil }
        CFDataSetLength(output, Int(stream.total_out))
        return output as Data
        #else
        let bytes = [UInt8](input)
        var output = [UInt8](repeating: 0, count: limit + 1)
        var written = 0
        guard telegram_zlib_inflate(bytes, bytes.count, &output, output.count, window, &written) == 1, written <= limit else { return nil }
        return Data(output.prefix(written))
        #endif
    }

    func testZlibEquivalenceAcrossBlocksWrappersAndStrategies() throws {
        var random = Random()
        let strategies = [Z_DEFAULT_STRATEGY, Z_FILTERED, Z_HUFFMAN_ONLY, Z_RLE, Z_FIXED]
        for iteration in 0 ..< 500 {
            let count = iteration < 10 ? iteration : Int(random.next() % 16384)
            let source = Data((0 ..< count).map { _ in UInt8(truncatingIfNeeded: random.next() % (iteration.isMultiple(of: 2) ? 11 : 256)) })
            let level = Int32(iteration % 10)
            let strategy = strategies[iteration % strategies.count]
            for (window, format): (Int32, BoundedInflate.Format) in [(31, .gzip), (15, .zlib), (-15, .raw)] {
                let compressed = try compress(source, window: window, level: level, strategy: strategy)
                XCTAssertEqual(BoundedInflate.decompress(compressed, format: format, maximumOutputSize: count), source, "iteration \(iteration), wrapper \(window)")
                let nativeFormat: NativeBoundedInflate.Format = window == 31 ? .gzip : (window == 15 ? .zlib : .raw)
                XCTAssertEqual(NativeBoundedInflate.decompress(compressed, format: nativeFormat, maximumOutputSize: count), source)
                if count > 0 {
                    XCTAssertNil(BoundedInflate.decompress(compressed, format: format, maximumOutputSize: count - 1))
                }
            }
        }
    }

    func testChecksumsOfLargestBytesAtEveryShortLengthAndAroundReductions() throws {
        for count in Array(0 ... 40) + [5551, 5552, 5553, 11103, 11104, 11105, 700_001] {
            let source = Data(repeating: 255, count: count)
            for window: Int32 in [31, 15] {
                var encoded = try compress(source, window: window)
                XCTAssertEqual(BoundedInflate.decompress(encoded, maximumOutputSize: count), source, "\(count) bytes, wrapper \(window)")
                encoded[encoded.count - (window == 31 ? 5 : 1)] ^= 1
                XCTAssertNil(BoundedInflate.decompress(encoded, maximumOutputSize: count), "\(count) bytes, wrapper \(window)")
            }
        }
    }

    func testEveryTruncationChecksumAndTrailingBytesAreRejected() throws {
        let source = Data("Telegram payload data".utf8)
        for window: Int32 in [31, 15] {
            let encoded = try compress(source, window: window)
            for end in 0 ..< encoded.count {
                XCTAssertNil(BoundedInflate.decompress(encoded.prefix(end), maximumOutputSize: 4096))
            }
            var corrupt = encoded
            corrupt[corrupt.count - 1] ^= 0x80
            XCTAssertNil(BoundedInflate.decompress(corrupt, maximumOutputSize: 4096))
            XCTAssertNil(BoundedInflate.decompress(encoded + Data([0]), maximumOutputSize: 4096))
            XCTAssertNil(BoundedInflate.decompress(encoded + encoded, maximumOutputSize: 4096))
        }
    }

    func testBoundsAndOverlapCopies() throws {
        let payload = Data(repeating: 65, count: 1024 * 1024)
        let encoded = try compress(payload)
        XCTAssertEqual(BoundedInflate.decompress(encoded, maximumOutputSize: payload.count), payload)
        XCTAssertNil(BoundedInflate.decompress(encoded, maximumOutputSize: payload.count - 1))
    }

    func testCopiesFromEveryDistanceAmongLetters() throws {
        var random = Random()
        for distances in [Array(1 ... 40), [255, 256, 257, 4095, 32767, 32768]] {
            var payload: [UInt8] = []
            for distance in distances + distances.reversed() {
                for length in [3, 4, 15, 16, 17, 31, 32, 33, 200, 258, 259, 1000] {
                    while payload.count < distance { payload.append(UInt8(truncatingIfNeeded: random.next())) }
                    for _ in 0 ..< length { payload.append(payload[payload.count - distance]) }
                    for _ in 0 ..< Int(random.next() % 9) { payload.append(UInt8(truncatingIfNeeded: random.next())) }
                }
            }
            for end in payload.count - 20 ... payload.count {
                let source = Data(payload.prefix(end))
                for (window, format): (Int32, BoundedInflate.Format) in [(31, .gzip), (15, .zlib), (-15, .raw)] {
                    let encoded = try compress(source, window: window, level: 9)
                    XCTAssertEqual(BoundedInflate.decompress(encoded, format: format, maximumOutputSize: end), source)
                    XCTAssertEqual(BoundedInflate.decompress(encoded, format: format, maximumOutputSize: 1 << 20), source)
                    XCTAssertNil(BoundedInflate.decompress(encoded, format: format, maximumOutputSize: end - 1))
                }
            }
        }
    }

    func testGzipSizeThatDiffersFromTheContentIsRejected() throws {
        for count in [0, 1, 300, 70_000] {
            let source = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 / 7) })
            let encoded = try compress(source)
            for size: UInt32 in [0, 1, UInt32(count) &- 1, UInt32(count) + 1, UInt32(count) + 300, 1 << 20, 1 << 25, .max] where size != UInt32(count) {
                let changed = encoded.dropLast(4) + (0 ..< 4).map { UInt8(truncatingIfNeeded: size >> ($0 * 8)) }
                for limit in [count, 1 << 20, BoundedInflate.maximumOutputSize] {
                    XCTAssertNil(BoundedInflate.decompress(changed, format: .gzip, maximumOutputSize: limit), "\(size) for \(count)")
                    XCTAssertNil(NativeBoundedInflate.decompress(changed, format: .gzip, maximumOutputSize: limit), "\(size) for \(count)")
                }
            }
            XCTAssertEqual(NativeBoundedInflate.decompress(encoded, format: .gzip, maximumOutputSize: 1 << 20), source)
        }
    }

    func testMultipleStoredBlocksAndSmallWindows() throws {
        var random = Random()
        let payload = Data((0 ..< 200000).map { _ in UInt8(truncatingIfNeeded: random.next()) })
        let stored = try compress(payload, level: 0)
        XCTAssertEqual(BoundedInflate.decompress(stored, format: .gzip, maximumOutputSize: payload.count), payload)
        for window: Int32 in 9 ... 15 {
            let encoded = try compress(payload, window: window)
            XCTAssertEqual(BoundedInflate.decompress(encoded, maximumOutputSize: payload.count), payload)
        }
    }

    func testFuzzedInputsNeverEscapeBoundsAndMatchZlibWhenAccepted() throws {
        var random = Random()
        let valid = try compress(Data((0 ..< 4096).map { UInt8(truncatingIfNeeded: $0) }))
        for iteration in 0 ..< 20000 {
            var bytes = iteration.isMultiple(of: 2) ? valid : Data((0 ..< Int(random.next() % 128)).map { _ in UInt8(truncatingIfNeeded: random.next()) })
            for _ in 0 ..< 1 + Int(random.next() % 4) where !bytes.isEmpty {
                bytes[Int(random.next() % UInt64(bytes.count))] ^= UInt8(truncatingIfNeeded: random.next())
            }
            let limit = Int(random.next() % 8193)
            if let decoded = BoundedInflate.decompress(bytes, maximumOutputSize: limit) {
                XCTAssertLessThanOrEqual(decoded.count, limit)
                XCTAssertEqual(decoded, reference(bytes, limit: limit))
            }
            if let decoded = BoundedInflate.decompress(bytes, format: .raw, maximumOutputSize: limit) {
                XCTAssertLessThanOrEqual(decoded.count, limit)
                XCTAssertEqual(decoded, reference(bytes, window: -15, limit: limit))
            }
        }
    }

    func testNativeServerInflationBoundsAndStreams() throws {
        XCTAssertNil(NativeBoundedInflate.decompress(Data(), maximumOutputSize: 0))
        XCTAssertNil(NativeBoundedInflate.decompress(Data(count: BoundedInflate.maximumInputSize + 1), maximumOutputSize: 1))
        for count in [0, 1, 8192, 65536, 1024 * 1024] {
            let source = Data(repeating: 42, count: count)
            for (window, format): (Int32, NativeBoundedInflate.Format) in [(31, .gzip), (15, .zlib), (-15, .raw)] {
                let encoded = try compress(source, window: window)
                XCTAssertEqual(NativeBoundedInflate.decompress(encoded, format: format, maximumOutputSize: count), source)
                if count > 0 {
                    XCTAssertNil(NativeBoundedInflate.decompress(encoded, format: format, maximumOutputSize: count - 1))
                }
                XCTAssertNil(NativeBoundedInflate.decompress(encoded + encoded, format: format, maximumOutputSize: count))
                XCTAssertNil(NativeBoundedInflate.decompress(encoded + Data([0]), format: format, maximumOutputSize: count))
                XCTAssertNil(NativeBoundedInflate.decompress(encoded.dropLast(), format: format, maximumOutputSize: count))
            }
        }
    }

    func testNativeGrowingInflateBoundsAndTrailingBytes() throws {
        let count = 512 * 1024
        let source = Data((0 ..< count).map { UInt8(($0 * 13 + ($0 >> 3)) & 0x7f) })
        for (window, format): (Int32, NativeBoundedInflate.Format) in [(15, .zlib), (31, .gzip), (-15, .raw)] {
            let encoded = try compress(source, window: window)
            XCTAssertLessThan(encoded.count, 8192)
            XCTAssertEqual(NativeBoundedInflate.decompress(encoded, format: format, maximumOutputSize: 4 * 1024 * 1024), source)
            XCTAssertEqual(NativeBoundedInflate.decompress(encoded, format: format, maximumOutputSize: count), source)
            XCTAssertNil(NativeBoundedInflate.decompress(encoded, format: format, maximumOutputSize: count - 1))
            XCTAssertNil(NativeBoundedInflate.decompress(encoded + Data([0]), format: format, maximumOutputSize: 4 * 1024 * 1024))
        }
    }

    func testBenchmark() throws {
        for count in [8192, 65536, 1024 * 1024] {
            let source = Data((0 ..< count).map { UInt8(truncatingIfNeeded: ($0 * 13) ^ ($0 / 51)) })
            let compressed = try compress(source)
            let iterations = 20
            let swiftStart = Date().timeIntervalSince1970
            for _ in 0 ..< iterations {
                XCTAssertEqual(BoundedInflate.decompress(compressed, format: .gzip, maximumOutputSize: count), source)
            }
            let swiftTime = (Date().timeIntervalSince1970 - swiftStart) * 1000 / Double(iterations)
            let nativeStart = Date().timeIntervalSince1970
            for _ in 0 ..< iterations {
                XCTAssertEqual(NativeBoundedInflate.decompress(compressed, format: .gzip, maximumOutputSize: count), source)
            }
            let nativeTime = (Date().timeIntervalSince1970 - nativeStart) * 1000 / Double(iterations)
            let zlibStart = Date().timeIntervalSince1970
            for _ in 0 ..< iterations {
                XCTAssertEqual(reference(compressed, limit: count), source)
            }
            let zlibTime = (Date().timeIntervalSince1970 - zlibStart) * 1000 / Double(iterations)
            print("inflate benchmark output=\(count) compressed=\(compressed.count) swift_ms=\(swiftTime) sandbox_native_ms=\(nativeTime) zlib_ms=\(zlibTime)")
        }
    }
#endif
}
