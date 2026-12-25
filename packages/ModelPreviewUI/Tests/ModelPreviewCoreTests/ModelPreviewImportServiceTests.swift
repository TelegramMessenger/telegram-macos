import PlatformServices
import XCTest
@testable import ModelPreviewCore
@testable import ModelPreviewImport

final class ModelPreviewImportServiceTests: XCTestCase {
    private func outcome(_ remote: ModelPreviewRemote, _ content: String, trust: ModelPreviewTrust = .standard) throws -> Result<Data, ModelPreviewRemoteError>? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try Data(content.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let done = expectation(description: content)
        var outcome: Result<Data, ModelPreviewRemoteError>?
        remote.importModel(path: url.path, fileExtension: "OBJ", trust: trust) { result, release in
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
            XCTAssertEqual(try ModelPreviewPayload.decode(data, limits: trust.limits).meshes.count, 1)
        }
        guard case .failure(.service)? = try outcome(remote, "not a model") else { return XCTFail() }
    }
}
