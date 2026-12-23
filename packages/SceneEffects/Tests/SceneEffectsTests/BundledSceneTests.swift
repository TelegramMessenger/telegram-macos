import XCTest
@testable import SceneEffects

final class BundledSceneTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var assets: URL { root.appendingPathComponent("Resources") }
    private var scene: URL { root.appendingPathComponent("remote.scn") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testOnlyExternalScenesNeedTextureLookup() {
        let web = URL(string: "https://example.org/scene.scn")!
        XCTAssertNil(BundledScene(at: scene, assets: nil))
        XCTAssertNil(BundledScene(at: web, assets: assets))
        XCTAssertNil(BundledScene(at: scene, assets: web))
        XCTAssertNil(BundledScene(at: assets.appendingPathComponent("local.scn"), assets: assets))
    }

    func testExportedPathsUseBundleNamesWithoutFlatteningLocalFolders() throws {
        let folder = assets.appendingPathComponent("stars")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let flat = assets.appendingPathComponent("badgestar.png")
        let nested = folder.appendingPathComponent("badgestar.png")
        try Data([1]).write(to: flat)
        try Data([2]).write(to: nested)
        var lookup = try XCTUnwrap(BundledScene(at: scene, assets: assets))
        XCTAssertEqual(lookup.resolve("../../build/Lib-intermediates/badgestar.png"), flat.resolvingSymlinksInPath())
        XCTAssertEqual(lookup.resolve("stars/badgestar.png"), nested.resolvingSymlinksInPath())
        XCTAssertEqual(lookup.resolve("badgestar.png"), flat.resolvingSymlinksInPath())
        XCTAssertNil(lookup.resolve("missing/badgestar.png"))
        XCTAssertNil(lookup.resolve("stars"))
        XCTAssertNil(lookup.resolve(flat))
    }

    func testTextureCacheIsScopedToOneScene() throws {
        let file = assets.appendingPathComponent("texture.jpg")
        var first = try XCTUnwrap(BundledScene(at: scene, assets: assets))
        XCTAssertNil(first.resolve("texture.jpg"))
        try Data([1]).write(to: file)
        XCTAssertNil(first.resolve("texture.jpg"))
        var second = try XCTUnwrap(BundledScene(at: scene, assets: assets))
        let found = try XCTUnwrap(second.resolve("texture.jpg"))
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(second.resolve("texture.jpg"), found)
    }

    func testReferencesStayInsideTheResourceDirectory() throws {
        let outside = root.appendingPathComponent("other.png")
        try Data([1]).write(to: outside)
        var lookup = try XCTUnwrap(BundledScene(at: scene, assets: assets))
        for path in ["", ".", "..", "../other.png", "a/../../other.png", outside.path, outside.absoluteString,
                     "https://example.org/other.png", "C:\\other.png", "other.png\0"] {
            XCTAssertNil(lookup.resolve(path), path)
        }
        #if !os(Windows)
        try FileManager.default.createSymbolicLink(at: assets.appendingPathComponent("link.png"), withDestinationURL: outside)
        XCTAssertNil(lookup.resolve("link.png"))
        #endif
    }
}
