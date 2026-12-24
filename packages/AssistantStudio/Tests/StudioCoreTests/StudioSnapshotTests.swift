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
}
