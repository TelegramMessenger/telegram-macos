import XCTest
import ModelPreviewCore

final class ModelPreviewGLTFTests: XCTestCase {
    func testFormatsAndMimeTypes() {
        XCTAssertFalse(ModelPreviewFormat.canPreview(fileName: "robot.glb", mimeType: nil))
        XCTAssertTrue(["glb", "gltf", "usdz", "obj"].allSatisfy(ModelPreviewTrust.standard.allows))
        XCTAssertTrue(ModelPreviewLimits.pluginExtensions.isSuperset(of: ["glb", "gltf"]))
    }
}
