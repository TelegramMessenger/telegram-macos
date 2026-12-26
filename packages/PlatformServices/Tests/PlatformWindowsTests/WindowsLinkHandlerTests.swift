import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsLinkHandlerTests: XCTestCase {
    private let base = FakeBaseWorkspace()
    private let registry = FakeRegistry()
    private lazy var workspace = WindowsWorkspace(shell: FakeShellBus(), base: base)
    private let ours = "org.telegram.LinkHandler.tg"
    private let moved = #"D:\Telegram\Telegram.exe"#
    private let desktop = #""C:\tdesktop\Telegram.exe"  -- "%1""#
    private let choices = ["UserChoice", #"UserChoiceLatest\ProgId"#].map { #"Software\Microsoft\Windows\Shell\Associations\UrlAssociations\tg\"# + $0 }

    private func register(_ program: String = #"C:\Program Files\Telegram\Telegram.exe"#) {
        workspace.linkHandler = WindowsLinkHandler(executable: program, registry: registry)
        workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
    }

    private func command(of name: String = "tg") -> String? { registry.keys[#"Software\Classes\\#(name)\shell\open\command"#]?[""] }

    private func installDesktop() {
        for name in ["tdesktop.tg", "tg"] {
            registry.keys[#"Software\Classes\\#(name)\DefaultIcon"#] = ["": #""C:\tdesktop\Telegram.exe,1""#]
            registry.keys[#"Software\Classes\\#(name)\shell\open\command"#] = ["": desktop]
        }
        registry.keys[#"Software\TelegramDesktop\Capabilities\UrlAssociations"#] = ["tg": "tdesktop.tg"]
        registry.keys[#"Software\RegisteredApplications"#, default: [:]]["Telegram Desktop"] = #"SOFTWARE\TelegramDesktop\Capabilities"#
    }

    func testTheFirstRegistrationWritesTheHandlerAndListsTheApplication() {
        register()
        var expected = [
            #"Software\org.telegram.LinkHandler\Capabilities"#: ["ApplicationName": "Telegram", "ApplicationDescription": "Telegram"],
            #"Software\org.telegram.LinkHandler\Capabilities\UrlAssociations"#: ["tg": ours],
            #"Software\RegisteredApplications"#: ["Telegram": #"Software\org.telegram.LinkHandler\Capabilities"#],
            #"Software\Classes\tg"#: ["": "URL:Telegram Link", "URL Protocol": ""],
            #"Software\Classes\\#(ours)"#: ["": "URL:Telegram Link"],
        ]
        for name in ["tg", ours] {
            expected[#"Software\Classes\\#(name)\DefaultIcon"#] = ["": #"C:\Program Files\Telegram\Telegram.exe,0"#]
            expected[#"Software\Classes\\#(name)\shell\open\command"#] = ["": #""C:\Program Files\Telegram\Telegram.exe" -- "%1""#]
        }
        XCTAssertEqual(registry.keys, expected)
        XCTAssertEqual(registry.changes, 1)
    }

    func testLaterRegistrationsWriteOnlyWhatChanged() {
        register()
        registry.writes = []
        register()
        XCTAssertEqual(registry.writes, [])
        XCTAssertEqual(registry.changes, 1)
        register(moved)
        XCTAssertEqual(registry.writes.sorted(), ["tg", ours].flatMap { [#"Software\Classes\\#($0)\DefaultIcon"#, #"Software\Classes\\#($0)\shell\open\command"#] }.sorted())
        XCTAssertEqual([command(), command(of: ours)], [#""D:\Telegram\Telegram.exe" -- "%1""#, #""D:\Telegram\Telegram.exe" -- "%1""#])
        XCTAssertEqual(registry.changes, 2)
    }

    func testTheFirstRegistrationLeavesTheLinkOfAnotherTelegramAndListsUs() {
        installDesktop()
        let before = registry.keys
        register(moved)
        XCTAssertEqual(command(), desktop, "somebody has the link: it stays with him")
        XCTAssertEqual(command(of: ours), #""D:\Telegram\Telegram.exe" -- "%1""#, "but we are there to be chosen")
        XCTAssertEqual(registry.keys[#"Software\org.telegram.LinkHandler\Capabilities\UrlAssociations"#], ["tg": ours])
        XCTAssertEqual(command(of: "tdesktop.tg"), desktop)
        XCTAssertEqual(registry.keys[#"Software\TelegramDesktop\Capabilities\UrlAssociations"#], before[#"Software\TelegramDesktop\Capabilities\UrlAssociations"#])
        XCTAssertEqual(registry.keys[#"Software\RegisteredApplications"#]?.keys.sorted(), ["Telegram", "Telegram Desktop"])
    }

    func testAnotherTelegramThatTakesTheLinkLaterKeepsIt() {
        register()
        installDesktop()
        registry.writes = []
        register()
        XCTAssertEqual(registry.writes, [])
        register(moved)
        XCTAssertEqual(command(), desktop)
        XCTAssertEqual(command(of: ours), #""D:\Telegram\Telegram.exe" -- "%1""#)
    }

    func testAChoiceOfTheUserIsLeftAlone() {
        for choice in choices {
            registry.keys = [choice: ["ProgId": "tdesktop.tg"]]
            installDesktop()
            register()
            XCTAssertEqual(command(), desktop)
            XCTAssertEqual(registry.keys[choice], ["ProgId": "tdesktop.tg"])
            XCTAssertEqual(registry.keys[#"Software\org.telegram.LinkHandler\Capabilities\UrlAssociations"#], ["tg": ours])
            XCTAssertNotNil(command(of: ours))
        }
        registry.keys = [choices[0]: ["ProgId": "", "Hash": "x"]]
        installDesktop()
        register(moved)
        XCTAssertEqual(command(), desktop, "an empty choice is no reason to take the link")
    }

    func testAMovedProgramIsUpdatedAfterAChoice() {
        register()
        registry.keys[choices[0]] = ["ProgId": "tg"]
        register(moved)
        XCTAssertEqual(command(), #""D:\Telegram\Telegram.exe" -- "%1""#)
    }

    func testAMissingHandlerIsWrittenAgain() {
        register()
        let complete = registry.keys
        for missing in ["tg", ours] {
            registry.keys = complete.filter { !$0.key.hasPrefix(#"Software\Classes\\#(missing)"#) }
            register()
            XCTAssertEqual(registry.keys, complete, missing)
        }
    }

    func testTheCommandKeepsEveryCharacterOfThePath() {
        let same = [#"C:\Program Files (x86)\it's & Co, Ltd\Telegram.exe"#, #"C:\50% off\%1 %TEMP% %%\Telegram.exe"#, "C:\\Телеграм\\e\u{301}.exe", #"\\server\share\Telegram.exe"#]
        let changed = [#"\\?\C:\Telegram\a.exe"#: #"C:\Telegram\a.exe"#, #"\\?\UNC\server\share\a.exe"#: #"\\server\share\a.exe"#, "C:/a b/\u{301}c.exe": "C:\\a b\\\u{301}c.exe"]
        for (path, program) in same.map({ ($0, $0) }) + changed.map({ ($0.key, $0.value) }) {
            register(path)
            XCTAssertEqual(command(), "\"\(program)\" -- \"%1\"")
            XCTAssertEqual(registry.keys[#"Software\Classes\tg\DefaultIcon"#], ["": program + ",0"])
        }
    }

    func testNothingIsWrittenWithoutAValidProgramOrInAPackage() {
        for path in ["", "Telegram.exe", #"..\Telegram.exe"#, "C:Telegram.exe", #"\Telegram.exe"#, #"C:\a"b\Telegram.exe"#, "C:\\a\"\u{301}\\Telegram.exe", "C:\\a\nb\\Telegram.exe"] {
            register(path)
            XCTAssertEqual(registry.keys, [:], path)
        }
        registry.hasPackageIdentity = true
        register()
        XCTAssertEqual(registry.keys, [:])
        XCTAssertEqual(registry.changes, 0)
    }

    func testAnInterruptedRegistrationIsCompletedByTheNextOne() {
        installDesktop()
        let other = registry.keys
        register()
        let first = registry.keys, count = registry.writes.count
        register(moved)
        let second = registry.keys
        for limit in 0..<count {
            (registry.keys, registry.changes, registry.limit) = (other, 0, limit)
            register()
            XCTAssertEqual(registry.changes, limit == 0 ? 0 : 1)
            XCTAssertTrue(command() == desktop || registry.keys[#"Software\Classes\\#(ours)"#] != nil)
            registry.limit = .max
            register()
            XCTAssertEqual(registry.keys, first, "\(limit)")
        }
        for limit in 0..<4 {
            (registry.keys, registry.limit) = (first, limit)
            register(moved)
            registry.limit = .max
            register(moved)
            XCTAssertEqual(registry.keys, second, "\(limit)")
        }
    }

    func testTheLinkIsNotTakenWhenTheHandlerCannotBeWritten() {
        installDesktop()
        registry.refusedKey = #"Software\Classes\\#(ours)"#
        register()
        XCTAssertEqual(command(), desktop)
    }

    func testTheWorkspaceRegistersThroughItsHandlerOrItsBase() {
        workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        XCTAssertEqual(base.defaultSchemes, ["tg"])
        register()
        XCTAssertEqual(base.defaultSchemes, ["tg"])
        XCTAssertNotNil(command())
    }
}

private final class FakeRegistry: WindowsRegistryDriver {
    var hasPackageIdentity = false
    var keys: [String: [String: String]] = [:]
    var writes: [String] = []
    var changes = 0
    var limit = Int.max
    var refusedKey: String?

    func string(_ name: String, inUserKey key: String) -> String? { keys[key]?[name] }

    func setString(_ value: String, for name: String, inUserKey key: String) -> Bool {
        guard limit > 0, key != refusedKey else { return false }
        limit -= 1
        writes.append(key)
        keys[key, default: [:]][name] = value
        return true
    }

    func associationsDidChange() { changes += 1 }
}
