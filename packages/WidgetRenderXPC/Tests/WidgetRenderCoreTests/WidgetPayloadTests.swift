import XCTest
import WidgetRenderContract
import WidgetRenderCore

final class WidgetPayloadTests: XCTestCase {
    private let html = "<div class='widget'><p>first display</p><p>first display</p></div><script>document.body.dataset.ready='yes'</script>"
    private let gzip = "H4sIAAAAAAACE23LMQ6AIAxA0auwscEFCneptJomKIRWDbfXwdH1530guVypqJr8LbSx+Qw9rzLUHIn2ihNi/2/xnTNoGdItUyvnzoeFpdEMhIbKFgYjzeQnq4f4yQcxrxC6dAAAAA=="
    private let zlib = "eNptyzEOgCAMQNGrsLHBBQp3qbSaJiiEVg2318HR9ed9ILlcqaia/C20sfkMPa8y1ByJ9ooTYv9v8Z0zaBnSLVMr586HhaXRDISGyhYGI83kJ6uH+MkHki0qLA=="

    private func repeated(_ count: Int, checksum: UInt32) -> Data {
        var bytes: [UInt8] = [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3]
        var current: UInt8 = 0
        var filled = 0
        func write(_ code: Int, _ length: Int) {
            for shift in (0 ..< length).reversed() {
                current |= UInt8((code >> shift) & 1) << filled
                filled += 1
                if filled == 8 {
                    bytes.append(current)
                    current = 0
                    filled = 0
                }
            }
        }
        write(0b110, 3)
        for _ in 0 ..< 1 + (count - 1) % 258 { write(0x30 + 97, 8) }
        for _ in 0 ..< (count - 1) / 258 { write(0b11000101_00000, 13) }
        write(0, 7)
        if filled > 0 { bytes.append(current) }
        for value in [checksum, UInt32(count)] {
            for shift in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8(truncatingIfNeeded: value >> UInt32(shift))) }
        }
        return Data(bytes)
    }

    func testCompressedWidgetRoundTrip() throws {
        let gzip = try XCTUnwrap(Data(base64Encoded: self.gzip)), zlib = try XCTUnwrap(Data(base64Encoded: self.zlib))
        for gzipOnly in [false, true] { XCTAssertEqual(WidgetPayload.decode(gzip, gzipOnly: gzipOnly), html) }
        XCTAssertEqual(WidgetPayload.decode(zlib, gzipOnly: false), html)
        XCTAssertNil(WidgetPayload.decode(zlib, gzipOnly: true))
    }

    func testTruncatedAndCorruptPayloadsAreRejected() throws {
        let gzip = try XCTUnwrap(Data(base64Encoded: self.gzip))
        for count in 0 ..< gzip.count { XCTAssertNil(WidgetPayload.decode(gzip.prefix(count), gzipOnly: true), "\(count) bytes") }
        var corrupt = gzip
        corrupt[corrupt.count - 8] ^= 1
        XCTAssertNil(WidgetPayload.decode(corrupt, gzipOnly: true))
        XCTAssertNil(WidgetPayload.decode(gzip + gzip, gzipOnly: true))
    }

    func testCompressedAndExpandedBytesAreCapped() {
        let limit = WidgetRenderLimits.maxPayloadBytes
        XCTAssertEqual(WidgetPayload.decode(repeated(1000, checksum: 0x9a38da03), gzipOnly: true), String(repeating: "a", count: 1000))
        XCTAssertEqual(WidgetPayload.decode(repeated(limit, checksum: 0x48fa5577), gzipOnly: true)?.utf8.count, limit)
        XCTAssertNil(WidgetPayload.decode(repeated(limit + 1, checksum: 0x269ea089), gzipOnly: true))
        XCTAssertNil(WidgetPayload.decode(Data(count: limit + 1), gzipOnly: false))
    }
}
