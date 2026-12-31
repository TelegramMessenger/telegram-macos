import XCTest
import LoomModelPayload
import Loom3D
import ModelPreviewCore
import ModelPreviewReaders
@testable import ModelPreviewImport

final class ModelPreviewGLTFTests: XCTestCase {
    func testFormatsAndMimeTypes() {
        XCTAssertFalse(ModelPreviewFormat.canPreview(fileName: "robot.glb", mimeType: nil))
        XCTAssertTrue(ModelPreviewFormat.importExtensions.isSuperset(of: ["glb", "gltf", "usdz", "obj"]))
        XCTAssertTrue(ModelPreviewLimits.pluginExtensions.isSuperset(of: ["glb", "gltf"]))
    }

    func testImportsGLBAndEmbeddedGLTFFilesUnderPluginLimits() throws {
        let a = try ModelPreviewImportService.payload(from: DemoGLTF3D.glb(), format: "glb", limits: .plugin)
        let b = try ModelPreviewImportService.payload(from: DemoGLTF3D.gltf(), format: "gltf", limits: .plugin)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.subdata(in: 20 ..< 24), Data([19, 0, 0, 0]))
        XCTAssertEqual(try ModelPreviewSummary(a, limits: .plugin).clips, 6)
    }

    func testMapsGLTFErrorsToImportErrors() throws {
        XCTAssertThrowsError(try ModelPreviewImportService.payload(from: Data("nope".utf8), format: "glb", limits: .plugin)) {
            XCTAssertEqual($0 as? ModelReaderError, .unsupportedFormat)
        }
        var tight = ModelPreviewLimits.plugin
        tight.maxJoints = 4
        XCTAssertThrowsError(try ModelPreviewImportService.payload(from: DemoGLTF3D.glb(), format: "glb", limits: tight)) {
            XCTAssertEqual($0 as? ModelReaderError, .tooComplex)
        }
        var broken = DemoGLTF3D.glb()
        broken[8] = broken[8] &+ 1
        XCTAssertThrowsError(try ModelPreviewImportService.payload(from: broken, format: "glb", limits: .plugin)) {
            XCTAssertEqual($0 as? ModelReaderError, .malformed)
        }
        let big = Data(repeating: 0x20, count: Int(ModelPreviewLimits.untrusted.maxFileSize) + 1)
        XCTAssertThrowsError(try ModelPreviewImportService.payload(from: big, format: "glb", limits: .untrusted)) {
            XCTAssertEqual($0 as? ModelReaderError, .tooComplex)
        }
    }
}
