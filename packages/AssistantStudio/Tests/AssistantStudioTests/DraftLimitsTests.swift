import LoomPlugins
import XCTest
@testable import StudioCore

final class DraftLimitsTests: XCTestCase {
    func testDraftsAcceptWhatAPackageAccepts() {
        XCTAssertEqual(DraftStore.maxAssetBytes, max(LoomPluginLimits.assetImageBytes, LoomPluginPackage.maxModelAssetBytes, LoomPluginPackage.maxAudioAssetBytes))
        XCTAssertEqual(DraftStore.maxTotalBytes, LoomPluginPackage.maxArchive)
        XCTAssertEqual(DraftStore.assetExtensions, Set(["png", "jpg", "jpeg"]).union(LoomPluginPackage.modelAssetExtensions).union(LoomPluginPackage.audioAssetExtensions))
    }
}
