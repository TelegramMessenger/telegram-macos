import ModelPreviewCore
import XCTest

final class ModelPreviewSharedLimitsTests: XCTestCase {
    func testLimitsAndReplyCeiling() {
        XCTAssertEqual(ModelPreviewTrust.standard.maximumReplyBytes, ModelPreviewLimits.standard.maximumReplyBytes)
        XCTAssertEqual(ModelPreviewTrust.plugin.maximumReplyBytes, ModelPreviewLimits.plugin.maximumReplyBytes)
        XCTAssertTrue(ModelPreviewTrust.standard.allows("glb"))
        XCTAssertTrue(ModelPreviewTrust.standard.allows("usdz"))
        XCTAssertFalse(ModelPreviewTrust.standard.allows("exe"))
        XCTAssertEqual(ModelPreviewTrust.plugin.allows("obj"), ModelPreviewLimits.pluginExtensions.contains("obj"))
    }
}
