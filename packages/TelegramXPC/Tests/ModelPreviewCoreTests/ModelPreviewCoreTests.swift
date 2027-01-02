import XCTest
@testable import ModelPreviewCore
@testable import ModelPreviewServer

final class ModelPreviewCoreTests: XCTestCase {
    private var directory: URL!
    private let triangle = "v 0 0 0\nv 2 0 0\nv 0 4 0\nf 1 2 3\n"

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ModelPreviewCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func load(_ url: URL) throws -> ModelPreviewModel {
        try ModelPreviewModel(data: ModelPreviewImportService.payload(from: Data(contentsOf: url), format: url.pathExtension, limits: .standard))
    }

    private func write(_ text: String, name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testPreparedURLAddsExtension() throws {
        let source = try write(triangle, name: "resource-without-extension")
        let prepared = try ModelPreviewFiles.preparedURL(sourcePath: source.path, fileName: "My Cube.obj", fileExtension: "obj", key: "test-\(UUID().uuidString)")
        XCTAssertEqual(prepared.pathExtension, "obj")
        XCTAssertEqual(prepared.deletingPathExtension().lastPathComponent, "My Cube")
        XCTAssertTrue(FileManager.default.fileExists(atPath: prepared.path))
        let again = try ModelPreviewFiles.preparedURL(sourcePath: source.path, fileName: "My Cube.obj", fileExtension: "obj", key: prepared.deletingLastPathComponent().lastPathComponent)
        XCTAssertEqual(again, prepared)
        XCTAssertEqual(try load(prepared).summary.triangles, 1)
        try? FileManager.default.removeItem(at: prepared.deletingLastPathComponent())
    }

    func testPreparedURLKeepsAFileThatAlreadyHasTheExtension() throws {
        let source = try write(triangle, name: "My Cube.OBJ")
        let prepared = try ModelPreviewFiles.preparedURL(sourcePath: source.path, fileName: "My Cube.obj", fileExtension: "obj", key: "test-\(UUID().uuidString)")
        XCTAssertEqual(prepared.path, source.path)
    }

    func testFormatDetectionBridge() {
        XCTAssertEqual(ModelPreviewFormat.fileExtension(fileName: "Robot.USDZ", mimeType: "application/octet-stream"), "usdz")
        XCTAssertEqual(ModelPreviewFormat.fileExtension(fileName: "noext", mimeType: "model/obj"), "obj")
        XCTAssertNil(ModelPreviewFormat.fileExtension(fileName: "scene.glb", mimeType: "model/gltf-binary"))
    }
}
