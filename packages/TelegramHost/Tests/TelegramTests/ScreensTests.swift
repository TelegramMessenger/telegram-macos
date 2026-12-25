import Foundation
import PlatformServices
import TelegramUtils
import XCTest

final class ScreensTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func run(_ arguments: [String]) throws -> (status: Int32, elements: [[String: Any]], log: String) {
        let tree = folder.appendingPathComponent("tree.json"), output = Pipe(), process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Telegram")
        process.arguments = ["--root", folder.appendingPathComponent("root").path] + arguments + ["--shot", folder.appendingPathComponent("shot.png").path, "--tree", tree.path]
        process.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path]) { $1 }
        process.standardError = output
        try process.run()
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let saved = try? JSONSerialization.jsonObject(with: Data(contentsOf: tree)) as? [[String: Any]]
        return (process.terminationStatus, saved ?? [], log)
    }

    private func shown(_ arguments: String...) throws -> [[String: Any]] {
        let result = try run(["--day", "--wait", "3"] + arguments)
        XCTAssertEqual(result.status, 0, result.log)
        return result.elements
    }

    private func page(_ arguments: String..., shows text: String) throws -> Set<String> {
        var page: Set<String> = []
        for seconds in [3, 10, 30] where !page.contains(text) {
            page = try texts(run(["--day", "--wait", String(seconds)] + arguments).elements)
        }
        XCTAssertTrue(page.contains(text), "\(page)")
        return page
    }

    private func texts(_ elements: [[String: Any]]) -> Set<String> { Set(elements.compactMap { $0["text"] as? String }) }

    private func isOn(_ id: String, _ elements: [[String: Any]]) -> Bool? {
        let row = elements.drop { $0["id"] as? String != id }
        return (row.first { $0["kind"] as? String == "toggle" }?["value"] as? NSNumber)?.boolValue
    }

    func testTheListOfCountriesIsFoundNextToTheProgram() {
        XCTAssertTrue(loadCountryCodes().contains { $0.id == "DE" && $0.countryCodes.first?.code == "49" })
    }

    func testThePhoneStepNamesTheCountryOfAPastedNumber() throws {
        let page = try page("--tap", "cancel", "--wait", "1", "--commit", "+79990000000", "--wait", "1", shows: "🇷🇺 Russia")
        XCTAssertTrue(page.contains { $0.filter(\.isNumber) == "9990000000" }, "\(page)")
    }

    func testGeneralSettingsShowTheEnglishStrings() throws {
        let page = try texts(shown("--open", "settings.general"))
        XCTAssertTrue(page.isSuperset(of: ["Power Saving Mode", "Check Spelling While Typing"]), "\(page)")
    }

    func testEscapeKeepsTheFirstPage() throws {
        let page = try texts(shown("--open", "settings.general", "--key", "escape", "--wait", "2"))
        XCTAssertTrue(page.contains("Check Spelling While Typing"), "\(page)")
    }

    func testAShortcutIsRecordedFromTheKeyboard() throws {
        let record = ["--open", "settings.shortcuts", "--size", "900x1650", "--tap", "toggle_camera", "--wait", "1"]
        let recording = "Press a shortcut…", changed = "Reset"
        XCTAssertTrue(try texts(run(["--day", "--wait", "3"] + record).elements).contains(recording))
        let set = try texts(run(["--day", "--wait", "3"] + record + ["--key", "ctrl+g", "--wait", "1"]).elements)
        XCTAssertTrue(set.contains(changed) && !set.contains(recording), "\(set)")
        let stopped = try texts(run(["--day", "--wait", "3"] + record + ["--key", "escape", "--wait", "1"]).elements)
        XCTAssertFalse(stopped.contains(changed) || stopped.contains(recording), "\(stopped)")
    }

    func testASecondCopyStopsWithoutTouchingTheFolder() throws {
        let root = folder.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let lock = try XCTUnwrap(PlatformFileLock.hold(root.appendingPathComponent("lock").path))
        let second = try withExtendedLifetime(lock) { try run(["--wait", "1"]) }
        XCTAssertNotEqual(second.status, 0)
        XCTAssertTrue(second.log.contains("Telegram is already running with this folder"), second.log)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["lock"])
    }

    func testPowerSavingOpensFromItsRowAndEscapeGoesBack() throws {
        let saving = "Autoplay Videos", general = "Check Spelling While Typing"
        XCTAssertTrue(try texts(shown("--open", "settings.general", "--tap", "liteMode", "--wait", "2")).contains(saving))
        let back = try texts(shown("--open", "settings.general", "--tap", "liteMode", "--wait", "2", "--key", "escape", "--wait", "2"))
        XCTAssertTrue(back.contains(general) && !back.contains(saving), "\(back)")
    }

    func testAnUnknownScreenOfAnOpenedAccountEndsTheProgramToo() throws {
        let result = try run(["--sample", folder.path, "--open", "no.such.screen", "--wait", "5"])
        XCTAssertEqual(result.status, 1, result.log)
        XCTAssertTrue(result.log.contains("no.such.screen can't be opened"), result.log)
    }

    func testAPageThatNeedsACallerEndsTheProgramToo() throws {
        let result = try run(["--sample", folder.path, "--open", "peermedia.list", "--wait", "5"])
        XCTAssertEqual(result.status, 1, result.log)
        XCTAssertTrue(result.log.contains("peermedia.list can't be opened"), result.log)
    }

    func testARowWhosePageIsNotInTheProgramSaysSoAndLeavesTheSettingsBehind() throws {
        let said = "An error occurred. Please try again later."
        for row in ["clearCache", "changePhoneNumber", "setPasscode"] {
            let page = try texts(shown("--sample", folder.path, "--open", "settings.logout", "--tap", row, "--wait", "2"))
            XCTAssertTrue(page.contains(said) && page.contains("Power Saving Mode"), "\(row): \(page)")
        }
    }

    func testACardOpensOverTheSettingsPage() throws {
        let page = try texts(shown("--sample", folder.path, "--open", "settings.logout", "--key", "escape", "--wait", "2"))
        XCTAssertTrue(page.contains("Power Saving Mode"), "\(page)")
    }

    func testThePremiumLimitOpensWithTheScreensOfThePackage() throws {
        let page = try page("--sample", folder.path, "--open", "premium.limit", shows: "Limit Reached")
        XCTAssertTrue(page.contains("Increase Limit"), "\(page)")
    }

    func testTheAvatarConstructorOpensWithTheScreensOfThePackage() throws {
        let page = try page("--sample", folder.path, "--open", "avatar.constructor", shows: "Monogram")
        XCTAssertTrue(page.isSuperset(of: ["Emoji", "Sticker", "Background"]), "\(page)")
    }

    func testAChangedSwitchIsKeptForTheNextStart() throws {
        XCTAssertEqual(try isOn("video", shown("--open", "settings.litemode")), true)
        XCTAssertEqual(try isOn("video", shown("--open", "settings.litemode", "--tap", "video", "--wait", "1")), false)
        let next = try shown("--open", "settings.litemode")
        XCTAssertEqual(isOn("video", next), false)
        XCTAssertEqual(isOn("gif", next), true)
    }

    func testWithoutAnAccountTheSignInIsShownAndLeadsToThePhoneNumber() throws {
        XCTAssertTrue(try page(shows: "Log in to Telegram by QR Code").contains("Log in by phone number"))
        XCTAssertFalse(try page("--tap", "cancel", "--wait", "3", shows: "Log in by QR Code").contains("Log in by phone number"))
    }

    func testAnOpenedAccountShowsItsSettings() throws {
        for _ in 0 ..< 2 {
            XCTAssertTrue(try page("--sample", folder.path, "--open", "settings.notifications", shows: "Private Chats").contains("Show Message Text"))
        }
    }

    func testAnUnknownScreenEndsTheProgram() throws {
        let result = try run(["--open", "no.such.screen"])
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.log.contains("no.such.screen"), result.log)
    }
}
