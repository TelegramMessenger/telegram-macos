import LoomAppsCore
import LoomCore
import LoomTelegramAPI
import XCTest

final class LoomAppPolicyTests: XCTestCase {
    private let reader = LoomAppPolicy(grants: ["chats.read"])

    func testReadsNeedTheirGrant() {
        XCTAssertEqual(reader.subscribe("telegram.chats.filtered", arguments: ["unread", .null, 12]), .allow(.read(.chatsFiltered)))
        XCTAssertEqual(reader.subscribe("telegram.chats.unreadSummary", arguments: []), .allow(.read(.chatsUnreadSummary)))
        XCTAssertEqual(reader.subscribe("telegram.messages.history", arguments: ["peer:0:9"]), .deny("permissionDenied"))
        XCTAssertEqual(LoomAppPolicy(grants: []).subscribe("telegram.chats.filtered", arguments: []), .deny("permissionDenied"))
    }

    func testReadsRejectUnknownFunctionsAndBadArguments() {
        XCTAssertEqual(reader.subscribe("telegram.chats.everything", arguments: []), .deny("unknownFunction"))
        XCTAssertEqual(reader.subscribe("plugin.openChat", arguments: ["peer:0:9"]), .deny("unknownFunction"))
        XCTAssertEqual(reader.subscribe("telegram.chats.filtered", arguments: [42]), .deny("invalidArguments"))
        XCTAssertEqual(reader.subscribe("telegram.chats.filtered", arguments: Array(repeating: .null, count: 9)), .deny("invalidArguments"))
    }

    func testOnlyApprovedManifestPermissionsCount() throws {
        let manifest = try LoomAppManifest(id: "chats-glance", title: "Chats Glance", permissions: ["chats.read", "messages.read"])
        let policy = LoomAppPolicy(manifest: manifest, approved: ["chats.read", "contacts.read"])
        XCTAssertEqual(policy.grants, ["chats.read"])
        XCTAssertEqual(LoomAppPolicy(manifest: manifest, approved: []).grants, [])
        XCTAssertEqual(LoomAppPolicy(grants: ["chats.read", "root", "network:evil.example"]).grants, ["chats.read"])
    }

    func testOpenChatNeedsAChatGrantAndAValidPeer() {
        XCTAssertEqual(reader.call("plugin.openChat", arguments: ["peer:2:42"]), .allow(.openChat))
        XCTAssertEqual(LoomAppPolicy(grants: ["messages.read"]).call("plugin.openChat", arguments: ["peer:2:42"]), .allow(.openChat))
        XCTAssertEqual(LoomAppPolicy(grants: ["contacts.read"]).call("plugin.openChat", arguments: ["peer:2:42"]), .deny("permissionDenied"))
        XCTAssertEqual(reader.call("plugin.openChat", arguments: ["not a peer"]), .deny("invalidArguments"))
        XCTAssertEqual(reader.call("plugin.openChat", arguments: []), .deny("invalidArguments"))
        XCTAssertEqual(reader.call("plugin.openChat", arguments: ["peer:2:42", 7]), .deny("invalidArguments"))
    }

    func testWritesNeedWriteGrantsAndReadsCantBeCalled() {
        XCTAssertEqual(reader.call("telegram.write.sendText", arguments: ["peer:0:9", "hi"]), .deny("permissionDenied"))
        let writer = LoomAppPolicy(grants: ["chats.read", "messages.write"])
        XCTAssertEqual(writer.call("telegram.write.sendText", arguments: ["peer:0:9", "hi"]), .allow(.write(.sendText)))
        XCTAssertEqual(writer.call("telegram.chats.filtered", arguments: []), .deny("readsUseSubscribe"))
        XCTAssertEqual(writer.call("plugin.notify", arguments: ["x"]), .deny("unknownFunction"))
        XCTAssertEqual(writer.call("network.get", arguments: ["https://example.com"]), .deny("unknownFunction"))
    }
}
