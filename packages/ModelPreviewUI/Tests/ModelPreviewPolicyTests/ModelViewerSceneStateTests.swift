import XCTest
@testable import ModelPreviewPolicy

final class ModelViewerSceneStateTests: XCTestCase {
    func testParsesValidStatesAndDefaultsUnknownOptions() {
        let softLight = ModelViewerSceneState.parse("modelViewer:1:0:soft:light:r1")
        XCTAssertEqual(
            softLight,
            ModelViewerSceneState(wireframe: true, autoRotating: false, lighting: .soft, background: .light, resetToken: "r1")
        )

        let dramaticDark = ModelViewerSceneState.parse("modelViewer:0:1:dramatic:dark:r2:extra")
        XCTAssertEqual(
            dramaticDark,
            ModelViewerSceneState(wireframe: false, autoRotating: true, lighting: .dramatic, background: .dark, resetToken: "r2")
        )

        let fallback = ModelViewerSceneState.parse("modelViewer:x:y:custom:auto:r3")
        XCTAssertEqual(
            fallback,
            ModelViewerSceneState(wireframe: false, autoRotating: false, lighting: .studio, background: .theme, resetToken: "r3")
        )
    }

    func testRejectsTooFewSegments() {
        XCTAssertNil(ModelViewerSceneState.parse("modelViewer:1:0:soft:light"))
        XCTAssertNil(ModelViewerSceneState.parse("modelViewer:"))
        XCTAssertNil(ModelViewerSceneState.parse(""))
    }
}
