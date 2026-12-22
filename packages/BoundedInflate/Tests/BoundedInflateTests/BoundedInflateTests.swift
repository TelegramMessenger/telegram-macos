import XCTest
import Foundation
#if os(macOS)
import zlib
#else
import Zlib
#endif
import BoundedInflate
import BoundedInflateNative

final class BoundedInflateTests: XCTestCase {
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

    func testOptionalGzipHeaderFieldsAndHeaderChecksum() throws {
        let payload = Data("payload".utf8)
        let gzip = try compress(payload)
        var header = Data([0x1f, 0x8b, 8, 2 | 4 | 8 | 16, 0, 0, 0, 0, 0, 3, 3, 0, 1, 2, 3])
        header.append(Data("name.tgs\0description\0".utf8))
        let crc = crc32(0, Array(header), uInt(header.count))
        header.append(UInt8(truncatingIfNeeded: crc))
        header.append(UInt8(truncatingIfNeeded: crc >> 8))
        let encoded = header + gzip.dropFirst(10)
        XCTAssertEqual(BoundedInflate.decompress(encoded, maximumOutputSize: payload.count), payload)
        var corrupt = encoded
        corrupt[header.count - 1] ^= 1
        XCTAssertNil(BoundedInflate.decompress(corrupt, maximumOutputSize: payload.count))
    }

    func testBoundsAndOverlapCopies() throws {
        let payload = Data(repeating: 65, count: 1024 * 1024)
        let encoded = try compress(payload)
        XCTAssertEqual(BoundedInflate.decompress(encoded, maximumOutputSize: payload.count), payload)
        XCTAssertNil(BoundedInflate.decompress(encoded, maximumOutputSize: payload.count - 1))
        XCTAssertNil(BoundedInflate.decompress(encoded, maximumOutputSize: -1))
        XCTAssertNil(BoundedInflate.decompress(encoded, maximumOutputSize: BoundedInflate.maximumOutputSize + 1))
        XCTAssertNil(BoundedInflate.decompress(Data(repeating: 0, count: BoundedInflate.maximumInputSize + 1), maximumOutputSize: 1))
    }

    func testMultipleStoredBlocksSmallWindowsAndBlockBudget() throws {
        var random = Random()
        let payload = Data((0 ..< 200000).map { _ in UInt8(truncatingIfNeeded: random.next()) })
        let stored = try compress(payload, level: 0)
        XCTAssertEqual(BoundedInflate.decompress(stored, format: .gzip, maximumOutputSize: payload.count), payload)
        for window: Int32 in 9 ... 15 {
            let encoded = try compress(payload, window: window)
            XCTAssertEqual(BoundedInflate.decompress(encoded, maximumOutputSize: payload.count), payload)
        }
        var blocks = Data()
        for _ in 0 ..< 65535 { blocks.append(contentsOf: [0, 0, 0, 255, 255]) }
        let final = Data([1, 0, 0, 255, 255])
        XCTAssertEqual(BoundedInflate.decompress(blocks + final, format: .raw, maximumOutputSize: 0), Data())
        blocks.append(contentsOf: [0, 0, 0, 255, 255])
        XCTAssertNil(BoundedInflate.decompress(blocks + final, format: .raw, maximumOutputSize: 0))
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
}
