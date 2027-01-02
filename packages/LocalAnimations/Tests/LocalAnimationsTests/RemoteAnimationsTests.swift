import XCTest
@testable import LocalAnimations

final class RemoteAnimationsTests: XCTestCase {
    private var caches = URL(fileURLWithPath: NSTemporaryDirectory())
    private let digest = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"

    override func setUpWithError() throws {
        caches = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("remote-animations-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: caches)
    }

    private func remote() throws -> RemoteAnimations {
        let json = """
        {"version": 1, "channelId": 7, "username": "test", "entries": [{"name": "Duck", "remote": true, "messageId": 3, "size": 5,
        "sha256": "\(digest)"}]}
        """
        let catalog = try XCTUnwrap(RemoteAnimationManifest.readCatalog(from: Data(json.utf8)))
        XCTAssertEqual(catalog.username, "test")
        XCTAssertNotNil(catalog.channelPeerId)
        XCTAssertEqual(catalog.entries, ["Duck.tgs": RemoteAnimationManifest.Entry(name: "Duck", ext: "tgs", sha256: digest, size: 5, remote: true, messageId: 3)])
        return RemoteAnimations(catalog: catalog, cachesDirectory: caches.path)
    }

    private func store(_ text: String) throws {
        let folder = caches.appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "telegram")/remote-animations")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("\(digest).tgs"))
    }

    func testThePackageFindsItsManifest() throws {
        let catalog = try XCTUnwrap(RemoteAnimationManifest.bundledCatalog)
        XCTAssertFalse(catalog.entries.isEmpty)
        XCTAssertNotNil(catalog.channelPeerId)
        XCTAssertTrue(RemoteAnimations(catalog: catalog, cachesDirectory: caches.path).isEnabled)
    }

    func testAnAnimationInTheCacheIsDelivered() throws {
        try store("hello")
        let animations = try remote()
        let delivered = expectation(description: "delivered")
        let disposable = try XCTUnwrap(animations.availableData(name: "Duck", ext: "tgs")).start(next: { data in
            XCTAssertEqual(data, Data("hello".utf8))
            delivered.fulfill()
        })
        wait(for: [delivered], timeout: 10)
        disposable.dispose()
        XCTAssertEqual(animations.verifiedData(name: "Duck", ext: "tgs"), Data("hello".utf8))
    }

    func testADamagedAnimationIsNotUsed() throws {
        try store("jello")
        let animations = try remote()
        XCTAssertNil(animations.verifiedData(name: "Duck", ext: "tgs"))
        XCTAssertNil(animations.verifiedData(name: "Other", ext: "tgs"))
        XCTAssertNotNil(animations.availableData(name: "Duck", ext: "tgs"))
        XCTAssertNil(animations.availableData(name: "Other", ext: "tgs"))
    }
}
