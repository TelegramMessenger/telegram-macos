import XCTest
@testable import LocalAgent

final class AssistantMediaCacheTests: XCTestCase {
    func testLockEvictsOnlyAssistantCopiesAndRepresentations() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("media-cache-security-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let mediaBox = MediaBox(basePath: directory.path)
        LocalAgentPasscodeGate.shared.setLocked(false)
        let resource = AIAssistantMediaCache.resource("voice-one.ogg")
        let data = Data("private audio".utf8)
        AIAssistantMediaCache.store(data, resource: resource, mediaBox: mediaBox, authorized: LocalAgentPasscodeGate.shared.authorizationCheck())
        let cache = directory.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let preview = cache.appendingPathComponent(resource.id.stringRepresentation + ":preview")
        let unrelated = cache.appendingPathComponent("other-file:preview")
        try data.write(to: preview)
        try Data("unrelated".utf8).write(to: unrelated)
        XCTAssertNotNil(mediaBox.completedResourcePath(resource))
        LocalAgentPasscodeGate.shared.setLocked(true)
        XCTAssertNil(mediaBox.completedResourcePath(resource))
        XCTAssertFalse(FileManager.default.fileExists(atPath: preview.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testRestoreAuthorizedBeforeLockCannotRecreatePlaintextAfterUnlock() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("media-cache-security-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let mediaBox = MediaBox(basePath: directory.path)
        let resource = AIAssistantMediaCache.resource("attachment:file-one.txt")
        LocalAgentPasscodeGate.shared.setLocked(false)
        let stale = LocalAgentPasscodeGate.shared.authorizationCheck()
        LocalAgentPasscodeGate.shared.setLocked(true)
        LocalAgentPasscodeGate.shared.setLocked(false)
        AIAssistantMediaCache.store(Data("private".utf8), resource: resource, mediaBox: mediaBox, authorized: stale)
        XCTAssertNil(mediaBox.completedResourcePath(resource))
        AIAssistantMediaCache.store(Data("private".utf8), resource: resource, mediaBox: mediaBox, authorized: LocalAgentPasscodeGate.shared.authorizationCheck())
        XCTAssertNotNil(mediaBox.completedResourcePath(resource))
        LocalAgentPasscodeGate.shared.setLocked(true)
    }

    func testLegacyPlaintextMediaCopiesAreRemovedWithoutChangingOriginals() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-media-security-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = directory.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        let original = history.appendingPathComponent("file-original.txt")
        let data = Data("original retained".utf8)
        try data.write(to: original)
        let mediaBox = MediaBox(basePath: directory.appendingPathComponent("media").path)
        let resource = AIAssistantMediaCache.resource("attachment:file-original.txt")
        mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
        AIAssistantMediaCache.removeLegacyCopies(directory: history, mediaBox: mediaBox)
        XCTAssertNil(mediaBox.completedResourcePath(resource))
        XCTAssertEqual(try Data(contentsOf: original), data)
    }
}
