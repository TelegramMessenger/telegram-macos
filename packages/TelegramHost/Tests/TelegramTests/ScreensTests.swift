import BuildConfig
import Foundation
#if os(Linux)
import LinuxPortal
#endif
import PeerInfoUI
import InputDataUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramStart
import TelegramUtils
import XCTest

final class ScreensTests: XCTestCase {
    private let signIn = "Log in to Telegram by QR Code"
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private var tree: URL { folder.appendingPathComponent("tree.json") }

    private func program(_ arguments: [String], root: Bool = true, environment: [String: String] = [:]) -> Process {
        telegram((root ? ["--root", folder.appendingPathComponent("root").path] : []) + arguments + ["--shot", folder.appendingPathComponent("shot.png").path, "--tree", tree.path], home: folder, environment)
    }

    private func run(_ arguments: [String], root: Bool = true, environment: [String: String] = [:]) throws -> (status: Int32, elements: [[String: Any]], log: String) {
        let process = program(arguments, root: root, environment: environment)
        try? FileManager.default.removeItem(at: tree)
        let log = try finish(process)
        let saved = try? JSONSerialization.jsonObject(with: Data(contentsOf: tree)) as? [[String: Any]]
        return (process.terminationStatus, saved ?? [], log)
    }

    private func shown(_ arguments: String..., environment: [String: String] = [:]) throws -> [[String: Any]] {
        let result = try run(["--day", "--wait", "3"] + arguments, environment: environment)
        XCTAssertEqual(result.status, 0, result.log)
        return result.elements
    }

    private func page(_ arguments: String..., shows text: String) throws -> Set<String> { try page(arguments, shows: text) }

