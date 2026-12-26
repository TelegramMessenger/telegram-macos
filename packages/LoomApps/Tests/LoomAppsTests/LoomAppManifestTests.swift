import LoomAppsBridge
import LoomAppsCore
import XCTest

final class LoomAppManifestTests: XCTestCase {
    func testValidManifestNormalizesPermissions() throws {
        let manifest = try LoomAppManifest(id: "chats-glance", title: "Chats Glance", permissions: ["chats.read", "chats.read", "messages.read"])
        XCTAssertEqual(manifest.permissions, ["chats.read", "messages.read"])
        XCTAssertEqual(manifest.width, LoomAppManifest.defaultWidth)
        XCTAssertEqual(try LoomAppManifest(json: manifest.json()), manifest)
    }

    func testRejectsBadIdentifiers() {
        for id in ["", "ab", "Chats", "1chats", "chats..glance", "chats--glance", "chats-", "chats.", "chats/glance", "../etc", String(repeating: "a", count: 49), "chats glance"] {
            XCTAssertThrowsError(try LoomAppManifest(id: id, title: "T"), id) { XCTAssertEqual($0 as? LoomAppManifest.Failure, .invalidID) }
        }
        XCTAssertNoThrow(try LoomAppManifest(id: "org.example.glance2", title: "T"))
    }

    func testRejectsBadTitles() {
        for title in ["", " padded", "two\nlines", "tab\tinside", String(repeating: "x", count: 49)] {
            XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: title), title) { XCTAssertEqual($0 as? LoomAppManifest.Failure, .invalidTitle) }
        }
    }

    func testRejectsUnknownAndTooManyPermissions() {
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: "T", permissions: ["filesystem"])) {
            XCTAssertEqual($0 as? LoomAppManifest.Failure, .unknownPermission("filesystem"))
        }
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: "T", permissions: ["network:example.com"]))
        let many = Array(LoomAppManifest.allowedPermissions.sorted().prefix(LoomAppManifest.maximumPermissions + 1))
        XCTAssertEqual(many.count, LoomAppManifest.maximumPermissions + 1)
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: "T", permissions: many)) {
            XCTAssertEqual($0 as? LoomAppManifest.Failure, .tooManyPermissions)
        }
    }

    func testRejectsWindowSizesOutOfRange() {
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: "T", width: 100))
        XCTAssertThrowsError(try LoomAppManifest(id: "chats-glance", title: "T", height: 5000))
    }

    func testStrictJSON() {
        let good = #"{"id": "chats-glance", "title": "Chats Glance", "permissions": ["chats.read"], "width": 340}"#
        XCTAssertEqual(try LoomAppManifest(json: Data(good.utf8)).width, 340)
        let bad = [
            #"{"id": "chats-glance", "title": "T", "entry": "main.loomb"}"#,
            #"{"id": "chats-glance", "title": "T", "width": true}"#,
            #"{"id": "chats-glance", "title": "T", "width": 340.5}"#,
            #"{"id": "chats-glance", "title": "T", "permissions": "chats.read"}"#,
            #"{"title": "T"}"#,
            #"["chats-glance"]"#,
            "not json",
        ]
        for text in bad {
            XCTAssertThrowsError(try LoomAppManifest(json: Data(text.utf8)), text) {
                XCTAssertEqual($0 as? LoomAppManifest.Failure, .invalidManifest)
            }
        }
        XCTAssertThrowsError(try LoomAppManifest(json: Data(#"{"id": "chats-glance", "title": "T", "height": false}"#.utf8))) {
            XCTAssertEqual($0 as? LoomAppManifest.Failure, .invalidManifest)
        }
        XCTAssertThrowsError(try LoomAppManifest(json: Data(repeating: 32, count: LoomAppManifest.maximumManifestBytes + 1)))
    }

    func testIconChecksSignatureAndPixelSize() throws {
        let icon = try XCTUnwrap(LoomAppsDemo.icon())
        XCTAssertEqual(LoomAppManifest.iconSize(icon)?.width, 256)
        XCTAssertTrue(LoomAppManifest.validIcon(icon))
        XCTAssertFalse(LoomAppManifest.validIcon(Data("GIF89a".utf8)))
        var huge = icon
        huge.replaceSubrange(16..<20, with: [0, 0, 0x10, 0])
        XCTAssertFalse(LoomAppManifest.validIcon(huge))
        XCTAssertFalse(LoomAppManifest.validIcon(icon + Data(count: LoomAppManifest.maximumIconBytes)))
    }

    func testSourceLimits() {
        XCTAssertTrue(LoomAppManifest.validSource("Text(\"hi\")"))
        XCTAssertFalse(LoomAppManifest.validSource(""))
        XCTAssertFalse(LoomAppManifest.validSource("a\u{0}b"))
        XCTAssertFalse(LoomAppManifest.validSource(String(repeating: "a", count: LoomAppManifest.maximumSourceBytes + 1)))
    }
}
