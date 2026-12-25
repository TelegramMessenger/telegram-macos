import ContentDigest
import XCTest
@testable import UpdateDelta

final class UpdateDeltaTests: XCTestCase {
    private static let hello = "425a6839314159265359c1c080e2000001410000100244a00030cd00c3462997177245385090c1c080e2"

    private static func hex(_ text: String) -> [UInt8] {
        let digits = text.compactMap { $0.hexDigitValue }
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) }
    }

    private static func offset(_ value: Int) -> [UInt8] {
        var bytes = (0 ..< 8).map { UInt8(truncatingIfNeeded: value.magnitude >> ($0 * 8)) }
        if value < 0 { bytes[7] |= 0x80 }
        return bytes
    }

    private static func patch(size: Int, controls: [(Int, Int, Int)], difference: [UInt8], extra: [UInt8], controlSize: Int? = nil, differenceSize: Int? = nil) -> [UInt8] {
        let control = controls.flatMap { offset($0.0) + offset($0.1) + offset($0.2) }
        return Array("BSDIFN40".utf8) + offset(controlSize ?? control.count) + offset(differenceSize ?? difference.count) + offset(size) + control + difference + extra
    }

    private static func apply(_ patch: [UInt8], to old: [UInt8], maximumSize: Int = 1 << 30) -> [UInt8]? {
        var output: [UInt8] = []
        guard var patch = try? BinaryPatch(patch, maximumSize: maximumSize), (try? patch.apply(to: old) { output += $0[..<$1] }) != nil else { return nil }
        return output
    }

    private static func stored(_ bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = [0x78, 0x01], index = 0
        repeat {
            let count = min(bytes.count - index, 65535)
            output += [index + count == bytes.count ? 1 : 0, UInt8(count & 255), UInt8(count >> 8), UInt8(~count & 255), UInt8(~count >> 8 & 255)]
            output += bytes[index ..< index + count]
            index += count
        } while index < bytes.count
        var first: UInt32 = 1, second: UInt32 = 0
        for byte in bytes {
            first = (first + UInt32(byte)) % 65521
            second = (second + first) % 65521
        }
        return output + [UInt8(second >> 8), UInt8(second & 255), UInt8(first >> 8), UInt8(first & 255)]
    }

    private static func archive(_ files: String, attributes: String = "<major-version>2</major-version>", heap: [UInt8] = [], before: String = "") -> [UInt8] {
        let hash = String(repeating: "a", count: 40)
        let table = before + "<xar><subdoc subdoc_name=\"binary-delta-attributes\">" + attributes + "<before-tree-sha1>\(hash)</before-tree-sha1><after-tree-sha1> \(hash)\n</after-tree-sha1></subdoc><toc>" + files + "</toc></xar>"
        return archive(table: Array(table.utf8), heap: heap)
    }

    private static func archive(table: [UInt8], heap: [UInt8] = []) -> [UInt8] {
        let packed = stored(table)
        func big(_ value: Int, _ count: Int) -> [UInt8] { (0 ..< count).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        return Array("xar!".utf8) + big(28, 2) + big(1, 2) + big(packed.count, 8) + big(table.count, 8) + big(0, 4) + packed + heap
    }

    private static func open(_ bytes: [UInt8], limits: DeltaLimits = DeltaLimits()) throws -> DeltaArchive {
        try DeltaArchive(bytes, limits: limits) { style, bytes, range in
            style == .sha256 ? Array(SHA256Digest.hash(Array(bytes[range]))) : []
        }
    }

    private func message(_ files: String, attributes: String = "<major-version>2</major-version>", limits: DeltaLimits = DeltaLimits()) -> String? {
        do {
            _ = try Self.open(Self.archive(files, attributes: attributes), limits: limits)
            return nil
        } catch {
            return (error as? DeltaFailure)?.text
        }
    }

    func testBzip2ReadsInAnyPieces() throws {
        let packed = Self.hex(Self.hello)
        for piece in 1 ... 6 {
            var decoder = try Bzip2Decoder(packed, in: 0 ..< packed.count), output = [UInt8](repeating: 0, count: 6)
            for start in stride(from: 0, to: 6, by: piece) { try decoder.read(into: &output, at: start, count: min(piece, 6 - start)) }
            try decoder.finish()
            XCTAssertEqual(output, Array("hello\n".utf8))
        }
    }

    func testDamagedBzip2IsRefused() {
        let packed = Self.hex(Self.hello)
        func decode(_ bytes: [UInt8]) -> [UInt8]? {
            var output = [UInt8](repeating: 0, count: 6)
            guard var decoder = try? Bzip2Decoder(bytes, in: 0 ..< bytes.count), (try? decoder.read(into: &output, at: 0, count: 6)) != nil, (try? decoder.finish()) != nil else { return nil }
            return output
        }
        XCTAssertNotNil(decode(packed))
        for count in 0 ..< packed.count { XCTAssertNil(decode(Array(packed[..<count]))) }
        for index in 0 ..< packed.count * 8 - 8 {
            var damaged = packed
            damaged[index / 8] ^= 0x80 >> (index % 8)
            if let output = decode(damaged) { XCTAssertEqual(output, Array("hello\n".utf8), "\(index)") }
        }
    }

    func testPatchesAddCopyAndSeek() {
        let old = Array("0123456789".utf8)
        let patch = Self.patch(size: 9, controls: [(3, 2, 4), (4, 0, 0)], difference: [0, 0, 1, 0, 0, 0, 0], extra: Array("ab".utf8))
        XCTAssertEqual(Self.apply(patch, to: old), Array("013ab789".utf8) + [0])
        XCTAssertEqual(Self.apply(Self.patch(size: 0, controls: [], difference: [], extra: []), to: old), [])
    }

    func testAPatchLongerThanAPartIsWrittenWhole() {
        let old = (0 ..< 3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }
        let patch = Self.patch(size: old.count + 5, controls: [(old.count, 5, 0)], difference: Array(repeating: 1, count: old.count), extra: Array("tail!".utf8))
        XCTAssertEqual(Self.apply(patch, to: old), old.map { $0 &+ 1 } + Array("tail!".utf8))
    }

    func testDamagedPatchesAreRefused() {
        let old = [UInt8](repeating: 7, count: 100), zeros = [UInt8](repeating: 0, count: 4096)
        let refused: [[UInt8]] = [
            [], Array("BSDIFF40".utf8),
            Self.patch(size: 64, controls: [(-16, 0, 0)], difference: zeros, extra: []),
            Self.patch(size: 64, controls: [(8, -16, 0)], difference: zeros, extra: zeros),
            Self.patch(size: 16, controls: [(17, 0, 0)], difference: zeros, extra: []),
            Self.patch(size: 16, controls: [(8, 9, 0)], difference: zeros, extra: zeros),
            Self.patch(size: 16, controls: [(8, 0, 0)], difference: zeros, extra: []),
            Self.patch(size: 16, controls: [(1, 0, .max), (1, 0, 0)], difference: zeros, extra: []),
            Self.patch(size: 16, controls: [(0, 0, -.max), (0, 0, -.max)], difference: zeros, extra: []),
            Self.patch(size: 16, controls: [(16, 0, 0)], difference: [1], extra: []),
            Self.patch(size: 16, controls: [(16, 0, 0)], difference: zeros, extra: [], controlSize: .max),
            Self.patch(size: 16, controls: [(16, 0, 0)], difference: zeros, extra: [], differenceSize: .max),
            Self.patch(size: 16, controls: [(16, 0, 0)], difference: zeros, extra: [], controlSize: -1),
            Self.patch(size: -1, controls: [], difference: [], extra: []),
            Self.patch(size: 101, controls: [(101, 0, 0)], difference: zeros, extra: []),
        ]
        for (index, patch) in refused.enumerated() { XCTAssertNil(Self.apply(patch, to: old, maximumSize: 100), "\(index)") }
    }

    func testEntriesKeepTheirOrderAndFields() throws {
        let data = Array("plain".utf8), hash = String(decoding: DeltaChecksum.hexadecimal(Array(SHA256Digest.hash(data))), as: UTF8.self)
        let files = """
        <file id="1"><name>Contents</name><type>directory</type><mode>0755</mode>
          <file id="2"><type> file </type><extract>true</extract><mode>0644</mode><name enctype="base64">YSBi</name>
            <data><length>5</length><offset>2</offset><size>5</size><extracted-checksum style="sha256">\(hash)</extracted-checksum></data></file>
          <file id="3"><name>a&amp;&#x62;<![CDATA[<c>]]></name><type>symlink</type><extract/><link>../x</link></file>
          <file id="4"><name>gone</name><type>file</type><delete>true</delete></file>
          <file id="5"><name>tool</name><type>file</type><mod-permissions>493</mod-permissions></file></file>
        """
        let archive = try Self.open(Self.archive(files, heap: [0, 0] + data))
        XCTAssertEqual(archive.entries.map { String(decoding: $0.path, as: UTF8.self) }, ["Contents", "Contents/a b", "Contents/a&b<c>", "Contents/gone", "Contents/tool"])
        XCTAssertEqual(archive.entries.map(\.kind), [.folder, .file, .link, .file, .file])
        XCTAssertEqual(archive.entries.map(\.onlyRemoves), [false, false, false, true, false])
        XCTAssertEqual(archive.entries[2].target, Array("../x".utf8))
        XCTAssertEqual(archive.entries[4].permissions, 0o755)
        XCTAssertEqual(try archive.contents(of: archive.entries[1]), data)
        let changed = try Self.open(Self.archive(files, heap: [0, 0] + Array("plaim".utf8)))
        XCTAssertThrowsError(try changed.contents(of: changed.entries[1])) { XCTAssertEqual(($0 as? DeltaFailure)?.text, "Contents/a b doesn't match its checksum") }
    }

    func testUnsafeEntriesAreRefused() {
        func file(_ name: String, _ rest: String = "") -> String { "<file><name>\(name)</name><type>file</type>\(rest)</file>" }
        for name in ["", ".", "..", "a/b", "/a", "a\nb", "&#x7f;", String(repeating: "n", count: 256)] {
            XCTAssertEqual(message(file(name)), "the delta has an unsafe entry path", name)
        }
        XCTAssertNil(message(file("a")))
        XCTAssertEqual(message(file("a") + file("a")), "the delta lists a twice")
        XCTAssertEqual(message("<file><name>l</name><type>symlink</type>" + file("a", "<extract/>") + "</file>"), "the delta has an entry under a link")
        XCTAssertNil(message("<file><name>l</name><type>symlink</type>" + file("a", "<delete/>") + "</file>"))
        XCTAssertEqual(message("<file><name>a</name><type>hardlink</type></file>"), "the delta has an unsupported entry")
        XCTAssertEqual(message(file("a", "<ea/>")), "the delta has an unsupported entry")
        XCTAssertEqual(message(file("a", "<name>b</name>")), "the delta has an unsupported entry name")
        XCTAssertEqual(message(file("a", "<mode>4755</mode><extract/>")), "the delta has an unsupported mode")
        XCTAssertEqual(message(file("a", "<mode>0888</mode>")), "the delta has an unsupported mode")
        XCTAssertEqual(message(file("a", "<mod-permissions>511</mod-permissions>")), "the delta has unsupported permissions")
        XCTAssertEqual(message(file("a", "<binary-delta/>")), "the delta has a patch without data")
        XCTAssertEqual(message(file("a", "<data><length>1</length></data>")), "the delta has incomplete data")
        let checksum = "<extracted-checksum style=\"sha1\">" + String(repeating: "0", count: 40) + "</extracted-checksum>"
        XCTAssertEqual(message(file("a", "<data><length>1</length><offset>18446744073709551615</offset><size>1</size>\(checksum)</data>")), "the delta's data is out of bounds")
        var limits = DeltaLimits()
        limits.entries = 1
        XCTAssertEqual(message(file("a") + file("b"), limits: limits), "the delta has too many entries")
        XCTAssertEqual(message(file("a"), attributes: "<major-version>3</major-version>"), "unsupported delta version")
    }

    func testMalformedTablesAreRefused() {
        let tables = [
            "", "text", "<xar>", "<xar></toc>", "<xar/><xar/>", "<!DOCTYPE xar><xar/>", "<xar a=b/>", "<xar a='1' a='2'/>", "<xar a='<'/>",
            "<xar>&other;</xar>", "<xar>&#0;</xar>", "<xar>&#xD800;</xar>", "<xar>]]></xar>", "<xar><!-- a -- b --></xar>", "<xar><![CDATA[</xar>",
            "<?xml version='1.0' encoding='UTF-16'?><xar/>", " <?xml version='1.0'?><xar/>", "<xar>\u{1}</xar>", "<xar/>text", "<?xml version='1.0' encoded='UTF-8'?><xar/>", "<?xml encoding='UTF-8' version='1.0'?><xar/>", "<?xml version='1.0' standalone='maybe'?><xar/>", "<?a&b?><xar/>", "<?xml version='1.0+'?><xar/>", "<?xml version='1.'?><xar/>", "<x:xar/>", "<xar><",
            String(repeating: "<xar>", count: 300) + String(repeating: "</xar>", count: 300),
        ]
        for table in tables { XCTAssertThrowsError(try ArchiveTable(Array(table.utf8)), table) }
        for bytes: [UInt8] in [[0xFF], [0xC0, 0x80], [0xED, 0xA0, 0x80], [0xF4, 0x90, 0x80, 0x80], [0xE2, 0x82]] {
            XCTAssertThrowsError(try ArchiveTable(Array("<xar>".utf8) + bytes + Array("</xar>".utf8)))
        }
        XCTAssertNoThrow(try ArchiveTable(Array("\u{FEFF}<?xml version='1.0' encoding=\"utf-8\"?>\n<!-- é -->\n<xar a='&lt;'>é<b/></xar>\n".utf8)))
    }

    func testCutArchivesAreRefused() {
        let archive = Self.archive("<file><name>a</name><type>file</type></file>")
        XCTAssertNoThrow(try Self.open(archive))
        for count in stride(from: 0, to: archive.count, by: 7) { XCTAssertThrowsError(try Self.open(Array(archive[..<count]))) }
    }
}
