@testable import ClientApp
@testable import ClientSecurity
import ClientSession
import ClientTestSupport
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientPasscodeTests: XCTestCase {
    private func locked(_ sample: SampleApp) throws { try sample.settle("lock screen") { sample.shows("passcode") && sample.app.lock.screen.editing } }

    private func unlock(_ sample: SampleApp, _ passcode: String) throws {
        try locked(sample)
        sample.type(passcode)
        sample.press("enter")
        try sample.settle("unlocked window") { !sample.app.lock.isLocked && !sample.shows("lock") }
    }

    private func protected(_ passcode: String) throws -> SampleApp {
        let sample = try SampleApp(self)
        try sample.app.lock.vault.enable(passcode)
        sample.app.lock.refresh()
        return sample
    }

    private func settings(_ sample: SampleApp) throws {
        try sample.open("privacy", "Privacy and Security")
        try sample.open("passcode", "Passcode")
    }

    private func fill(_ sample: SampleApp, _ passcodes: String..., next: String) throws {
        try sample.settle("focused field") { sample.page?.editing == true }
        for (index, passcode) in passcodes.enumerated() {
            if index > 0 { sample.press("tab") }
            sample.type(passcode)
        }
        try sample.act("Done")
        try sample.settle(next) { sample.shows(next) }
    }

    func testAPasscodeIsSetChangedAndTurnedOff() throws {
        let sample = try SampleApp(self), vault = sample.app.lock.vault
        try settings(sample)
        XCTAssertEqual(sample.app.window?.value("lockable"), false)
        try sample.tap("turnOn")
        try fill(sample, "first", "other", next: "passcodes are different")
        XCTAssertNil(vault.passcode)
        sample.press("tab")
        try fill(sample, "first", "first", next: "turnOff")
        try sample.settle("lock button") { sample.app.window?.value("lockable") == true }
        try sample.open("change", "Change Passcode")
        try fill(sample, "wrong", "second", "second", next: "invalid passcode")
        XCTAssertEqual(vault.unlock("first"), .accepted)
        try fill(sample, "first", next: "turnOff")
        XCTAssertEqual(vault.unlock("second"), .accepted)
        try sample.open("turnOff", "Disable Passcode")
        try fill(sample, "first", next: "invalid passcode")
        XCTAssertNotNil(vault.passcode)
        try fill(sample, "second", next: "turnOn")
        XCTAssertNil(vault.passcode)
        try sample.back("Privacy and Security")
        try sample.settle("status") { sample.texts("passcode").last == "Off" }
    }

    func testTheClientStartsLockedAndOpensItsDataWithThePasscode() throws {
        let sample = try SampleApp(self, passcode: "right")
        try locked(sample)
        XCTAssertNil(sample.app.session)
        XCTAssertTrue(sample.app.screens.isEmpty)
        try unlock(sample, "right")
        XCTAssertNotNil(sample.app.session)
        try sample.enter(self)
    }

    func testLockingHidesTheAccountAndDismissesWhatIsOpen() throws {
        let sample = try protected("right"), app = sample.app, window = try XCTUnwrap(app.window)
        let name = try XCTUnwrap(first(sample.account.postbox.loadedPeerWithId(sample.account.peerId)) as? TelegramUser).firstName ?? ""
        var answers: [String] = [], picks = 0
        try sample.open("notifications", "Notifications")
        XCTAssertTrue(sample.visible.contains { $0.contains(name) })
        app.ask(ClientDialog(text: "Delete?")) { answers.append($0) }
        app.choose([["id": "pin", "title": "Pin"]]) { _ in picks += 1 }
        let modal = try app.screen("client.profile", libraries: { _ in })
        app.place(modal, "modal")
        app.show(["modal": ["title": "Mira", "button": "", "destructive": false, "loading": false]])
        try sample.settle("menu") { sample.shows("menu") && sample.shows("dialog") && sample.shows("modal") }

        app.lock.lock()
        try locked(sample)
        XCTAssertEqual(answers, ["cancel"])
        var ids: Set<String> = []
        window.root.forEachDescendant { if !$0.style.id.isEmpty { ids.insert($0.style.id) } }
        XCTAssertEqual(ids, ["lock"])
        XCTAssertFalse(sample.visible.contains { $0.contains(name) || $0.contains("Notifications") })
        XCTAssertEqual([window.value("menu"), window.value("dialog"), window.value("modal")], [.null, .null, .null])

        app.ask(ClientDialog(text: "New message from Mira")) { answers.append($0) }
        app.choose([["id": "pin", "title": "Pin"]]) { _ in picks += 1 }
        for name in ["pageClosed", "settingsClosed", "menuPick"] { _ = window.emitted?(name, [0]) }
        XCTAssertEqual(Desktop.back?(), false)
        XCTAssertEqual(Desktop.taken?("pagedown"), false)
        try sample.settle("lock screen alone") { !sample.shows("dialog") && !sample.shows("menu") }
        XCTAssertEqual(answers, ["cancel", "cancel"])
        XCTAssertEqual(picks, 0)

        try unlock(sample, "right")
        try sample.settle("page") { sample.title == "Notifications" && sample.shows("settings") }
        XCTAssertFalse(sample.shows("dialog") || sample.shows("menu") || sample.shows("modal"))
    }

    func testWrongPasscodesAreRefusedAndWaitedOut() throws {
        let sample = try SampleApp(self, passcode: "right")
        try locked(sample)
        for text in ["invalid passcode", "invalid passcode", "Too many attempts. Try again in 5 seconds."] {
            sample.type("wrong")
            sample.press("enter")
            try sample.settle(text) { sample.shows(text) && sample.app.lock.screen.text(ClientLock.field).isEmpty }
            try locked(sample)
        }
        sample.type("right")
        sample.press("enter")
        try sample.settle("refusal") { sample.app.lock.screen.text(ClientLock.field).isEmpty }
        XCTAssertTrue(sample.app.lock.isLocked)
        XCTAssertGreaterThan(try ClientVault(root: sample.app.lock.vault.root).wait, 0)
        try sample.settle("end of the wait") { sample.app.lock.vault.wait == 0 }
        try unlock(sample, "right")
        try sample.enter(self, opensSettings: false)
    }

    func testTheClientLocksWhenTheUserIsAway() throws {
        let sample = try protected("right"), lock = try XCTUnwrap(sample.app.lock)
        lock.check(idle: 299)
        XCTAssertFalse(lock.isLocked)
        lock.check(idle: 300)
        XCTAssertTrue(lock.isLocked)
        try unlock(sample, "right")
        try settings(sample)
        for (row, value, idle, locks) in [(0, "Disabled", 1_000_000, false), (1, "If away for 1 minutes", 60, true)] as [(Int, String, TimeInterval, Bool)] {
            try sample.tap("autoLock")
            try sample.settle("menu") { sample.shows("menu") }
            _ = sample.app.window?.emitted?("menuPick", [.int(row)])
            try sample.settle(value) { sample.shows(value) }
            lock.check(idle: idle)
            XCTAssertEqual(lock.isLocked, locks, value)
        }
    }

    func testALinkWaitsForThePasscode() throws {
        let sample = try protected("right"), app = sample.app
        func chat() -> String? { app.window?.value("chat").fields?["title"]?.asString }
        app.lock.lock()
        try locked(sample)
        for link in ["tg://resolve?domain=mira", "https://t.me/cloud_diary_sample"] { app.visit(link) }
        sample.draw(20)
        XCTAssertNil(chat())
        XCTAssertFalse(sample.visible.contains { $0.contains("Mira") || $0.contains("Cloud Diary") })
        try unlock(sample, "right")
        try sample.settle("channel") { chat() == "Cloud Diary" }
    }

    func testAForgottenPasscodeOffersToLogOut() throws {
        let sample = try protected("right"), app = sample.app, root = app.lock.vault.root
        app.lock.lock()
        try locked(sample)
        for answer in ["dialog-cancel", "escape"] {
            XCTAssertTrue(app.lock.screen.send("link", [""]))
            try sample.settle("question") { sample.dialog.hasPrefix("This will log out of all accounts and erase") }
            if answer == "escape" { XCTAssertEqual(Desktop.back?(), true) } else { try sample.tap(answer) }
            try sample.settle("no question") { sample.dialog.isEmpty }
            XCTAssertTrue(app.lock.isLocked)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/" + ClientEraser.marker))
        try unlock(sample, "right")
    }

    func testEveryAccountIsLoggedOut() throws {
        _ = clientTestLogs
        for online in [false, true] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("client-tests-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let session = try ClientSession(vault: ClientVault(root: root.path), testing: true, version: "1", device: "test", online: online)
            let ids = try XCTUnwrap(first(session.manager.transaction { manager in (0 ..< 2).map { _ in manager.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))]) } }))
            let leaving = session.logoutAll().start()
            defer { leaving.dispose() }
            let records = try XCTUnwrap(first(session.manager.accountRecords() |> map(\.records)) { $0.allSatisfy { $0.attributes.contains { if case .loggedOut = $0 { true } else { false } } } })
            XCTAssertEqual(Set(records.map(\.id)), online ? Set(ids) : [])
        }
    }

    func testAPasscodeIsInNoPageLogOrFile() throws {
        var logged: [String] = []
        Log.record = { logged.append($0) }
        defer { (Log.record, Log.verbose) = (nil, false) }
        let secret = "typed-secret-1", sample = try SampleApp(self, ["--verbose"])
        try settings(sample)
        try sample.tap("turnOn")
        try fill(sample, secret, secret, next: "turnOff")
        sample.app.lock.lock()
        try locked(sample)
        sample.type(secret + "2")
        sample.press("enter")
        try sample.settle("refusal") { sample.shows("invalid passcode") }
        try unlock(sample, secret)
        XCTAssertFalse(sample.texts().contains { $0.contains(secret) })
        XCTAssertFalse(logged.isEmpty)
        XCTAssertFalse(logged.contains { $0.contains(secret) })
        XCTAssertEqual(try sample.written().filter { $0.data.range(of: Data(secret.utf8)) != nil }.map(\.name), [])
    }
}