    private func page(_ arguments: [String], shows text: String) throws -> Set<String> {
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

    private func toggles(_ elements: [[String: Any]]) -> [Bool] {
        elements.filter { $0["kind"] as? String == "toggle" }.map { ($0["value"] as? NSNumber)?.boolValue ?? false }
    }

    private func afterKeys(_ keys: [String], showing marker: String, _ arguments: String...) throws -> Set<String> {
        var page: Set<String> = []
        for seconds in [9, 20, 40] where !page.contains(marker) {
            page = try texts(run(["--day", "--sample", folder.path, "--wait", String(seconds)] + arguments + keys.flatMap { ["--key", $0] } + ["--wait", "3"]).elements)
        }
        return page
    }

    func testEscapeAndArrowCycleRetainsChatNavigationSelection() throws {
        let result = try run([
            "--sample", folder.path,
            "--open", "chat.screen", "--peer", "7770002",
            "--size", "1100x720", "--wait", "6",
            "--key", "escape", "--key", "down", "--key", "down", "--key", "up",
            "--wait", "2"
        ], environment: ["TG_OFFLINE_SEED_MESSAGES": "1"])
        XCTAssertEqual(result.status, 0, result.log)
        let row = result.elements.first { $0["id"] as? String == "cp7770002.7770002.-1" }
        XCTAssertEqual(row?["selected"] as? Bool, true, "chat list selection was lost after Escape and arrow navigation")
        XCTAssertFalse(result.elements.contains {
            ($0["id"] as? String == "screen.composer") && (($0["visible"] as? Bool) == true)
        }, "chat pane remained visible after Escape")
    }

    func testRepeatedEscapeAndArrowCycleKeepsChatPaneSynchronized() throws {
        let result = try run([
            "--sample", folder.path,
            "--open", "chat.screen", "--peer", "7770002",
            "--size", "1100x720", "--wait", "6",
            "--commit", "boundary", "--wait", "2",
            "--key", "escape", "--wait", "1",
            "--key", "down", "--wait", "1",
            "--key", "return", "--wait", "2",
            "--key", "escape", "--wait", "1",
            "--key", "down", "--wait", "1"
        ], environment: ["TG_OFFLINE_SEED_MESSAGES": "1"])
        XCTAssertEqual(result.status, 0, result.log)
        let row = result.elements.first { $0["id"] as? String == "cp4302737596.4302737596.-1" }
        XCTAssertEqual(row?["selected"] as? Bool, true, "Message Lab should remain the selected row")
        XCTAssertTrue(result.elements.contains {
            ($0["id"] as? String == "screen.header") && (($0["visible"] as? Bool) == true)
        }, "selected chat has no visible chat pane")
    }

    func testTheKeysOfTheMainWindowOpenTheSwitcherTheAccountsAndTheChats() throws {
        let switcher = "**TAB** or **↑ ↓** to navigate, **⮐** to select, **ESC** to dismiss"
        for keys in [["ctrl+k"], ["ctrl+shift+m"]] { XCTAssertTrue(try afterKeys(keys, showing: switcher).contains(switcher), "\(keys)") }
        let chat = try afterKeys(["ctrl+1"], showing: "Leave a Comment")
        XCTAssertTrue(chat.contains("Leave a Comment") && !chat.contains(switcher), "\(chat)")
        XCTAssertTrue(try afterKeys(["ctrl+2"], showing: "Send Message").contains("Send Message"))
        XCTAssertFalse(try texts(run(["--day", "--sample", folder.path, "--wait", "12"]).elements).contains(switcher))
    }

    func testControlKDoesNothingWhileAWindowIsOpen() throws {
        let page = try afterKeys(["ctrl+k"], showing: "Add another account", "--open", "settings.logout")
        XCTAssertTrue(page.contains("Add another account") && !page.contains { $0.hasPrefix("**TAB**") }, "\(page)")
    }

    func testTheListOfCountriesIsFoundNextToTheProgram() {
        XCTAssertTrue(loadCountryCodes().contains { $0.id == "DE" && $0.countryCodes.first?.code == "49" })
    }

    func testThePhoneStepNamesTheCountryOfAPastedNumber() throws {
        let page = try page("--tap", "cancel", "--wait", "1", "--commit", "+79990000000", "--wait", "1", shows: "🇷🇺 Russia")
        XCTAssertTrue(page.contains { $0.filter(\.isNumber) == "9990000000" }, "\(page)")
    }

    func testTabSelectsTheCountryCodeSoThatATypedOneReplacesIt() throws {
        let page = try page("--tap", "cancel", "--wait", "1", "--commit", "+4915112345", "--wait", "1", "--key", "tab", "--wait", "1", "--commit", "+380", "--wait", "1", shows: "🇺🇦 Ukraine")
        XCTAssertTrue(page.contains("+380"), "\(page)")
    }

    func testGeneralSettingsShowTheEnglishStringsAndEscapeKeepsThePage() throws {
        let page = try texts(shown("--open", "settings.general")), kept = try texts(shown("--open", "settings.general", "--key", "escape", "--wait", "2"))
        XCTAssertTrue(page.isSuperset(of: ["Power Saving Mode", "Check Spelling While Typing"]) && kept.isSuperset(of: page), "\(page) \(kept)")
    }

    func testTheListOfSettingsShowsItsRowsAndEachRowOpensItsPage() throws {
        let list = try page("--sample", folder.path, "--size", "1000x1400", "--open", "settings.root", shows: "Privacy and Security")
        XCTAssertTrue(list.isSuperset(of: ["Media Lab", "General", "Notifications and Sounds", "Data and Storage", "Active Sessions", "Appearance", "Language", "Stickers and Emoji", "Chat Folders", "Ask a Question"]), "\(list)")
        let pages = [("general", "Power Saving Mode"), ("notifications", "MESSAGE NOTIFICATIONS"), ("privacy", "Two-Step Verification"), ("data", "AUTOMATIC MEDIA DOWNLOAD"), ("sessions", "Terminate all other sessions"),
                     ("appearance", "COLOR THEME"), ("language", "TRANSLATE MESSAGES"), ("stickers", "Archived Stickers"), ("proxy", "Add Proxy"), ("account-edit", "Edit Profile")]
        for (row, title) in pages {
            XCTAssertTrue(try page("--sample", folder.path, "--size", "1000x1400", "--open", "settings.root", "--tap", row, "--wait", "5", shows: title).contains(title), row)
        }
    }

    func testTheAppearancePageHasTheThemesOfTheAccountAndTheDrawnChat() throws {
        let page = try page("--sample", folder.path, "--open", "settings.appearance", shows: "Do you know what time it is?")
        XCTAssertTrue(page.isSuperset(of: ["Day Classic", "Night Accent", "System", "Dark Mode", "Bubble Mode", "Chat Wallpaper"]), "\(page)")
    }

    func testAChangedAppearanceSwitchIsKeptForTheNextStart() throws {
        let screen = ["--day", "--wait", "6", "--sample", folder.path, "--open", "settings.appearance", "--size", "1000x1400"]
        XCTAssertEqual(try Array(toggles(run(screen).elements).prefix(2)), [false, true])
        XCTAssertEqual(try Array(toggles(run(screen + ["--tap", "theme_chat_mode", "--wait", "2"]).elements).prefix(2)), [false, false])
        XCTAssertEqual(try Array(toggles(run(screen).elements).prefix(2)), [false, false])
    }

    func testARightToLeftInterfacePutsTheSwitchLeftOfItsTitle() throws {
        for (turned, value) in [(false, "0"), (true, "1")] {
            let page = try shown("--open", "settings.general", environment: ["TG_RTL_INTERFACE": value])
            func left(_ matches: ([String: Any]) -> Bool) throws -> Double { try XCTUnwrap((page.first(where: matches)?["frame"] as? [NSNumber])?.first?.doubleValue) }
            let title = try left { $0["text"] as? String == "Check Spelling While Typing" }, toggle = try left { $0["kind"] as? String == "toggle" }
            XCTAssertEqual(toggle < title, turned, "\(toggle) \(title)")
        }
    }

    func testGeneralSettingsOpenThePageOfThePlugins() throws {
        _ = try page("--sample", folder.path, "--size", "900x1650", "--open", "settings.general", "--tap", "plugins", "--wait", "2", shows: "No Plugins")
    }

    func testAShortcutIsRecordedFromTheKeyboard() throws {
        let record = ["--open", "settings.shortcuts", "--size", "900x1650", "--tap", "toggle_camera", "--wait", "1"]
        let recording = "Press a shortcut…", changed = "Reset"
        XCTAssertTrue(try texts(run(["--day", "--wait", "3"] + record).elements).contains(recording))
        let stopped = try texts(run(["--day", "--wait", "3"] + record + ["--key", "escape", "--wait", "1"]).elements)
        XCTAssertFalse(stopped.contains(changed) || stopped.contains(recording), "\(stopped)")
        let set = try texts(run(["--day", "--wait", "3"] + record + ["--key", "ctrl+g", "--wait", "1"]).elements)
        XCTAssertTrue(set.contains(changed) && !set.contains(recording), "\(set)")
    }

    func testAChangedShortcutIsKeptForTheNextStart() throws {
        let screen = ["--sample", folder.path, "--open", "settings.shortcuts", "--size", "900x1650"]
        let changed = try page(screen + ["--tap", "toggle_camera", "--wait", "1", "--key", "ctrl+g", "--wait", "1"], shows: "Ctrl+G")
        XCTAssertTrue(changed.contains("Reset"), "\(changed)")
        XCTAssertTrue(try page(screen, shows: "Ctrl+G").contains("Reset"))
    }

    func testAShortcutCanBeAddedForACommandOfTheList() throws {
        let page = try page("--sample", folder.path, "--open", "settings.shortcuts", "--size", "900x2400", "--tap", "add_shortcut", "--wait", "1", shows: "Open Saved Messages")
        XCTAssertTrue(page.contains("Show Chats"), "\(page)")
    }

    func testAProfileFromANewerVersionIsNotOpenedOrChanged() throws {
        let root = folder.appendingPathComponent("root"), marker = root.appendingPathComponent(".data-format")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("2\n".utf8).write(to: marker)
        let refused = try run(["--day", "--wait", "2"]), message = texts(refused.elements)
        XCTAssertEqual(refused.status, 1, refused.log)
        XCTAssertTrue(message.isSuperset(of: ["This Telegram data was updated by a newer version.", "Install the latest Telegram to open it.", "Quit"]), "\(message)")
        XCTAssertTrue(refused.log.contains("This Telegram data was updated by a newer version.\nInstall the latest Telegram to open it."), refused.log)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [".data-format"])
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "2\n")
    }

    func testAStartThatFailsSaysWhyAndChangesNothing() throws {
        let root = folder.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (file, reason) in [("device-key.id", "The key of the databases is damaged"), ("storage.key", "This folder belongs to the earlier Telegram client for Linux and Windows, choose another one")] {
            let kept = root.appendingPathComponent(file)
            try Data("other".utf8).write(to: kept)
            let failed = try run(["--day", "--wait", "2"]), message = texts(failed.elements)
            XCTAssertEqual(failed.status, 1, failed.log)
            XCTAssertTrue(message.isSuperset(of: ["Telegram Can't Open Its Data Folder", reason, "Try Again", "Quit"]), "\(message)")
            XCTAssertTrue(failed.log.contains(reason), failed.log)
            XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "other")
            try FileManager.default.removeItem(at: kept)
        }
    }

    func testAnOpenedProfileGetsTheFormatOfThisVersion() throws {
        let marker = folder.appendingPathComponent("root/.data-format")
        for _ in 0 ..< 2 {
            _ = try shown()
            XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "1\n")
        }
    }

    private func search(_ steps: String..., shows words: String...) throws -> Set<String> {
        var page: Set<String> = []
        for seconds in ["3", "10", "30"] where !page.isSuperset(of: words) {
            page = try texts(run(["--day", "--wait", seconds, "--sample", folder.path] + steps + ["--wait", "3"]).elements)
        }
        XCTAssertTrue(page.isSuperset(of: words), "\(page)")
        return page
    }

    func testLettersThatComeBeforeTheSearchIsReadyStillOpenIt() throws {
        XCTAssertTrue(try search("--type", "lab", shows: "Channels").contains("Files"))
        XCTAssertTrue(try search("--click", "150,65", "--type", "lab", shows: "Channels", "Lab Group").contains("Files"))
    }

    func testATabOfTheSearchShowsWhatTheTypedWordFindsThere() throws {
        let page = try search("--click", "150,65", "--wait", "3", "--type", "lab", "--wait", "3", "--tap", "search-tab.-2", shows: "search-tab.-2", "lab", "CONTACTS AND CHATS")
        XCTAssertTrue(page.contains("Lab Channel") && page.isDisjoint(with: ["Lab Group", "Saved Messages"]), "\(page)")
        XCTAssertFalse(try search("--click", "150,65", "--wait", "3", "--tap", "search-tab.-2", "--wait", "2", "--menu", "150,148", shows: "Open Profile", "Pin").contains("Remove From Recent"))
        _ = try search("--click", "150,65", "--wait", "3", "--tap", "search-tab.-2", "--wait", "2", "--click", "150,148", "--wait", "3", "--click", "150,65", "--wait", "2", "--hover", "150,250", "--wait", "1", "--menu", "150,250", shows: "Open Profile", "Remove From Recent")
    }

    func testATypedWordTakesTheStartPageOfTheSearchAway() throws {
        XCTAssertFalse(try search("--click", "150,65", "--wait", "3", "--type", "zzz", shows: "Channels").contains("Start typing to search"))
    }

    #if os(Linux)
    func testACrashLeavesAMarkerAndAReportAndACleanEndRemovesTheMarker() throws {
        let process = program(["--open", "settings.general", "--wait", "60"]), marker = folder.appendingPathComponent("root/crashhandler-signal")
        try process.run()
        let tasks = "/proc/\(process.processIdentifier)/task"
        while process.isRunning, try !FileManager.default.contentsOfDirectory(atPath: tasks).contains(where: { (try? String(contentsOfFile: "\(tasks)/\($0)/comm", encoding: .utf8)) == "crash-report\n" }) {
            Thread.sleep(forTimeInterval: 0.05)
        }
        kill(process.processIdentifier, SIGSEGV)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .uncaughtSignal)
        XCTAssertEqual(process.terminationStatus, SIGSEGV)
        XCTAssertTrue(try String(contentsOf: marker, encoding: .utf8).hasPrefix("11 "))
        let reports = try FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("Telegram Crash Reports"), includingPropertiesForKeys: nil)
        XCTAssertEqual(reports.map { $0.lastPathComponent.hasPrefix("Telegram-") }, [true])
        XCTAssertTrue(try String(contentsOf: XCTUnwrap(reports.first), encoding: .utf8).contains(#""triggered":true"#))
        _ = try shown("--open", "settings.general")
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }
    #endif

    func testASecondCopyStopsWithoutTouchingTheFolder() throws {
        let root = folder.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let lock = try XCTUnwrap(PlatformFileLock.hold(root.appendingPathComponent("lock").path))
        let second = try withExtendedLifetime(lock) { try run(["--wait", "1"]) }
        XCTAssertNotEqual(second.status, 0)
        XCTAssertTrue(second.log.contains("Telegram is already running with this folder"), second.log)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["lock"])
    }

    func testRemovingTheDataEndsWithoutAWindowAndLeavesNothing() throws {
        let root = folder.appendingPathComponent("root")
        _ = try shown("--open", "settings.general")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        let result = try run(["--remove-data"])
        XCTAssertEqual(result.status, 0, result.log)
        XCTAssertTrue(result.elements.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    #if os(Linux)
    func testRemovingTheDataOfTheOwnFolderTakesTheSettingsToo() throws {
        let names = [StartFolder.home.lastPathComponent, "6N38VWS5BX.ru.keepcoder.Telegram", "Telegram.saved"], file = folder.appendingPathComponent("Telegram.plist"), others = folder.appendingPathComponent("Other.plist")
        for name in names { try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        for url in [file, others] { try PropertyListSerialization.data(fromPropertyList: ["enablelogs": false], format: .xml, options: 0).write(to: url) }
        let home = folder.appendingPathComponent(names[0]), arguments = ["--root", home.path, "--remove-data"]
        XCTAssertNotEqual(try run(arguments, root: false).status, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try Data().write(to: home.appendingPathComponent("telegram.folder"))
        let result = try run(arguments, root: false)
        XCTAssertEqual(result.status, 0, result.log)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(left.filter { (names + ["Telegram.plist", "Other.plist"]).contains($0) }, ["Other.plist"])
        try Data(contentsOf: others).write(to: file)
        XCTAssertEqual(try run(arguments, root: false).status, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
    #endif

    func testASecondCopyKeepsTheTemporaryFilesOfTheFirst() throws {
        let root = folder.appendingPathComponent("root"), earlier = root.appendingPathComponent("temp/app/temp-1")
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true)
        let lock = try XCTUnwrap(PlatformFileLock.hold(root.appendingPathComponent("lock").path))
        XCTAssertNotEqual(try withExtendedLifetime(lock) { try run(["--wait", "1"]) }.status, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: earlier.path))
    }

    func testTemporaryFilesOfAnEarlierStartGo() throws {
        let earlier = folder.appendingPathComponent("root/temp/app/temp-1")
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true)
        _ = try shown("--open", "settings.general")
        XCTAssertFalse(FileManager.default.fileExists(atPath: earlier.path))
    }

    #if !os(Windows)
    func testTheProgramPutsNothingIntoTheSharedTemporaryFolder() throws {
        let shared = folder.appendingPathComponent("shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        _ = try shown("--open", "settings.general", environment: ["TMPDIR": shared.path])
        let left = try FileManager.default.contentsOfDirectory(atPath: shared.path)
        XCTAssertEqual(left.map { $0.hasPrefix("telegram-session-") }, [true], "\(left)")
        for url in left.map(shared.appendingPathComponent) + [folder.appendingPathComponent("root")] {
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o700, url.lastPathComponent)
        }
    }
    #endif

    func testAStartThatEndsAtOnceLeavesNoTemporaryFolder() throws {
        let root = folder.appendingPathComponent("root"), shared = folder.appendingPathComponent("shared")
        for url in [root, shared] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        let lock = try XCTUnwrap(PlatformFileLock.hold(root.appendingPathComponent("lock").path))
        XCTAssertNotEqual(try withExtendedLifetime(lock) { try run(["--wait", "1"], environment: ["TMPDIR": shared.path]) }.status, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: shared.path), [])
    }

    func testASecondCopyHandsTheLinkOfTheDesktopOverAndEndsWithZero() throws {
        let root = folder.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var opened: [[String]] = [], arrives: XCTestExpectation?
        let first = try StartLinks.hold(root, links: [], openLinks: { opened.append($0); arrives?.fulfill() }, warn: { XCTFail($0) })
        for (number, form) in [["tg://resolve?domain=a"], ["--", "tg://resolve?domain=a"]].enumerated() {
            let ends = expectation(description: "the second copy ends"), link = expectation(description: "the link arrives")
            arrives = link
            DispatchQueue.global().async { [self] in
                do {
                    let second = try run(form)
                    XCTAssertEqual(second.status, 0, "\(form): \(second.log)")
                } catch {
                    XCTFail("\(form): \(error)")
                }
                ends.fulfill()
            }
            wait(for: [ends, link], timeout: 60)
            XCTAssertEqual(opened, Array(repeating: ["tg://resolve?domain=a"], count: number + 1))
        }
        withExtendedLifetime(first) {}
    }

    func testASecondCopyWithoutALinkAsksTheFirstToShowItsWindowAndEndsWithZero() throws {
        let root = folder.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var opened: [[String]] = [], shown = 0
        let ends = expectation(description: "the second copy ends"), arrives = expectation(description: "the hand-over arrives")
        let first = try StartLinks.hold(root, links: [], openLinks: { opened.append($0); arrives.fulfill() }, shown: { shown += 1 }, warn: { XCTFail($0) })
        DispatchQueue.global().async { [self] in
            do {
                let second = try run(["--wait", "1"])
                XCTAssertEqual(second.status, 0, second.log)
            } catch {
                XCTFail("\(error)")
            }
            ends.fulfill()
        }
        wait(for: [ends, arrives], timeout: 60)
        XCTAssertEqual(opened, [[]])
        XCTAssertEqual(shown, 1)
        withExtendedLifetime(first) {}
    }

    func testPowerSavingOpensFromItsRowAndEscapeAndASwipeGoBack() throws {
        for (way, title) in [([], "Autoplay Videos"), (["--key", "escape"], "Check Spelling While Typing"), (["--scroll", "300,400,30,0", "--scroll", "300,400,30,0", "--scroll", "300,400,300,0", "--swipe", "300,400,1"], "Check Spelling While Typing")] {
            let page = try run(["--day", "--wait", "3", "--open", "settings.general", "--tap", "liteMode", "--wait", "2"] + way + ["--wait", "2"]).elements
            XCTAssertEqual(texts(page).intersection(["Autoplay Videos", "Check Spelling While Typing"]), [title], "\(way)")
        }
    }

    func testAPageThatIsUnknownOrNeedsACallerEndsTheProgramOfAnOpenedAccountToo() throws {
        for (screen, account) in [("no.such.screen", []), ("no.such.screen", ["--sample", folder.path]), ("peermedia.list", ["--sample", folder.path])] {
            let result = try run(account + ["--open", screen, "--wait", "30"])
            XCTAssertEqual(result.status, 1, result.log)
            XCTAssertTrue(result.log.contains("\(screen) can't be opened"), result.log)
        }
    }

    func testAPageDoesNotCallTheComputerAMac() throws {
        let page = try page("--sample", folder.path, "--open", "hiddenchats.about", shows: "Only on This Computer")
        XCTAssertEqual(page.filter { $0.contains("Mac") }, [])
    }

    func testGeneralSettingsLeaveOutForceTouch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = try page("--sample", folder.path, "--open", "settings.general", shows: "Show Icon in System Tray")
        XCTAssertEqual(page.filter { $0.uppercased().contains("FORCE TOUCH") }, [])
    }

    func testARowOpensItsPageOrSaysThatThePageIsNotInTheProgram() throws {
        for (row, expected) in [("clearCache", ["Storage Usage", "MAXIMUM CACHE SIZE"] as Set), ("setPasscode", ["Passcode", "Turn Passcode On"])] {
            XCTAssertEqual(try texts(shown("--sample", folder.path, "--wait", "6", "--open", "settings.logout", "--tap", row, "--wait", "2")).intersection(expected), expected, row)
        }
    }

    func testManageLinksOpensTheInviteLinksOfAGroupAndOfAChannel() throws {
        for peer in ["4302737396", "8597704792"] {
            let links = try page("--sample", folder.path, "--open", "channel.visibility", "--peer", peer, "--wait", "6", "--tap", "manageLinks", "--wait", "3", shows: "Create a New Link")
            XCTAssertTrue(links.contains("Invite Links"), "\(links)")
        }
    }

    func testAPopoverOpensAtItsRowAndEscapeClosesIt() throws {
        for (key, expected) in [([], ["Start Page", "Search"] as Set), (["--key", "escape", "--wait", "2"], ["Start Page"])] {
            let page = try texts(run(["--day", "--sample", folder.path, "--wait", "9", "--open", "business.intro", "--tap", "sticker", "--wait", "4"] + key).elements)
            XCTAssertEqual(page.intersection(["Start Page", "Search"]), expected, "\(page)")
        }
    }

    private func logOutPage(tapping row: String, then steps: String..., shows text: String) throws -> Set<String> {
        var page: Set<String> = [], log = ""
        for seconds in ["3", "10", "30"] where !page.contains(where: { $0.hasPrefix(text) }) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("root"))
            let next = steps.isEmpty ? [] : steps + ["--wait", seconds]
            let result = try run(["--day", "--wait", seconds, "--sample", folder.path, "--open", "settings.logout", "--tap", row, "--wait", seconds] + next)
            XCTAssertTrue(result.status == 0 || (result.status == 1 && result.log.contains("cannot tap")), result.log)
            (page, log) = (result.status == 0 ? texts(result.elements) : [], result.log)
        }
        XCTAssertTrue(page.contains { $0.hasPrefix(text) }, "\(page) \(log)")
        return page
    }

    func testLoggingOutShowsTheSignInAlsoAfterARestart() throws {
        XCTAssertFalse(try logOutPage(tapping: "modal.accept", then: "--key", "return", shows: signIn).contains("Saved Messages"))
        XCTAssertFalse(try page(shows: signIn).contains("Saved Messages"))
    }

    func testCancellingKeepsTheAccount() throws {
        let question = "Log out?", asked = try logOutPage(tapping: "modal.accept", shows: question)
        XCTAssertTrue(asked.contains("Remember, logging out cancels all your Secret Chats."), "\(asked)")
        XCTAssertFalse(try logOutPage(tapping: "modal.accept", then: "--key", "escape", shows: "Add another account").contains(question))
        XCTAssertFalse(try page(shows: "Saved Messages").contains(signIn))
    }

    func testAddingAnAccountShowsTheSignInAndClosingItKeepsTheAccount() throws {
        _ = try logOutPage(tapping: "addAccount", shows: signIn)
        XCTAssertFalse(try page("--tap", "back", "--wait", "3", shows: "Saved Messages").contains(signIn))
        XCTAssertFalse(try page(shows: "Saved Messages").contains(signIn))
    }

    func testChangingTheNumberExplainsItAndPointsToThePhone() throws {
        let intro = try logOutPage(tapping: "changePhoneNumber", shows: "You can change your Telegram number here.")
        XCTAssertFalse(intro.contains("Log out"), "\(intro)")
        _ = try logOutPage(tapping: "changePhoneNumber", then: "--tap", "next", shows: "You can only change your phone number using mobile Telegram apps.")
    }

    func testACardOpensOverTheChats() throws {
        let page = try texts(shown("--sample", folder.path, "--open", "settings.logout", "--key", "escape", "--wait", "2"))
        XCTAssertTrue(page.contains("Saved Messages"), "\(page)")
    }

    func testTheAvatarConstructorOpensWithTheScreensOfThePackage() throws {
        let page = try page("--sample", folder.path, "--open", "avatar.constructor", shows: "Monogram")
        XCTAssertTrue(page.isSuperset(of: ["Emoji", "Sticker", "Background"]), "\(page)")
    }

    func testTheMenuIconsOfAPageAreNoPlaceholders() throws {
        let result = try run(["--sample", folder.path, "--open", "avatar.constructor", "--day", "--wait", "10", "--verbose"])
        XCTAssertTrue(texts(result.elements).contains("Monogram"), result.log)
        XCTAssertFalse(result.log.contains("missing media: lottie:"), result.log)
    }

    func testAChangedSwitchIsKeptForTheNextStart() throws {
        XCTAssertEqual(try isOn("video", shown("--open", "settings.litemode")), true)
        XCTAssertEqual(try isOn("video", shown("--open", "settings.litemode", "--tap", "video", "--wait", "1")), false)
        let next = try shown("--open", "settings.litemode")
        XCTAssertEqual(isOn("video", next), false)
        XCTAssertEqual(isOn("gif", next), true)
    }

    func testAChangedNotificationSwitchIsKeptForTheNextStart() throws {
        for (tap, value) in [([], true), (["--tap", "messagePreviews", "--wait", "1"], false), ([], false)] {
            XCTAssertEqual(try isOn("messagePreviews", run(["--sample", folder.path, "--open", "settings.notifications", "--wait", "10"] + tap).elements), value)
        }
    }

    func testLockdownModeIsTurnedOnAndOffAndKeptForTheNextStart() throws {
        let question = "Turn Off Lockdown Mode?", right = ["--key", "right", "--wait", "1"]
        func page(_ steps: [String] = []) throws -> [[String: Any]] {
            let result = try run(["--day", "--open", "settings.lockdown", "--size", "900x1650", "--wait", "3"] + steps)
            XCTAssertEqual(result.status, 0, result.log)
            return result.elements
        }
        let tap = ["--tap", "enabled", "--wait", "2"]
        XCTAssertEqual(try isOn("enabled", page(tap + ["--tap", "dismiss", "--wait", "2"])), false)
        let on = try page(tap + ["--tap", "modal.accept", "--wait", "2"])
        XCTAssertEqual(isOn("enabled", on), true)
        XCTAssertTrue(texts(on).contains("Links and browser"), "\(texts(on))")
        let asked = try page(tap + right)
        XCTAssertEqual(isOn("enabled", asked), true)
        XCTAssertTrue(texts(asked).contains(question), "\(texts(asked))")
        XCTAssertNotNil((asked.first { $0["id"] as? String == "thumb" }?["style"] as? [String: Any])?["background"])
        XCTAssertEqual(try isOn("enabled", page(tap + right + right + ["--key", "return", "--wait", "3"])), true)
        let off = try page(tap + right + right + right + right + ["--key", "return", "--wait", "3"])
        XCTAssertEqual(isOn("enabled", off), false)
        XCTAssertFalse(texts(off).contains(question), "\(texts(off))")
        let card = try XCTUnwrap(asked.last { $0["depth"] as? Int == 0 }?["frame"] as? [Double]), knob = try XCTUnwrap(asked.first { $0["id"] as? String == "thumb" }?["frame"] as? [Double])
        let x = 450 - card[2] / 2 + knob[0] + knob[2] / 2, y = 825 - card[3] / 2 + knob[1] + knob[3] / 2
        XCTAssertEqual(try isOn("enabled", page(tap + ["--tap", "modal.accept", "--wait", "2"])), true)
        XCTAssertEqual(try isOn("enabled", page(tap + right + ["--select", "\(x),\(y),\(x + 300),\(y),1", "--wait", "3"])), false)
        XCTAssertEqual(try isOn("enabled", page()), false)
    }

    func testWithoutAnAccountTheSignInIsShownAndLeadsToThePhoneNumber() throws {
        XCTAssertTrue(try page(shows: signIn).contains("Log in by phone number"))
        XCTAssertFalse(try page("--tap", "cancel", "--wait", "3", shows: "Log in by QR Code").contains("Log in by phone number"))
    }

    func testTheStoredLanguageIsShownAtTheStart() throws {
        let title = "Вход по QR-коду", stored = expectation(description: "The language is stored"), root = folder.appendingPathComponent("root")
        let texts = Localization(version: 1, entries: [.string(key: "Login.QR.Title", value: title)])
        let language = LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: "ru", localizedName: "Русский", localization: texts, customPluralizationCode: nil), secondaryComponent: nil)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        initializeAccountManagement()
        do {
            let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: root.path + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                       accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}),
                                                                       encryptionParameters: try XCTUnwrap(DatabaseKey.open(in: root, secrets: Platform.current.secrets) { _ in }.encryption))
            _ = accounts.transaction { $0.updateSharedData(SharedDataKeys.localizationSettings) { _ in PreferencesEntry(language) } }.start(completed: { stored.fulfill() })
            wait(for: [stored], timeout: 10)
        }
        XCTAssertTrue(try page(shows: title).contains("Log in by phone number"))
    }

    func testARequestedKeyIsTakenAtTheNextStartAndTheAccountStays() throws {
        #if os(Linux)
        let usual = Platform.current
        LinuxPlatform.install()
        defer { Platform.install(usual) }
        #endif
        guard (try? Platform.current.secrets.accounts(service: DatabaseKey.service)) != nil else { throw XCTSkip("needs the system's keyring") }
        func opened() throws { XCTAssertTrue(try page("--sample", folder.path, "--open", "settings.notifications", shows: "Private Chats").contains("Show Message Text")) }
        func accounts() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path + "/root").filter { $0.hasPrefix("account-") }.sorted() }
        func stored() throws -> (AppEncryptionParameters, DeviceSpecificEncryptionParameters) {
            let key = try DatabaseKey.open(in: folder.appendingPathComponent("root"), secrets: Platform.current.secrets) { _ in }.key
            return (key, try XCTUnwrap(key.decrypt()))
        }
        try opened()
        let (key, old) = try stored(), kept = try accounts()
        XCTAssertFalse(kept.isEmpty)
        var update: String?
        AppEncryptionParameters.setTransactionResolver { update }
        defer { AppEncryptionParameters.setTransactionResolver { nil } }
        XCTAssertTrue(key.change(AppEncryptionParameters.defaultKey(), requestingRotation: true) { update = $0; return true })
        XCTAssertTrue(key.rotationRequested())
        for _ in 0 ..< 2 {
            try opened()
            let (key, new) = try stored()
            XCTAssertNotEqual(new.key, old.key)
            XCTAssertNil(new.previousKey)
            XCTAssertFalse(key.rotationRequested())
            XCTAssertEqual(try accounts(), kept)
        }
    }

    func testAnOpenedAccountShowsItsSettings() throws {
        for _ in 0 ..< 2 {
            XCTAssertTrue(try page("--sample", folder.path, "--open", "settings.notifications", shows: "Private Chats").contains("Show Message Text"))
        }
        for (id, first, second) in [("settings.autonight", "Scheduled", "System"), ("settings.data_storage", "Use Proxy", "Reset Auto-Download Settings")] { XCTAssertTrue(try page("--sample", folder.path, "--open", id, shows: first).contains(second)) }
    }

    func testAnOpenedAccountShowsItsChatsAndAClickOpensTheSearch() throws {
        XCTAssertTrue(try page("--sample", folder.path, shows: "Saved Messages").isSuperset(of: ["Lab Channel", "Lab Group", "Alice Cooper"]))
        XCTAssertTrue(try page("--sample", folder.path, "--click", "150,65", "--wait", "3", shows: "Start typing to search").contains("Channels"))
    }

    func testAChatOpensBesideTheListWithItsMessagesAndItsField() throws {
        let page = try page("--sample", folder.path, "--open", "chat.screen", "--peer", "7770002", shows: "Quarterly Report.pdf")
        XCTAssertTrue(page.isSuperset(of: ["The report", "Write a message...", "Saved Messages"]), "\(page)")
    }

    private func chat(_ steps: String..., shows text: String) throws -> Set<String> {
        let open = ["--day", "--sample", folder.path, "--open", "chat.screen", "--peer", "7770002", "--wait", "12"]
        let page = try texts(run(open + steps).elements)
        XCTAssertTrue(page.contains(text), "\(page)")
        return page
    }

    func testTextTypedJustBeforeTheProgramEndsIsInTheFieldAtTheNextStart() throws {
        XCTAssertFalse(try chat("--click", "600,615", "--wait", "1", "--commit", "Bring the keys", "--wait", "1", shows: "Bring the keys").contains("Write a message..."))
        XCTAssertFalse(try chat(shows: "Bring the keys").contains("Write a message..."))
    }

    func testAClickOpensAChatAndItsEmojiPanel() throws {
        XCTAssertTrue(try page("--sample", folder.path, "--click", "150,265", "--wait", "3", shows: "Quarterly Report.pdf").contains("Write a message..."))
        _ = try page("--sample", folder.path, "--size", "1100x720", "--click", "150,265", "--wait", "3", "--click", "1022,688", "--wait", "3", shows: "EMOJI & PEOPLE")
    }

    private func ids(of peer: String, after steps: [String] = [], waits: [Int] = [4, 10, 30]) throws -> Set<String> {
        var ids: Set<String> = []
        for seconds in waits where !ids.contains("profile-list") {
            ids = Set(try run(["--day", "--sample", folder.path, "--open", "chat.screen", "--peer", peer, "--wait", String(seconds), "--tap", "glass.pill", "--wait", "3"] + steps).elements.compactMap { $0["id"] as? String })
        }
        return ids
    }

    func testTheTitleOfAChatOpensTheProfileOfAPersonAGroupAndAChannel() throws {
        for peer in ["7770002", "4302737396", "8597704792"] { XCTAssertTrue(try ids(of: peer).contains("profile-list"), peer) }
    }

    func testTheProgramInstallsTheHooksOfTheProfile() {
        StartChat.install(StartChatWindows.make())
        XCTAssertNotNil(LoomScreenRegistry.entry("peermedia.photos"))
        XCTAssertTrue(AppActions.isRegistered(.peerInfoMakeInviteLinksManager))
    }

    func testTheBackButtonGoesFromTheProfileToTheChat() throws {
        XCTAssertTrue(try ids(of: "7770002").contains("profile-list"))
        XCTAssertFalse(try ids(of: "7770002", after: ["--tap", "navigation.back", "--wait", "3"], waits: [10]).contains("profile-list"))
    }

    func testAChosenWallpaperIsKeptForTheNextStart() throws {
        let picker = ["--sample", folder.path, "--day", "--open", "wallpaper.picker", "--wait", "10"]
        let preview = ["--tap", "accent", "--wait", "3"]
        func capture(_ steps: [String] = []) throws -> [[String: Any]] {
            let tree = folder.appendingPathComponent("tree.json")
            if FileManager.default.fileExists(atPath: tree.path) { try FileManager.default.removeItem(at: tree) }
            let result = try run(picker + steps)
            XCTAssertEqual(result.status, 0, result.log)
            XCTAssertFalse(result.elements.isEmpty, result.log)
            return result.elements
        }
        func accent(_ elements: [[String: Any]]) throws -> (label: String, selected: Bool) {
            let index = try XCTUnwrap(elements.firstIndex { $0["id"] as? String == "accent" && $0["visible"] as? Bool == true })
            let depth = try XCTUnwrap(elements[index]["depth"] as? Int)
            let label = try XCTUnwrap(elements[index]["label"] as? String)
            let descendants = elements.dropFirst(index + 1).prefix { ($0["depth"] as? Int ?? -1) > depth }
            let selectionCheckmark = descendants.contains { $0["kind"] as? String == "image" && $0["visible"] as? Bool == true }
            return (label, selectionCheckmark)
        }
        let before = try accent(capture())
        XCTAssertFalse(before.selected)
        XCTAssertFalse(before.label.isEmpty)

        let opened = try capture(preview)
        let ids = Set(opened.filter { $0["visible"] as? Bool == true }.compactMap { $0["id"] as? String })
        XCTAssertTrue(ids.isSuperset(of: ["chat-preview", "apply"]), "\(ids)")

        let applied = try capture(preview + ["--tap", "apply", "--wait", "3"])
        XCTAssertFalse(applied.contains { $0["id"] as? String == "apply" && $0["visible"] as? Bool == true })
        let after = try accent(capture())
        XCTAssertEqual(after.label, before.label)
        XCTAssertTrue(after.selected, "The chosen wallpaper must be selected after a new app process")
    }

    func testAClickOnALinkInAMessageAsksAndNamesItsAddress() throws {
        _ = try page("--sample", folder.path, "--open", "chat.screen", "--peer", "7770002", "--wait", "10", "--click", "535,562", "--wait", "3", shows: "Do you want to open \"https://example.org/album\"?")
    }
}
