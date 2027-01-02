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

    func testTheNativeDownloadQueueThroughTheHostAdapter() throws {
        let animations = try remote()
        XCTAssertNotNil(animations.downloadCommand([2, 0], names: ["a", "b", "a"]))
        XCTAssertNotNil(animations.downloadCommand([2, 1], names: ["b"]))
        var pending = try XCTUnwrap(animations.downloadCommand([3]))
        XCTAssertEqual(pending.count(), 2)
        XCTAssertEqual(pending.string(), "b")
        XCTAssertEqual(pending.string(), "a")
        XCTAssertNotNil(animations.downloadCommand([4], names: ["b"]))
        var waiting = try XCTUnwrap(animations.downloadCommand([5, 0] + [UInt8](repeating: 0, count: 16)))
        XCTAssertEqual(waiting.u8(), 2)
        pending = try XCTUnwrap(animations.downloadCommand([3]))
        XCTAssertEqual(pending.count(), 1)
        XCTAssertEqual(pending.string(), "a")
        var started = try XCTUnwrap(animations.downloadCommand([5, 1] + [UInt8](repeating: 0, count: 16)))
        XCTAssertEqual(started.u8(), 3)
        XCTAssertEqual(started.string(), "a")
        pending = try XCTUnwrap(animations.downloadCommand([3]))
        XCTAssertEqual(pending.count(), 0)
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
