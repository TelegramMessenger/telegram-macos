import Foundation
import ContentDigest
import LoomCore
import LoomTelegramAPI
import LoomPluginsTestSupport
import XCTest
@_spi(LoomPluginTools) @testable import LoomPluginsCore

final class PluginManifestTests: PluginArchiveTestCase {
    private typealias JSON = [String: Any]
    private let source = "state context = [:]\non invoke(input) {}\nText(context.point)"

    private func entry(_ point: LoomPluginPoint, id: String? = nil, trigger: String? = nil) -> JSON {
        var result: JSON = ["id": id ?? point.rawValue.lowercased(), "point": point.rawValue, "document": "main", "title": "Example"]
        if let trigger { result["trigger"] = trigger }
        if point == .timer { result["interval"] = 60 }
        if point == .overlay { result["target"] = "chat" }
        return result
    }

    private func files(id: String = "org.example.tests", version: String = "1.0.0", source: String? = nil,
                       grants: [String] = [], entries: [JSON]? = nil,
                       change: (inout JSON) -> Void = { _ in }) throws -> [String: Data] {
        try pluginFixtureFiles(id: id, name: "Example", source: source ?? self.source, version: version,
                               permissions: pluginFixturePermissions(grants), entries: entries ?? [entry(.settings)], change: change)
    }

    func testBackgroundPointsKeepTheirEventPermissions() {
        let points: [(LoomPluginPoint, TelegramEventKind, String)] = [
            (.newMessage, .newMessage, "messages.read"),
            (.messageEdit, .edit, "messages.read"),
            (.messageDelete, .delete, "messages.read"),
            (.reaction, .reaction, "messages.read"),
            (.readState, .readState, "chats.read"),
            (.typing, .typing, "chats.read"),
            (.chatListChange, .chatListChange, "chats.read"),
            (.call, .call, "calls.read"),
            (.storyPosted, .storyPosted, "stories.read")
        ]
        XCTAssertEqual(Set(points.map { $0.1 }), Set(TelegramEventKind.allCases))
        XCTAssertEqual(Set(LoomPluginPoint.allCases.filter(\.background)), Set(points.map { $0.0 } + [.timer]))
        for (point, event, permission) in points {
            XCTAssertEqual(LoomPluginPoint.from(eventKind: event), point)
            XCTAssertEqual(point.eventKind, event)
            XCTAssertEqual(point.requiredEventPermission, permission)
        }
        for point in LoomPluginPoint.allCases where !points.contains(where: { $0.0 == point }) {
            XCTAssertNil(point.eventKind)
            XCTAssertNil(point.requiredEventPermission)
        }
    }

    func testManifestRejectsIdentityCompatibilityPermissionsAndExtensionErrors() throws {
        for change: (inout JSON) -> Void in [
            { $0["format"] = 2 }, { $0["id"] = "org../root" }, { $0["version"] = "1.00.0" },
            { $0["minimumEngineVersion"] = "3.0.0" }, { $0["name"] = "" },
            { $0["documents"] = ["main": "documents/../main.loom"] },
            { $0["permissions"] = [["id": "store", "required": true, "reason": " "]] },
            { $0["permissions"] = [["id": "account.delete", "required": false, "reason": "Reason"]] },
            { $0["extensions"] = [self.entry(.timer).merging(["interval": 1]) { _, rhs in rhs }] },
            { $0["extensions"] = [self.entry(.command)] },
            { $0["extensions"] = [self.entry(.newMessage)] },
            { $0["extensions"] = [self.entry(.call)] },
            { $0["extensions"] = [self.entry(.newMessage).merging(["filter": "invalidFilter"]) { _, rhs in rhs }] },
            { $0["extensions"] = [self.entry(.settings), self.entry(.settings)] },
            { $0["extensions"] = [self.entry(.command, id: "one", trigger: "hello"), self.entry(.command, id: "two", trigger: "hello")] }
        ] {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(change: change)))
        }
        for host in ["*.example.com", "127.0.0.1", "example.com.", "example.com:443", "a.local", "example.com/path", "EXAMPLE.com"] {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["network:" + host])))
        }
        let valid = try LoomPluginPackage(files: files(grants: ["network:api.example.com", "network:www.example.com", "store"]))
        XCTAssertEqual(valid.manifest.requestedGrants, ["network:api.example.com", "network:www.example.com", "store"])
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "import \"../../plugin.json\"\nText(\"No\")")))
        XCTAssertThrowsError(try LoomPluginMetadata.checked([String: String].self, from: Data(#"{"a":"1","a":"2"}"#.utf8)))
        XCTAssertThrowsError(try LoomPluginMetadata.checked([String: String].self, from: Data(#"{"a":"1","\u0061":"2"}"#.utf8)))
        XCTAssertEqual(try LoomPluginMetadata.checked([String: String].self, from: Data(#"{"a":"1","b":"2"}"#.utf8)), ["a": "1", "b": "2"])
    }

    func testCanonicalDigestSignatureAndRejectsPackagedBytecode() throws {
        let good = try LoomPluginPackage(files: files())
        var payload = good.files
        let digest = LoomPluginPackage.hash(payload)
        payload["integrity.sha256"] = Data(digest.utf8)
        XCTAssertEqual(try LoomPluginPackage(files: payload).digest, digest)
        let key = Ed25519.SigningKey()
        let digestData = Data(stride(from: 0, to: 64, by: 2).map { i in
            let a = digest.index(digest.startIndex, offsetBy: i)
            return UInt8(digest[a..<digest.index(a, offsetBy: 2)], radix: 16)!
        })
        payload["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: "key", signature: key.signature(for: digestData)))
        let trusted = LoomPluginPackage.ed25519(keys: ["key": key.publicKey])
        XCTAssertNotNil(try LoomPluginPackage(files: payload, verifier: trusted).signer)
        XCTAssertThrowsError(try LoomPluginPackage(files: payload))
        XCTAssertThrowsError(try LoomPluginPackage(files: payload, verifier: LoomPluginPackage.ed25519(keys: [:])))
        payload["documents/main.loomb"] = try XCTUnwrap(good.document("main")).encoded()
        XCTAssertThrowsError(try LoomPluginPackage(files: payload, verifier: trusted))
        payload["integrity.sha256"] = nil
        payload["signature.json"] = nil
        XCTAssertThrowsError(try LoomPluginPackage(files: payload))
        XCTAssertThrowsError(try LoomPluginPackage(files: payload, development: true))
    }

    func testManifestAllowsTheHeaderOnlyOnSurfacesWithChrome() throws {
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["ui.page"], entries: [
            ["id": "accessory", "point": "chatInputAccessory", "document": "main", "title": "Accessory", "header": "plugin"]
        ])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["ui.page"], entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page", "header": "fullscreen"]
        ])))
        XCTAssertNoThrow(try LoomPluginPackage(files: files(grants: ["ui.page"], entries: [
            ["id": "page", "point": "page", "document": "main", "title": "Page", "header": "app"]
        ])))
    }
}
