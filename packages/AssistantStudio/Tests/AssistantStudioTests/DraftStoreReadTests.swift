import XCTest
import Foundation
@testable import AssistantStudio

final class DraftStoreReadTests: XCTestCase {
    private var directory = ""

    override func setUpWithError() throws {
        directory = NSTemporaryDirectory() + "DraftStoreReadTests-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: directory)
    }

    func testReadUpToStopsAtTheLimitAndAtEndOfFile() throws {
        let payload = Data((0 ..< 70_000).map { UInt8(truncatingIfNeeded: $0) })
        let path = directory + "/payload"
        try payload.write(to: URL(fileURLWithPath: path))
        for limit in [0, 1, 65_536, 69_999, 70_000, 70_001, 1_000_000] {
            let descriptor = open(path, O_RDONLY)
            defer { close(descriptor) }
            XCTAssertEqual(DraftStore.readUpTo(descriptor, count: limit), payload.prefix(limit))
        }
        let descriptor = open(path, O_RDONLY)
        defer { close(descriptor) }
        XCTAssertEqual(DraftStore.readUpTo(descriptor, count: 70_000), payload)
        XCTAssertEqual(DraftStore.readUpTo(descriptor, count: 5), payload.prefix(5))
        XCTAssertNil(DraftStore.readUpTo(-1, count: 4))
        XCTAssertNil(DraftStore.readUpTo(0, count: -1))
    }

    func testDirectoryEntryNamesDecodeEveryLength() throws {
        let names = ["a", "plugin.json", "документ.loom", String(repeating: "x", count: 255), "😀"]
        for name in names {
            FileManager.default.createFile(atPath: directory + "/" + name, contents: Data())
        }
        let handle = try XCTUnwrap(opendir(directory))
        defer { closedir(handle) }
        var found: Set<String> = []
        while let entry = readdir(handle) {
            if let name = DraftStore.directoryEntryName(entry.pointee) {
                found.insert(name)
            }
        }
        XCTAssertTrue(Set(names).isSubset(of: found), "\(found)")
    }
}
