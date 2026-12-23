@testable import ClientApp
import LoomCore
import XCTest

final class ClientPrivacyScreensTests: XCTestCase {
    func testLoggedInWebsitesListAndRevokeFlow() throws {
        let sample = try SampleApp(self)
        try sample.open("privacy", "Privacy and Security")
        try sample.settle("webSessions row") { sample.shows("webSessions") }
        try sample.open("webSessions", "Logged In with Telegram")
        try sample.settle("sample websites") { sample.shows("session-401") && sample.shows("session-402") }

        _ = sample.page?.send("logout", ["401"])
        try sample.settle("revoke dialog") { !sample.dialog.isEmpty }
        try sample.tap("dialog-ok")
        try sample.settle("session 401 removed") { !sample.shows("session-401") && sample.shows("session-402") }

        try sample.tap("logoutAll")
        try sample.settle("revoke all dialog") { !sample.dialog.isEmpty }
        try sample.tap("dialog-ok")
        try sample.settle("returns to privacy") { sample.title == "Privacy and Security" }
        try sample.settle("webSessions hidden") { !sample.shows("webSessions") }
    }

    func testGlobalAutoDeleteTimerUpdatesAndSaves() throws {
        let sample = try SampleApp(self)
        try sample.open("privacy", "Privacy and Security")
        try sample.open("globalTimer", "Auto-Delete Messages")
        try sample.settle("timer presets") { sample.shows("0") && sample.shows("86400") }

        try sample.tap("86400")
        try sample.settle("confirm timer") { !sample.dialog.isEmpty }
        try sample.tap("dialog-ok")
        try sample.settle("dialog dismissed") { sample.dialog.isEmpty }
        XCTAssertEqual(sample.page?.value("selectedSeconds").asInt, 86400)

        try sample.back("Privacy and Security")
        try sample.settle("timer reflected") { sample.page?.value("defaultTimer").fields?["seconds"] == .int(86400) }

        try sample.open("globalTimer", "Auto-Delete Messages")
        try sample.settle("timer off option") { sample.shows("0") }
        try sample.tap("0")
        XCTAssertEqual(sample.page?.value("selectedSeconds").asInt, 0)
        try sample.back("Privacy and Security")
        try sample.settle("timer reset") { sample.page?.value("defaultTimer").fields?["seconds"] == .int(0) }
    }

    func testClearPaymentInfoModalConfirmsAndDismisses() throws {
        let sample = try SampleApp(self)
        try sample.open("privacy", "Privacy and Security")
        sample.app.main?.pages.show("settings.privacy.payment")
        try sample.settle("payment modal") { sample.sheet == "Clear payment info" }
        XCTAssertEqual(sample.app.window?.value("modal").fields?["destructive"], .bool(true))

        try sample.tap("modal-primary")
        try sample.settle("confirm step") { sample.app.screens["modal"]?.value("confirming") == .bool(true) }
        try sample.tap("modal-primary")
        try sample.settle("modal closed") { sample.sheet.isEmpty }
    }

    func testArchiveSettingsTogglesFields() throws {
        let sample = try SampleApp(self)
        try sample.open("privacy", "Privacy and Security")
        sample.app.main?.pages.open("settings.archive")
        try sample.settle("archive page") { sample.title == "Archive Settings" && sample.shows("unmuted") && sample.shows("folders") && sample.shows("newChats") }

        let unmuted = sample.page?.value("settings").fields?["keepArchivedUnmuted"], folders = sample.page?.value("settings").fields?["keepArchivedFolders"]
        try sample.tap("unmuted")
        try sample.settle("unmuted switched") { sample.page?.value("settings").fields?["keepArchivedUnmuted"] == .bool(unmuted != .bool(true)) }
        try sample.tap("folders")
        try sample.settle("folders switched") { sample.page?.value("settings").fields?["keepArchivedFolders"] == .bool(folders != .bool(true)) }
    }
}
