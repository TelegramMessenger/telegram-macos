import PlatformServices
import XCTest
@testable import ModelPreviewCore
@testable import ModelPreviewImport

final class ModelPreviewImportServiceTests: XCTestCase {
    private func outcome(_ remote: ModelPreviewRemote, _ content: String, _ format: String = "OBJ", trust: ModelPreviewTrust = .standard) throws -> Result<Data, ModelPreviewRemoteError>? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try Data(content.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let done = expectation(description: format)
        var outcome: Result<Data, ModelPreviewRemoteError>?
        remote.importModel(path: url.path, fileExtension: format, trust: trust) { result, release in
            outcome = result
            release()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return outcome
    }

    func testTheHelperImportsAModelAndNamesWhatItRefuses() throws {
        guard #available(macOS 15, *) else { throw XCTSkip("Models need macOS 15") }
        let service = HeadlessIsolatedHelpers.service(.modelPreview, messageWork: ModelPreviewImportService.answer)
        let remote = ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: nil), service: { service })
        let triangle = "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"
        for trust in ModelPreviewTrust.allCases {
            let data = try XCTUnwrap(outcome(remote, triangle, trust: trust)).get()
            XCTAssertEqual(try ModelPreviewSummary(data, limits: trust.limits).meshes, 1)
        }
        let crowd = String(repeating: "v 0 0 0\n", count: ModelPreviewLimits.plugin.maxVertices + 1) + "f 1 2 3\n"
        for (content, format, error) in [("not a model", "obj", .service(.malformedInput)), ("not a model", "glb", .service(.unsupportedInput)),
                                         ("not a model", "gltf", .service(.unsupportedInput)), (crowd, "obj", .service(.resourceLimit)),
                                         ("", "obj", .unreadable), (triangle, "txt", .unreadable)] as [(String, String, ModelPreviewRemoteError)] {
            XCTAssertEqual(try outcome(remote, content, format, trust: .plugin), .failure(error), "\(content.prefix(20)) \(format)")
        }
    }

    func testTheHelperReadsFromTheStartOfAFileItOnlyReads() throws {
        let service = HeadlessIsolatedHelpers.service(.modelPreview, messageWork: ModelPreviewImportService.answer)
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        for (file, isRead) in [(try FileHandle(forReadingFrom: url), true), (try FileHandle(forUpdating: url), false)] {
            file.seek(toFileOffset: 20)
            let done = expectation(description: "\(isRead)")
            _ = service.submit(ModelPreviewTrust.standard.operation, message: IsolatedMessage(Data("obj".utf8), attachments: IsolatedAttachments(files: [file])),
                               timeout: 10, priority: .user) {
                XCTAssertEqual((try? $0.get()) != nil, isRead)
                done.fulfill()
            }
            wait(for: [done], timeout: 10)
            XCTAssertEqual(file.offsetInFile, 20)
        }
    }
}
