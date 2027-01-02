import LoomAppsCore
import LoomApp
import LoomTelegramAPI
import XCTest

final class LoomAppPolicyTests: XCTestCase {
    func testPolicyBridgeDecisions() throws {
        let manifest = try LoomAppManifest(id: "chats-glance", title: "Chats Glance", permissions: ["chats.read", "messages.read"])
        let reader = LoomAppPolicy(manifest: manifest, approved: ["chats.read", "contacts.read"])
        XCTAssertEqual(reader.grants, ["chats.read"])
        XCTAssertEqual(reader.subscribe("telegram.chats.filtered", arguments: ["unread", .null, 12]), .allow(.read(.chatsFiltered)))
        XCTAssertEqual(reader.subscribe("telegram.messages.history", arguments: ["peer:0:9"]), .deny("permissionDenied"))
        XCTAssertEqual(reader.subscribe("telegram.chats.everything", arguments: []), .deny("unknownFunction"))
        XCTAssertEqual(reader.subscribe("telegram.chats.filtered", arguments: [42]), .deny("invalidArguments"))
        XCTAssertEqual(reader.call("plugin.openChat", arguments: ["peer:2:42"]), .allow(.openChat))
        XCTAssertEqual(reader.call("plugin.openChat", arguments: ["not a peer"]), .deny("invalidArguments"))
        let writer = LoomAppPolicy(grants: ["chats.read", "messages.write", "root"])
        XCTAssertEqual(writer.grants, ["chats.read", "messages.write"])
        XCTAssertEqual(writer.call("telegram.write.sendText", arguments: ["peer:0:9", "hi"]), .allow(.write(.sendText)))
        XCTAssertEqual(writer.call("telegram.write.undo", arguments: ["tok"]), .allow(.write(.undo)))
        XCTAssertEqual(writer.call("telegram.chats.filtered", arguments: []), .deny("readsUseSubscribe"))
        XCTAssertEqual(writer.call("plugin.notify", arguments: ["x"]), .deny("unknownFunction"))
    }
}
