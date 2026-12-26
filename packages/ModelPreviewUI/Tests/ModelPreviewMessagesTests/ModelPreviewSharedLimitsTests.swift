import ModelPreviewMessages
import ModelPreviewPolicy
import XCTest

final class ModelPreviewSharedLimitsTests: XCTestCase {
    func testLimitsReplyCeilingAndViewerSceneStateParsing() {
        XCTAssertEqual(ModelPreviewTrust.standard.maximumReplyBytes, ModelPreviewLimits.standard.maximumReplyBytes)
        XCTAssertEqual(ModelPreviewTrust.plugin.maximumReplyBytes, ModelPreviewLimits.plugin.maximumReplyBytes)
        XCTAssertTrue(ModelPreviewTrust.standard.allows("glb"))
        XCTAssertTrue(ModelPreviewTrust.standard.allows("usdz"))
        XCTAssertFalse(ModelPreviewTrust.standard.allows("exe"))
        XCTAssertEqual(ModelPreviewTrust.plugin.allows("obj"), ModelPreviewLimits.pluginExtensions.contains("obj"))

        let parsed = ModelViewerSceneState.parse("m:1:0:dramatic:dark:tok")
        XCTAssertEqual(parsed, ModelViewerSceneState(wireframe: true, autoRotating: false, lighting: .dramatic, background: .dark, resetToken: "tok"))
        let fallback = ModelViewerSceneState.parse("m:0:1:unknown:other:t2")
        XCTAssertEqual(fallback, ModelViewerSceneState(wireframe: false, autoRotating: true, lighting: .studio, background: .theme, resetToken: "t2"))
        XCTAssertNil(ModelViewerSceneState.parse("short:1:0"))
    }
}
