import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class CachedPictureNameTests: XCTestCase {
    private let id = MediaResourceId("sticker-1"), kind = "2animated-sticker-v18-0-w:32.0-h:32.0-f0 <a>|?*\"", picture = Data(repeating: 7, count: 300)

    private func withStoredPicture(_ check: (MediaBox, String) throws -> Void) throws {
        _ = testLogs
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cached-names-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let postbox = try XCTUnwrap(testPostbox(root)), kept = expectation(description: "kept"), stored = Atomic<String?>(value: nil)
        postbox.mediaBox.storeCachedResourceRepresentation(id.stringRepresentation, representationId: kind, keepDuration: .general, data: picture) { path in
            _ = stored.swap(path)
            kept.fulfill()
        }
        wait(for: [kept], timeout: 30)
        try check(postbox.mediaBox, try XCTUnwrap(stored.with { $0 }))
    }

    private func names(_ box: MediaBox) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: box.basePath + "/cache").filter { $0.hasPrefix(id.stringRepresentation) }
    }

    func testAPictureIsKeptWhateverItsNameHolds() throws {
        try withStoredPicture { box, path in
            XCTAssertEqual(MediaBoxContent.read(path: path), picture)
            XCTAssertEqual(path, box.cachedRepresentationStoragePathForId(id.stringRepresentation, representationId: kind, keepDuration: .general))
            #if os(Windows)
            XCTAssertNil(try XCTUnwrap(names(box).first).rangeOfCharacter(from: CharacterSet(charactersIn: "<>:\"/\\|?*")))
            #else
            XCTAssertEqual(try names(box), ["sticker-1:" + kind])
            #endif
        }
    }

    func testAPictureThatIsBeingReadStaysWholeWhenAnotherTakesItsPlace() throws {
        try withStoredPicture { box, path in
            guard case let .reader(reader) = box.contentReader(path: path) else { return XCTFail("no picture") }
            box.storeCachedResourceRepresentation(id.stringRepresentation, representationId: kind, keepDuration: .general, data: Data([8]))
            box.dataQueue.sync {}
            XCTAssertEqual(reader.readAll(), picture)
            XCTAssertEqual(MediaBoxContent.read(path: path), Data([8]))
        }
    }

    func testTheSizeOfTheCacheCountsItAndClearingRemovesIt() throws {
        try withStoredPicture { box, _ in
            let kept = try XCTUnwrap(awaited(box.collectOtherResourceUsage(excludeIds: [id], combinedExcludeIds: [id])))
            XCTAssertFalse(kept.1.contains { $0.contains("sticker-1") })
            let counted = try XCTUnwrap(awaited(box.collectOtherResourceUsage(excludeIds: [], combinedExcludeIds: [])))
            XCTAssertEqual(counted.1.filter { $0.contains("sticker-1") }.count, 1)
            XCTAssertGreaterThanOrEqual(counted.2, Int64(picture.count))
            _ = awaited(box.removeOtherCachedResources(paths: counted.1) |> filter { $0 >= 1 })
            XCTAssertEqual(try names(box), [])
        }
    }
}
