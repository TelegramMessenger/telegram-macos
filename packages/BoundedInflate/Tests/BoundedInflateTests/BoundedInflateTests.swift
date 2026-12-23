import XCTest
import Foundation
#if os(macOS)
import zlib
#elseif !os(Windows)
import Zlib
#endif
import BoundedInflate
import BoundedInflateNative

#if os(Windows)
final class BoundedInflateTests: XCTestCase {
    private static func hex(_ value: String) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(value.count / 2)
        var index = value.startIndex
        while index < value.endIndex {
            let next = value.index(index, offsetBy: 2)
            bytes.append(UInt8(value[index..<next], radix: 16) ?? 0)
            index = next
        }
        return Data(bytes)
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
            }
        }
        return ~crc
    }

    private static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return (b << 16) | a
    }

    private static func storedRaw(_ data: Data) -> Data {
        var out = Data()
        if data.isEmpty {
            out.append(contentsOf: [1, 0, 0, 255, 255])
            return out
        }
        var offset = data.startIndex
        while offset < data.endIndex {
            let remaining = data.distance(from: offset, to: data.endIndex)
            let chunk = min(remaining, 65535)
            let end = data.index(offset, offsetBy: chunk)
            let isFinal: UInt8 = end == data.endIndex ? 1 : 0
            let length = UInt16(chunk)
            let complement = ~length
            out.append(isFinal)
            out.append(UInt8(truncatingIfNeeded: length))
            out.append(UInt8(truncatingIfNeeded: length >> 8))
            out.append(UInt8(truncatingIfNeeded: complement))
            out.append(UInt8(truncatingIfNeeded: complement >> 8))
            out.append(data[offset..<end])
            offset = end
        }
        return out
    }

    private static func storedZlib(_ data: Data) -> Data {
        var out = Data([0x78, 0x01])
        out.append(storedRaw(data))
        let checksum = adler32(data)
        out.append(UInt8(truncatingIfNeeded: checksum >> 24))
        out.append(UInt8(truncatingIfNeeded: checksum >> 16))
        out.append(UInt8(truncatingIfNeeded: checksum >> 8))
        out.append(UInt8(truncatingIfNeeded: checksum))
        return out
    }

    private static func storedGzip(_ data: Data) -> Data {
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3])
        out.append(storedRaw(data))
        let checksum = crc32(data)
        let size = UInt32(truncatingIfNeeded: data.count)
        for shift in stride(from: 0, through: 24, by: 8) {
            out.append(UInt8(truncatingIfNeeded: checksum >> shift))
        }
        for shift in stride(from: 0, through: 24, by: 8) {
            out.append(UInt8(truncatingIfNeeded: size >> shift))
        }
        return out
    }

    func testStoredFixedAndDynamicHuffmanStreamsAcrossFormats() {
        let fixedPayload = Data((String(repeating: "Telegram bounded inflate fixed huffman payload! ", count: 4)).utf8)
        let fixedVectors: [(BoundedInflate.Format, NativeBoundedInflate.Format, Data)] = [
            (.raw, .raw, Self.hex("0b49cd494d2f4acc5548ca2fcd4b494d51c8cc4bcb492c495548cbac00f2324ad3d27213f3140a122b73f2135314154206997a00")),
            (.zlib, .zlib, Self.hex("78010b49cd494d2f4acc5548ca2fcd4b494d51c8cc4bcb492c495548cbac00f2324ad3d27213f3140a122b73f2135314154206997a00dcee46d5")),
            (.gzip, .gzip, Self.hex("1f8b080000000000040a0b49cd494d2f4acc5548ca2fcd4b494d51c8cc4bcb492c495548cbac00f2324ad3d27213f3140a122b73f2135314154206997a00e5b5ba43c0000000")),
        ]
        for (format, nativeFormat, encoded) in fixedVectors {
            XCTAssertEqual(BoundedInflate.decompress(encoded, format: format, maximumOutputSize: fixedPayload.count), fixedPayload)
            XCTAssertEqual(NativeBoundedInflate.decompress(encoded, format: nativeFormat, maximumOutputSize: fixedPayload.count), fixedPayload)
            XCTAssertNil(BoundedInflate.decompress(encoded, format: format, maximumOutputSize: fixedPayload.count - 1))
            XCTAssertNil(NativeBoundedInflate.decompress(encoded, format: nativeFormat, maximumOutputSize: fixedPayload.count - 1))
        }

        let dynamicPayload = Data((String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 5) + String(repeating: "Telegram bounded inflate verifies dynamic Huffman trees, sliding window backreferences, and strict output limits across gzip, zlib, and raw streams. ", count: 4)).utf8)
        let dynamicVectors: [(BoundedInflate.Format, NativeBoundedInflate.Format, Data)] = [
            (.raw, .raw, Self.hex("edcec111c2300c05d1567e010c7550000dc8b61c446c39483621a99e3054c10ce77d87bdde188f217146b0b62a727be13eeae2684f36f42317da37a4369d71fd45cc8527a38ad086264e10cd853ae3a092851d6953aa1271193957527463f613bc48129db08aa6b622509c8d331b6bfc64d204ef26b1a38dbe8c8e2255ba83a235774cbb2c27ec45c2d71aad1fcf54fd3ff5e3536f")),
            (.zlib, .zlib, Self.hex("789cedcec111c2300c05d1567e010c7550000dc8b61c446c39483621a99e3054c10ce77d87bdde188f217146b0b62a727be13eeae2684f36f42317da37a4369d71fd45cc8527a38ad086264e10cd853ae3a092851d6953aa1271193957527463f613bc48129db08aa6b622509c8d331b6bfc64d204ef26b1a38dbe8c8e2255ba83a235774cbb2c27ec45c2d71aad1fcf54fd3ff5e3536f48232d9f")),
            (.gzip, .gzip, Self.hex("1f8b080000000000000aedcec111c2300c05d1567e010c7550000dc8b61c446c39483621a99e3054c10ce77d87bdde188f217146b0b62a727be13eeae2684f36f42317da37a4369d71fd45cc8527a38ad086264e10cd853ae3a092851d6953aa1271193957527463f613bc48129db08aa6b622509c8d331b6bfc64d204ef26b1a38dbe8c8e2255ba83a235774cbb2c27ec45c2d71aad1fcf54fd3ff5e3536fe817d8f735030000")),
        ]
        for (format, nativeFormat, encoded) in dynamicVectors {
            XCTAssertEqual(BoundedInflate.decompress(encoded, format: format, maximumOutputSize: dynamicPayload.count), dynamicPayload)
            XCTAssertEqual(NativeBoundedInflate.decompress(encoded, format: nativeFormat, maximumOutputSize: dynamicPayload.count), dynamicPayload)
            if format != .raw {
                XCTAssertEqual(BoundedInflate.decompress(encoded, format: .automatic, maximumOutputSize: dynamicPayload.count), dynamicPayload)
                XCTAssertEqual(NativeBoundedInflate.decompress(encoded, format: .automatic, maximumOutputSize: dynamicPayload.count), dynamicPayload)
            }
        }
    }

    func testEveryTruncationChecksumTrailingBytesAndHeaderCRC() {
        let payload = Data("Telegram payload data".utf8)
        for encoded in [Self.storedGzip(payload), Self.storedZlib(payload)] {
            for end in 0 ..< encoded.count {
                XCTAssertNil(BoundedInflate.decompress(encoded.prefix(end), maximumOutputSize: 4096))
                XCTAssertNil(NativeBoundedInflate.decompress(encoded.prefix(end), maximumOutputSize: 4096))
            }
            var corrupt = encoded
            corrupt[corrupt.count - 1] ^= 0x80
            XCTAssertNil(BoundedInflate.decompress(corrupt, maximumOutputSize: 4096))
            XCTAssertNil(NativeBoundedInflate.decompress(corrupt, maximumOutputSize: 4096))
            XCTAssertNil(BoundedInflate.decompress(encoded + Data([0]), maximumOutputSize: 4096))
            XCTAssertNil(BoundedInflate.decompress(encoded + encoded, maximumOutputSize: 4096))
        }

        let gzip = Self.storedGzip(payload)
        var header = Data([0x1f, 0x8b, 8, 2 | 4 | 8 | 16, 0, 0, 0, 0, 0, 3, 3, 0, 1, 2, 3])
        header.append(Data("name.tgs\0description\0".utf8))
        let crc = Self.crc32(header)
        header.append(UInt8(truncatingIfNeeded: crc))
        header.append(UInt8(truncatingIfNeeded: crc >> 8))
        let encoded = header + gzip.dropFirst(10)
        XCTAssertEqual(BoundedInflate.decompress(encoded, maximumOutputSize: payload.count), payload)
        XCTAssertEqual(NativeBoundedInflate.decompress(encoded, maximumOutputSize: payload.count), payload)
        var corruptHeader = encoded
        corruptHeader[header.count - 1] ^= 1
        XCTAssertNil(BoundedInflate.decompress(corruptHeader, maximumOutputSize: payload.count))
    }

    func testMultiBlockBoundsAndBlockBudget() {
        let payload = Data((0 ..< 140_000).map { UInt8(truncatingIfNeeded: ($0 * 13) ^ ($0 / 51)) })
        for (format, encoded) in [(NativeBoundedInflate.Format.gzip, Self.storedGzip(payload)), (.zlib, Self.storedZlib(payload)), (.raw, Self.storedRaw(payload))] {
            XCTAssertEqual(NativeBoundedInflate.decompress(encoded, format: format, maximumOutputSize: payload.count), payload)
            XCTAssertNil(NativeBoundedInflate.decompress(encoded, format: format, maximumOutputSize: payload.count - 1))
        }
        XCTAssertNil(NativeBoundedInflate.decompress(Data(), maximumOutputSize: 0))
        XCTAssertNil(NativeBoundedInflate.decompress(Data(count: BoundedInflate.maximumInputSize + 1), maximumOutputSize: 1))
        XCTAssertNil(BoundedInflate.decompress(Self.storedGzip(Data([1])), maximumOutputSize: -1))
        XCTAssertNil(BoundedInflate.decompress(Self.storedGzip(Data([1])), maximumOutputSize: BoundedInflate.maximumOutputSize + 1))

        var blocks = Data()
        for _ in 0 ..< 65535 { blocks.append(contentsOf: [0, 0, 0, 255, 255]) }
        let final = Data([1, 0, 0, 255, 255])
        XCTAssertEqual(BoundedInflate.decompress(blocks + final, format: .raw, maximumOutputSize: 0), Data())
        blocks.append(contentsOf: [0, 0, 0, 255, 255])
        XCTAssertNil(BoundedInflate.decompress(blocks + final, format: .raw, maximumOutputSize: 0))
    }
}
#else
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
#endif
