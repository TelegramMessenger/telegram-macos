@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientMessagePrivacyTests: XCTestCase {
    func testConfigValuesConvertBooleansNumbersStringsAndCollections() {
        XCTAssertEqual(ClientAccount.configValue(true), .bool(true))
        XCTAssertEqual(ClientAccount.configValue(false), .bool(false))
        XCTAssertEqual(ClientAccount.configValue(NSNumber(value: true)), .bool(true))
        XCTAssertEqual(ClientAccount.configValue(NSNumber(value: false)), .bool(false))
        XCTAssertEqual(ClientAccount.configValue(NSNumber(value: 850)), .int(850))
        XCTAssertEqual(ClientAccount.configValue(10000.0), .int(10000))
        XCTAssertEqual(ClientAccount.configValue(1.5), .double(1.5))
        XCTAssertEqual(ClientAccount.configValue(Int32(42)), .int(42))
        XCTAssertEqual(ClientAccount.configValue(Int64(99)), .int(99))
        XCTAssertEqual(ClientAccount.configValue("ok"), .string("ok"))
        XCTAssertEqual(ClientAccount.configValue([1, "two", true] as [Any]), .list([.int(1), .string("two"), .bool(true)]))
        XCTAssertEqual(ClientAccount.configValue(["k": 7] as [String: Any]), .record(LoomRecord(["k": .int(7)])))
        XCTAssertEqual(ClientAccount.configValue(nil), .null)
    }

    func testMessageSelectionEncodesEveryMode() {
        XCTAssertEqual(ClientAccount.messageSelection(.everybody), ["mode": "everyone", "price": 0, "nanos": 0])
        XCTAssertEqual(ClientAccount.messageSelection(.requirePremium), ["mode": "contacts", "price": 0, "nanos": 0])
        XCTAssertEqual(ClientAccount.messageSelection(.paidMessages(StarsAmount(value: 25, nanos: 0))), ["mode": "paid", "price": 25, "nanos": 0])
    }

    func testMessagesPrivacySwitchesModesEditsPriceAndUpdatesFeeExceptions() throws {
        let sample = try SampleApp(self)
        var configuration = AppConfiguration.defaultValue
        configuration.data = [
            "new_noncontact_peers_require_premium_without_ownpremium": true,
            "stars_paid_messages_available": true,
            "stars_paid_message_amount_max": 5000.0,
            "stars_paid_message_commission_permille": 850.0,
        ]
        let entry = configuration
        let _ = sample.account.postbox.transaction { transaction in
            transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in PreferencesEntry(entry) }
        }.start()
        try sample.open("privacy", "Privacy and Security")
        try sample.open("messages", "Messages")
        try sample.settle("messages config") {
            sample.page?.value("selection").fields?["mode"] == "everyone"
                && sample.page?.value("freeContacts") == true
                && sample.page?.value("paidAvailable") == true
                && sample.page?.value("priceCap") == 5000
                && sample.page?.value("commissionRate") == 850
        }
        try sample.tap("charge")
        try sample.settle("paid selection") {
            sample.page?.value("selection").fields?["mode"] == "paid"
                && sample.page?.value("selection").fields?["price"] == 10
        }
        _ = sample.page?.send("edit", ["price"])
        try sample.settle("price modal") { sample.sheet == "Price for each Message" }
        _ = sample.app.screens["modal"]?.send("input", ["price", "42"])
        _ = sample.app.screens["modal"]?.send("primary")
        try sample.settle("edited price") {
            sample.app.screens["modal"] == nil && sample.page?.value("selection").fields?["price"] == 42
        }
        try sample.open("exceptions", "Remove Fee")
        try sample.sheet("add", "Remove Fee", close: "modal-primary") { try sample.tap("Ada Park") }
        try sample.settle("picked fee exception") { sample.shows("Ada Park") }
        try sample.back("Messages")
        try sample.settle("updated exception count") {
            sample.page?.value("exceptionCount") == 1 && sample.page?.value("exceptionsChanged") == true
        }
        try sample.back("Privacy and Security")
        try sample.settle("messages summary") { sample.texts("messages") == ["Messages", "42 Stars"] }
    }
}

final class ClientLogoutAndAboutTests: SampleProfileTests {
    func testLogoutSheetOpensFromHeaderAndEditProfileAndNavigatesToStorage() throws {
        let run = try sample()
        _ = try run.open(SamplePeers.id(1))
        run.pages?.section("headerLogout")
        XCTAssertTrue(run.wait { run.modal != nil && run.shown("modal")?["button"] == .string(run.labels.text("LogoutOptions.LogOut")) && run.shown("modal")?["destructive"] == true })
        XCTAssertTrue(run.wait { run.modal?.value("canAddAccount") == true })
        try run.tap("clearCache")
        XCTAssertTrue(run.wait { run.modal == nil && run.shown("page")?["title"] == .string(run.labels.text("Telegram.DataAndStorageViewController")) })
        run.pages?.editProfile()
        XCTAssertTrue(run.wait { run.page?.value("data") != .null })
        _ = run.page?.send("open", ["logout"])
        XCTAssertTrue(run.wait { run.modal != nil && run.shown("modal")?["destructive"] == true })
        _ = run.modal?.send("primary")
        let dialog = try run.dialog("cancel")
        XCTAssertEqual(dialog["title"], run.labels.text("Account.Confirm.Logout"))
        XCTAssertEqual(dialog["text"], run.labels.text("Account.Confirm.LogoutText"))
        run.pages?.closeModal()
    }

    func testAboutSheetRendersVersionAndYear() throws {
        let run = try sample()
        _ = try run.open(SamplePeers.id(1))
        run.pages?.show("settings.about", [:])
        XCTAssertTrue(run.wait { run.modal != nil && run.modal?.value("info").fields?["channel"] == "PORTABLE" })
        XCTAssertEqual(run.shown("modal")?["button"], "")
        XCTAssertEqual(run.modal?.value("info").fields?["version"], .string(ClientApp.version))
        run.pages?.closeModal()
    }
}
