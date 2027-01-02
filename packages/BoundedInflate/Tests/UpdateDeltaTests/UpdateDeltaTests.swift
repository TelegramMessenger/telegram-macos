import ContentDigest
import XCTest
@testable import UpdateDelta

final class UpdateDeltaTests: XCTestCase {
    private static func offset(_ value: Int) -> [UInt8] {
        var bytes = (0 ..< 8).map { UInt8(truncatingIfNeeded: value.magnitude >> ($0 * 8)) }
        if value < 0 { bytes[7] |= 0x80 }
        return bytes
    }

    private static func patch(size: Int, controls: [(Int, Int, Int)], difference: [UInt8], extra: [UInt8]) -> [UInt8] {
        let control = controls.flatMap { offset($0.0) + offset($0.1) + offset($0.2) }
        return Array("BSDIFN40".utf8) + offset(control.count) + offset(difference.count) + offset(size) + control + difference + extra
    }

    private static func stored(_ bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = [0x78, 0x01, 1, UInt8(bytes.count & 255), UInt8(bytes.count >> 8), UInt8(~bytes.count & 255), UInt8(~bytes.count >> 8 & 255)] + bytes
        var first: UInt32 = 1, second: UInt32 = 0
        for byte in bytes {
            first = (first + UInt32(byte)) % 65521
            second = (second + first) % 65521
        }
        return output + [UInt8(second >> 8), UInt8(second & 255), UInt8(first >> 8), UInt8(first & 255)]
    }

    private static func archive(_ files: String, heap: [UInt8] = []) -> [UInt8] {
        let hash = String(repeating: "a", count: 40)
        let table = Array(("<xar><subdoc subdoc_name=\"binary-delta-attributes\"><major-version>2</major-version><before-tree-sha1>\(hash)</before-tree-sha1><after-tree-sha1>\(hash)</after-tree-sha1></subdoc><toc>" + files + "</toc></xar>").utf8)
        let packed = stored(table)
        func big(_ value: Int, _ count: Int) -> [UInt8] { (0 ..< count).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        return Array("xar!".utf8) + big(28, 2) + big(1, 2) + big(packed.count, 8) + big(table.count, 8) + big(0, 4) + packed + heap
    }

    private static func open(_ bytes: [UInt8]) throws -> DeltaArchive {
        try DeltaArchive(bytes) { style, bytes, range in
            style == .sha256 ? Array(SHA256Digest.hash(Array(bytes[range]))) : []
        }
    }

    func testPatchBridgeAppliesAndRejectsInvalidInput() throws {
        let old = Array("0123456789".utf8)
        let raw = Self.patch(size: 9, controls: [(3, 2, 4), (4, 0, 0)], difference: [0, 0, 1, 0, 0, 0, 0], extra: Array("ab".utf8))
        var output: [UInt8] = []
        try BinaryPatch(raw, maximumSize: 100).apply(to: old) { output += $0[..<$1] }
        XCTAssertEqual(output, Array("013ab789".utf8) + [0])
        var parts = 0
        XCTAssertThrowsError(try BinaryPatch(raw, maximumSize: 100).apply(to: old) { _, _ in parts += 1; throw BinaryPatch.Damaged() })
        XCTAssertEqual(parts, 1)
        XCTAssertThrowsError(try BinaryPatch(raw, maximumSize: 8))
        XCTAssertThrowsError(try BinaryPatch(raw, maximumSize: -1))
    }

    func testArchiveBridgeDecodesEntriesAndChecksDigests() throws {
        let data = Array("plain".utf8), hash = String(decoding: DeltaChecksum.hexadecimal(Array(SHA256Digest.hash(data))), as: UTF8.self)
        let files = "<file><name>a</name><type>file</type><extract/><data><length>5</length><offset>0</offset><size>5</size><extracted-checksum style=\"sha256\">\(hash)</extracted-checksum></data></file>"
        let archive = try Self.open(Self.archive(files, heap: data))
        XCTAssertEqual(archive.entries.map { String(decoding: $0.path, as: UTF8.self) }, ["a"])
        XCTAssertEqual(try archive.contents(of: archive.entries[0]), data)
        let changed = try Self.open(Self.archive(files, heap: Array("plaim".utf8)))
        XCTAssertThrowsError(try changed.contents(of: changed.entries[0])) { XCTAssertEqual(($0 as? DeltaFailure)?.text, "a doesn't match its checksum") }
        XCTAssertThrowsError(try Self.open(Array("bad".utf8))) { XCTAssertEqual(($0 as? DeltaFailure)?.text, "the delta is not a xar archive") }
    }
}
