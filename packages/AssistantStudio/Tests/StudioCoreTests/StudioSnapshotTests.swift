import Foundation
import XCTest
@testable import StudioCore

final class StudioSnapshotTests: XCTestCase {
    func testLegacyDictionaryOfFileBytes() throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = Data(repeating: 0xff, count: 128 << 10)
        let files = ["plugin.json": Data(#"{"format":1}"#.utf8), "assets/photo.png": data, "assets/other.png": data]
        let bytes = try encoder.encode(files)
        XCTAssertEqual(StudioSnapshot.decode((Data([1, 2, 3]) + bytes).dropFirst(3)), files)
        XCTAssertEqual(StudioSnapshot.decode(try encoder.encode([String: Data]())), [:])
        XCTAssertNil(StudioSnapshot.decode(try encoder.encode(["../plugin.json": data])))
        XCTAssertNil(StudioSnapshot.decode(try encoder.encode(["plugin.json": Data(count: DraftStore.maxFileBytes + 1)])))
    }

    func testTruncatedAndMutatedSnapshotsAreBounded() throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let fixture = try encoder.encode(["plugin.json": Data([3, 4, 5]), "documents/main.loom": Data("Text(1)".utf8)])
        for end in 0..<fixture.count {
            XCTAssertNil(StudioSnapshot.decode(fixture.prefix(end)))
        }
        for index in fixture.indices {
            for byte: UInt8 in [0, 127, 128, 255] {
                var mutated = fixture
                mutated[index] = byte
                if let files = StudioSnapshot.decode(mutated) {
                    XCTAssertEqual(StudioSnapshot.decode(try encoder.encode(files)), files)
                }
            }
        }
    }

    func testRegularStorageWritesBinaryPlistsRefusesLinksAndCapsSize() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-tests-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = root.appendingPathComponent("1.0.0.plist")
        let files = ["plugin.json": Data(#"{"format":1}"#.utf8)]
        try StudioSnapshot.write(files, to: snapshot)
        XCTAssertTrue(try Data(contentsOf: snapshot).prefix(8).elementsEqual("bplist00".utf8))
        XCTAssertEqual(StudioSnapshot.read(snapshot), files)
        XCTAssertNil(try StudioSnapshot.readRegularBytes(root.appendingPathComponent("missing"), maximum: 64))
        let linked = root.appendingPathComponent("link.plist")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: snapshot)
        XCTAssertThrowsError(try StudioSnapshot.readRegularBytes(linked, maximum: 4096))
        XCTAssertNil(StudioSnapshot.read(linked))
        let folderLink = root.appendingPathComponent("dir-link")
        try FileManager.default.createSymbolicLink(at: folderLink, withDestinationURL: root)
        XCTAssertThrowsError(try StudioSnapshot.checkFolder(folderLink))
        XCTAssertThrowsError(try StudioSnapshot.readRegularBytes(snapshot, maximum: 4))
        XCTAssertThrowsError(try StudioSnapshot.writeJSON(["a": String(repeating: "x", count: 64)], to: root.appendingPathComponent("index.json"), limit: 16))
    }
}
