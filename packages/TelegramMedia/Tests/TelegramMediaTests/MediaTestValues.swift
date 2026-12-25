import Foundation
@testable import LockdownMode
import Postbox
import TelegramCore
import XCTest

private let testTempBoxOnce: Void = {
    TempBox.initializeShared(basePath: NSTemporaryDirectory() + "TelegramMediaTests-" + UUID().uuidString, processType: "tests", launchSpecificId: Int64.random(in: 0 ... Int64.max))
}()
func ensureTestTempBox() { _ = testTempBoxOnce }

func waitUntil(timeout: Double = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return condition()
}

func makeTestFile(id: Int64 = 1, namespace: Int32 = 0, mimeType: String = "application/octet-stream", size: Int64? = 1024, preview: [TelegramMediaImageRepresentation] = [], attributes: [TelegramMediaFileAttribute] = [], alternatives: [TelegramMediaFile] = []) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: namespace, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: preview, videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes, alternativeRepresentations: alternatives)
}

let testMimeTypes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/data/mime-types.txt").standardizedFileURL

func withLockdownRule<T>(_ rule: LockdownMode.Rule?, body: () throws -> T) throws -> T {
    let suite = "TelegramMediaTests-\(UUID().uuidString)", previous = LockdownMode.defaults
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    LockdownMode.defaults = defaults
    defer {
        LockdownMode.defaults = previous
        defaults.removePersistentDomain(forName: suite)
    }
    LockdownMode.isEnabled = rule != nil
    if let rule { LockdownMode.setRule(rule, for: .riskyFiles) }
    return try body()
}
