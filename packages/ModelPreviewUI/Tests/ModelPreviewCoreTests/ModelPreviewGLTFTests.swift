import XCTest
import LoomModelPayload
import Loom3D
import ModelPreviewCore
@testable import ModelPreviewImport

final class ModelPreviewGLTFTests: XCTestCase {
    func testFormatsAndMimeTypes() {
        XCTAssertFalse(ModelPreviewFormat.canPreview(fileName: "robot.glb", mimeType: nil))
        XCTAssertTrue(ModelPreviewFormat.importExtensions.isSuperset(of: ["glb", "gltf", "usdz", "obj"]))
        XCTAssertTrue(ModelPreviewLimits.pluginExtensions.isSuperset(of: ["glb", "gltf"]))
    }

    func testImportsGLBAndEmbeddedGLTFFilesUnderPluginLimits() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let glbURL = dir.appendingPathComponent("robot.glb")
        let gltfURL = dir.appendingPathComponent("robot.gltf")
        try DemoGLTF3D.glb().write(to: glbURL)
        try DemoGLTF3D.gltf().write(to: gltfURL)
        let a = try ModelPreviewImporter.importPayload(url: glbURL, limits: .plugin)
        let b = try ModelPreviewImporter.importPayload(url: gltfURL, limits: .plugin)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.skeleton?.joints.count, 19)
        XCTAssertEqual(a.animations.count, 6)
        XCTAssertNoThrow(try ModelPreviewPayload.decode(a.encoded(), limits: .plugin))
    }

    func testMapsGLTFErrorsToImportErrors() throws {
        XCTAssertThrowsError(try ModelPreviewImporter.importGLTF(data: Data("nope".utf8), limits: .plugin)) {
            XCTAssertEqual($0 as? ModelPreviewImportError, .unsupportedFormat)
        }
        var tight = ModelPreviewLimits.plugin
        tight.maxJoints = 4
        XCTAssertThrowsError(try ModelPreviewImporter.importGLTF(data: DemoGLTF3D.glb(), limits: tight)) {
            XCTAssertEqual($0 as? ModelPreviewImportError, .tooComplex)
        }
        var broken = DemoGLTF3D.glb()
        broken[8] = broken[8] &+ 1
        XCTAssertThrowsError(try ModelPreviewImporter.importGLTF(data: broken, limits: .plugin)) {
            XCTAssertEqual($0 as? ModelPreviewImportError, .failed)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let big = dir.appendingPathComponent("big.glb")
        try Data(repeating: 0x20, count: Int(ModelPreviewLimits.untrusted.maxFileSize) + 1).write(to: big)
        XCTAssertThrowsError(try ModelPreviewImporter.importPayload(url: big, limits: .untrusted)) {
            XCTAssertEqual($0 as? ModelPreviewImportError, .tooLarge)
        }
    }
}
