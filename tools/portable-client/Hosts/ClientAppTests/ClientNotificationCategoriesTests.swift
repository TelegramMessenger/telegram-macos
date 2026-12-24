@testable import ClientApp
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientNotificationCategoriesTests: XCTestCase {
    private let mira = SamplePeers.id(2), tomas = SamplePeers.id(3), group = SamplePeers.id(7, Namespaces.Peer.CloudGroup)

    func testPagesReadBackEveryChangeFromTheDatabase() throws {
        let sample = try SampleApp(self), account = try XCTUnwrap(sample.app.main?.pages.account)
        func page(_ operation: LoomAppDataRead, _ arguments: [Value], _ line: UInt = #line, where matches: @escaping ([String: Value]) -> Bool = { _ in true }) throws -> [String: Value] {
            let request = try XCTUnwrap(LoomReadRequest(operation, arguments)), answers = Signal<Value, NoError> { subscriber in ActionDisposable(action: account.start(request) { subscriber.putNext($0.value) }) }
            return try XCTUnwrap(first(answers, line, where: { $0.fields.map { $0["ready"] != false && matches($0) } == true })?.fields)
        }
        func category(_ name: String, _ line: UInt = #line, where matches: @escaping ([String: Value]) -> Bool = { _ in true }) throws -> [String: Value] { try page(.notificationCategory, [.string(name)], line, where: matches) }
        func perform(_ operation: LoomAppDataAction, _ arguments: [Value]) throws { account.perform(try XCTUnwrap(LoomActionRequest(operation, arguments)), LoomCall { _, _ in }) }
        func exception(_ record: [String: Value], _ id: PeerId) -> [String: Value]? { record["exceptions"]?.asList?.compactMap(\.fields).first { $0["id"]?.asString == String(id.toInt64()) } }
        let own = Value.string(String(mira.toInt64()))
        let close = account.start(try XCTUnwrap(LoomReadRequest(.notificationPreferences, []))) { _ in }
        defer { close() }

        var private_ = try category("privateChats") { exception($0, self.tomas) != nil }
        XCTAssertEqual([private_["enabled"], private_["displayPreviews"], exception(private_, tomas)?["mute"], exception(private_, tomas)?["user"]?.fields?["firstName"]], [true, true, "muted", "Tomas"])
        XCTAssertEqual(exception(private_, group)?["kind"], "legacyGroup")

        try perform(.toggleNotificationCategory, ["privateChats"])
        try perform(.toggleCategoryPreviews, ["privateChats"])
        private_ = try category("privateChats") { $0["enabled"] == false && $0["displayPreviews"] == false }
        XCTAssertEqual(try category("groupChats")["enabled"], true)

        try perform(.saveException, [own, "privateChats", "on", "off", "modern.2"])
        private_ = try category("privateChats") { exception($0, self.mira)?["previews"] == "hide" && exception($0, self.mira)?["tone"] != "default" }
        XCTAssertEqual(exception(private_, mira)?["mute"], "unmuted")
        let sheet = try page(.notificationException, [own, "privateChats"])
        XCTAssertEqual([sheet["mute"], sheet["displayPreviews"], sheet["enabled"], sheet["categoryDisplayPreviews"], sheet["tone"]], ["unmuted", "hide", false, false, "modern.2"])

        try perform(.removeExceptions, ["privateChats", [.string(String(tomas.toInt64())), own]])
        private_ = try category("privateChats") { exception($0, self.tomas)?["mute"] == "default" && exception($0, self.mira)?["mute"] == "default" }
        XCTAssertEqual([exception(private_, mira)?["tone"], exception(private_, mira)?["previews"]], ["default", "default"])

        try perform(.setNotificationTone, [["kind": "reactions"], "none"])
        XCTAssertEqual(try page(.reactionNotifications, []) { $0["sound"] == "none" }["messages"], "contacts")
        XCTAssertEqual(try page(.notificationSounds, [["kind": "reactions"]]) { $0["tone"] != .null }["tone"], "none")

        try perform(.resetNotifications, [])
        XCTAssertEqual(try category("channels") { $0["exceptions"] == [] }["exceptions"], [])
    }

    func testEveryPageOpensAndCloses() throws {
        let sample = try SampleApp(self), noor = SamplePeers.id(5), news = SamplePeers.id(8, Namespaces.Peer.CloudChannel)
        try sample.open("notifications", "Notifications")
        for (category, title, peer, name) in [("privateChats", "Private Chats", tomas, "Tomas Berg"), ("groupChats", "Group Chats", group, "Design Review"), ("channels", "Channels", news, "Layout News"), ("stories", "Stories", noor, "Noor Haddad")] {
            try sample.open(category, title)
            try sample.open("sound", "Notification Sound")
            try sample.back(title)
            try sample.sheet(String(peer.toInt64()), name)
            try sample.sheet("addException", "Add an Exception")
            try sample.back("Notifications")
        }
        try sample.open("reactions", "Reactions")
        try sample.open("sound", "Notification Sound")
        try sample.back("Reactions")
        try sample.back("Notifications")
        try sample.leave()
    }

    func testASwitchIsSavedAndShownInTheOverview() throws {
        let sample = try SampleApp(self)
        try sample.open("notifications", "Notifications")
        try sample.settle("overview") { sample.texts("groupChats") == ["Group Chats", "1 exception", "On"] }
        try sample.open("groupChats", "Group Chats")
        try sample.tap("enabled")
        try sample.back("Notifications")
        try sample.settle("saved switch") { sample.texts("groupChats") == ["Group Chats", "1 exception", "Off"] }
        XCTAssertEqual(sample.texts("privateChats").last, "On")
        try sample.open("reactions", "Reactions")
        try sample.tap("from")
        try sample.tap("Everyone")
        try sample.settle("sender") { sample.texts("from") == ["From", "Everyone"] }
        try sample.open("sound", "Notification Sound")
        try sample.tap("upload")
        try sample.settle("notice") { sample.dialog == "Unavailable" }
        try sample.tap("primary")
        try sample.tap("none")
        try sample.back("Reactions")
        try sample.settle("sound") { sample.texts("sound") == ["Sound", "None"] }
    }

    func testAnExceptionIsAddedChangedAndRemoved() throws {
        let sample = try SampleApp(self), oskar = "6"
        try sample.open("notifications", "Notifications")
        try sample.open("privateChats", "Private Chats")
        try sample.tap("addException")
        try sample.settle("picker") { sample.shows("Oskar Holm") }
        XCTAssertFalse(sample.shows("Design Review"))
        sample.type("osk")
        try sample.settle("search") { !sample.shows("Noor Haddad") }
        try sample.sheet("Oskar Holm", "Oskar Holm", close: "modal-primary") { try sample.tap("alwaysOff") }
        try sample.settle("new exception") { sample.texts(oskar) == ["Oskar Holm", "Always Off"] }
        try sample.sheet(oskar, "Oskar Holm", close: "modal-primary") {
            try sample.tap("alwaysOn")
            try sample.tap("previewOff")
        }
        try sample.settle("changed exception") { sample.texts(oskar) == ["Oskar Holm", "Always On, Hide Preview"] }
        try sample.tap(oskar, button: 1)
        try sample.tap("Remove from Exceptions")
        try sample.settle("removed exception") { !sample.shows(oskar) }
        XCTAssertTrue(sample.shows("Tomas Berg"))
        try sample.tap("deleteAll")
        try sample.tap("primary")
        try sample.settle("empty list") { !sample.shows("Tomas Berg") }
        try sample.back("Notifications")
        try sample.settle("other categories") { sample.texts("privateChats") == ["Private Chats", "On"] && sample.texts("channels") == ["Channels", "1 exception", "On"] }
    }
}
