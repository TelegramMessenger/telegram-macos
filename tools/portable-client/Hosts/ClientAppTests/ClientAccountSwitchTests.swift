@testable import ClientApp
import Foundation
import LoomCore
import TelegramCore
import XCTest

final class ClientAccountSwitchTests: XCTestCase {
    private func addAccount(_ sample: SampleApp) throws {
        try sample.tap("addAccount")
        try sample.settle("new account") { sample.shows("settings-open") && sample.app.screens["chats"] != nil }
    }

    func testSwitchClearsThePreviousComposer() throws {
        let sample = try SampleApp(self)
        try addAccount(sample)
        let window = try XCTUnwrap(sample.app.window)
        let row = Value.string("chat-\(SamplePeers.id(7, Namespaces.Peer.CloudGroup).toInt64())")
        func open() throws {
            let chats = try XCTUnwrap(sample.app.screens["chats"])
            XCTAssertTrue(chats.send("open", [row]))
            try sample.settle("chat") { sample.shows("attach") && (sample.app.screens["history"]?.count("rows") ?? 0) > 1 }
        }
        func menu(_ label: String) throws {
            let history = try XCTUnwrap(sample.app.screens["history"])
            let key = try XCTUnwrap(history.value("rows").asList?.last?.fields?["k"])
            XCTAssertEqual(history.emitted?("drawnRow", [key, "menu"]), true)
            try sample.tap(label)
        }
        func checkEmptyComposer(line: UInt = #line) {
            XCTAssertEqual(window.value("attached"), [], line: line)
            XCTAssertEqual(window.value("attachedLast"), "", line: line)
            XCTAssertEqual(window.value("draft"), "", line: line)
            XCTAssertEqual(window.value("quote"), .null, line: line)
            XCTAssertEqual(window.value("forwarding"), "", line: line)
        }
        try open()
        try menu("Reply")
        try sample.settle("reply") { window.value("quote") != .null }
        sample.type("For this account only")
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/sample/notes.txt").standardized
        XCTAssertEqual(window.emitted?("dropped", [[.string(file.path)]]), true)
        try sample.settle("staged file") { window.value("attached").asList?.first?.fields?["ready"] == true }
        let item = try XCTUnwrap(window.value("attached").asList?.first?.fields)
        XCTAssertEqual(item["name"], "notes.txt")
        XCTAssertEqual(window.value("attachedLast"), item["id"])
        try menu("Forward")
        try sample.settle("forward") { window.value("forwarding") != "" }
        XCTAssertEqual(window.value("draft"), "For this account only")
        XCTAssertNotEqual(window.value("quote"), .null)
        try sample.tap("settings-open")
        try sample.tap("account:\(sample.account.id.int64)")
        try sample.settle("switched") { sample.shows("settings-open") && sample.app.screens["history"] == nil }
        XCTAssertEqual(window.value("chat"), .null)
        checkEmptyComposer()
        try open()
        checkEmptyComposer()
    }

    func testAccountMenuAndExceptionMenuStaySeparate() throws {
        let sample = try SampleApp(self)
        try addAccount(sample)
        let window = try XCTUnwrap(sample.app.window)
        try sample.tap("settings-open")
        let account = "account:\(sample.account.id.int64)"
        try sample.settle("first account") { sample.shows(account) }
        let settings = try XCTUnwrap(sample.app.screens["settings"])
        XCTAssertTrue(settings.send("open", ["headerMenu"]))
        try sample.settle("account actions") { sample.shows("Log Out") }
        XCTAssertEqual(window.value("menu").asList?.compactMap { $0.fields?["id"]?.asString }, ["addAccount", "headerEdit", "headerLogout"])
        _ = window.emitted?("menuClosed", [])
        try sample.settle("closed") { window.value("menu") == .null }
        try sample.tap(account, button: 1)
        try sample.settle("inactive account") { sample.shows("Remove Account") }
        XCTAssertEqual(window.count("menu"), 1)
        XCTAssertFalse(sample.shows("Open In Window"))
        try sample.tap("Remove Account")
        try sample.tap("dialog-cancel")
        try sample.open("notifications", "Notifications")
        try sample.open("privateChats", "Private Chats")
        try sample.tap("Tomas Berg", button: 1)
        try sample.settle("exception") { sample.shows("Remove from Exceptions") }
        XCTAssertFalse(sample.shows("Remove Account"))
        try sample.tap("Remove from Exceptions")
        try sample.settle("removed") { !sample.shows("Tomas Berg") }
        try sample.tap("addException")
        try sample.settle("peer picker") { sample.shows("Oskar Holm") }
        sample.app.session.switchToAccount(sample.account.id)
        try sample.settle("switched") { sample.shows("settings-open") && sample.app.screens["settings"] == nil }
        XCTAssertNil(sample.app.screens["modal"])
        XCTAssertNil(sample.page)
        for key in ["menu", "dialog", "modal", "page"] { XCTAssertEqual(window.value(key), .null, key) }
        try sample.tap("settings-open")
        try sample.open("notifications", "Notifications")
        try sample.open("privateChats", "Private Chats")
        try sample.settle("own exception") { sample.shows("Tomas Berg") }
    }
}
