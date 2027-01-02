import LoomAppsBridge
import LoomAppsCore
import XCTest

final class LoomAppManifestTests: XCTestCase {
    func testManifestBridgeRoundtripAndFailures() throws {
        let manifest = try LoomAppManifest(id: "chats-glance", title: "Chats Glance", permissions: ["chats.read", "chats.read", "messages.read"])
        XCTAssertEqual(manifest.permissions, ["chats.read", "messages.read"])
        XCTAssertEqual(try LoomAppManifest(json: manifest.json()), manifest)
        XCTAssertThrowsError(try LoomAppManifest(id: "Chats", title: "T")) { XCTAssertEqual($0 as? LoomAppManifest.Failure, .invalidID) }
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: " padded")) { XCTAssertEqual($0 as? LoomAppManifest.Failure, .invalidTitle) }
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: "T", permissions: ["filesystem"])) { XCTAssertEqual($0 as? LoomAppManifest.Failure, .unknownPermission("filesystem")) }
        let many = Array(LoomAppManifest.allowedPermissions.sorted().prefix(LoomAppManifest.maximumPermissions + 1))
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: "T", permissions: many)) { XCTAssertEqual($0 as? LoomAppManifest.Failure, .tooManyPermissions) }
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: "T", width: 100)) { XCTAssertEqual($0 as? LoomAppManifest.Failure, .invalidSize) }
        XCTAssertThrowsError(try LoomAppManifest(json: Data("not json".utf8))) { XCTAssertEqual($0 as? LoomAppManifest.Failure, .invalidManifest) }
    }

    func testIconAndSourceBridge() throws {
        let icon = try XCTUnwrap(LoomAppsDemo.icon())
        XCTAssertEqual(LoomAppManifest.iconSize(icon)?.width, 256)
        XCTAssertTrue(LoomAppManifest.validIcon(icon))
        XCTAssertFalse(LoomAppManifest.validIcon(Data("GIF89a".utf8)))
        XCTAssertTrue(LoomAppManifest.validSource("Text(\"hi\")"))
        XCTAssertFalse(LoomAppManifest.validSource("a\u{0}b"))
    }
}
