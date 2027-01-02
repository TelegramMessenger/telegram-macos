import AccountTestSupport
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import OnDeviceSpeech

@available(macOS 10.15, *)
final class SpeechModelsTests: XCTestCase {
    func testADamagedModelIsForgottenAndDeletingLeavesNoModels() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SpeechModelsTests-\(UUID().uuidString)", isDirectory: true)
        let folder = directory.appendingPathComponent("models", isDirectory: true), installed: [String: Int64] = ["silero-vad": 1, "tinylid": 2, "en": 3]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { OfflineAccount.removeAccountDirectory(directory) }
        let entries = installed.map { key, id in
            SpeechModelEntry(document: TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                                                         immediateThumbnailData: nil, mimeType: "", size: 1, attributes: [], alternativeRepresentations: []), languages: [key], version: 1, codes: [key])
        }
        for name in ["silero-vad-1.model", "tinylid-2.model", "en-3.model", "uk-4.model", "half.stage"] { try Data([1]).write(to: folder.appendingPathComponent(name)) }
        try JSONEncoder().encode(SpeechCatalog(version: SpeechModels(directory: directory).libraryVersion, appBuild: "", lastSuccess: Date(), entries: entries)).write(to: folder.appendingPathComponent("catalog.json"))
        try JSONEncoder().encode(installed).write(to: folder.appendingPathComponent("installed.json"))
        try JSONEncoder().encode(Date()).write(to: folder.appendingPathComponent("last-request.json"))
        let files = { try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasSuffix(".json") }.sorted() }

        let account = try OfflineAccount.open(at: directory.appendingPathComponent("account").path).account, models = SpeechModels(directory: folder)
        XCTAssertEqual(try files(), ["en-3.model", "silero-vad-1.model", "tinylid-2.model"])
        XCTAssertFalse(models.isAvailable)
        models.bind(accounts: .single(account))
        XCTAssertEqual(try OfflineAccount.first(models.settings() |> filter(\.available)).languages.map(\.state), [.downloaded])

        let read = expectation(description: "read")
        Task {
            let recognizer = await models.load(SpeechRoute(key: "en", candidates: ["en"], languages: ["en"], variants: [:]))
            XCTAssertNil(recognizer)
            read.fulfill()
        }
        wait(for: [read], timeout: 20)
        XCTAssertEqual(try files(), ["silero-vad-1.model", "tinylid-2.model"])
        XCTAssertEqual(try OfflineAccount.first(models.settings()).languages.map(\.state), [.notDownloaded])

        models.deleteModels()
        XCTAssertFalse(try OfflineAccount.first(models.settings() |> filter { !$0.hasDownloads }).languages.isEmpty)
        XCTAssertEqual(try files(), [])
    }
}
