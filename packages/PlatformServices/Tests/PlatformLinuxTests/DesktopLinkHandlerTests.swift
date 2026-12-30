#if !os(Windows)
import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class DesktopLinkHandlerTests: XCTestCase {
    private let files = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString)").path
    private let id = "org.telegram.LinkHandler.tg.desktop"
    private let tg = "x-scheme-handler/tg"
    private var list: String { root + "/config/mimeapps.list" }
    private var entry: String { root + "/data/applications/" + id }

    override func setUpWithError() throws {
        try files.createDirectory(atPath: root + "/config", withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try files.removeItem(atPath: root) }

    private func handler(_ executable: String = "/opt/Telegram/telegram", installed: String? = nil, icon: String? = nil) -> DesktopLinkHandler {
        var handler = DesktopLinkHandler(executable: executable, installedDesktopFile: installed, menuIcon: icon)
        handler.environment = ["XDG_CONFIG_HOME": root + "/config", "XDG_DATA_HOME": root + "/data", "XDG_DATA_DIRS": root + "/system", "SNAP": ""]
        handler.home = root + "/home"
        handler.flatpakInfo = root + "/flatpak-info"
        return handler
    }

    private func read(_ path: String) throws -> String { try String(contentsOfFile: path, encoding: .utf8) }
    private func write(_ text: String, to path: String) throws { try Data(text.utf8).write(to: URL(fileURLWithPath: path)) }
    private func attribute<T>(_ key: FileAttributeKey, of path: String) throws -> T { try XCTUnwrap(files.attributesOfItem(atPath: path)[key] as? T) }

    private func expectedEntry(_ menu: String) -> String {
        "[Desktop Entry]\nType=Application\nName=Telegram\nExec=/opt/Telegram/telegram %u\nTryExec=/opt/Telegram/telegram\n\(menu)\nMimeType=\(tg);\n"
    }

    func testTheFirstRegistrationWritesTheEntryAndTheDefault() throws {
        handler().register(scheme: "tg")
        XCTAssertEqual(try read(entry), expectedEntry("NoDisplay=true"))
        XCTAssertEqual(try read(list), "[Default Applications]\n\(tg)=\(id);\n\n[Added Associations]\n\(tg)=\(id);\n")
    }

    func testAnIconPutsTheEntryInTheApplicationsMenu() throws {
        handler().register(scheme: "tg")
        handler(icon: #"/opt/Tele gram\b=c/icon.png"#).register(scheme: "tg")
        let menu = #"Icon=/opt/Tele gram\\b=c/icon.png"# + "\nCategories=Network;InstantMessaging;\nStartupWMClass=telegram"
        XCTAssertEqual(try read(entry), expectedEntry(menu))
        for path in ["icon.png", "", "/a\nExec=b/icon.png"] {
            handler(icon: path).register(scheme: "tg")
            let hidden = try read(entry)
            XCTAssertTrue(hidden.contains("\nNoDisplay=true\n") && !hidden.contains("Icon="), path)
        }
    }

    func testLaterRegistrationsWriteOnlyWhatChanged() throws {
        handler().register(scheme: "tg")
        let (oldEntry, oldList): (NSNumber, NSNumber) = try (attribute(.systemFileNumber, of: entry), attribute(.systemFileNumber, of: list))
        handler().register(scheme: "tg")
        XCTAssertEqual(try attribute(.systemFileNumber, of: entry), oldEntry)
        handler("/home/me/telegram").register(scheme: "tg")
        XCTAssertTrue(try read(entry).contains("\nExec=/home/me/telegram %u\nTryExec=/home/me/telegram\n"))
        XCTAssertEqual(try attribute(.systemFileNumber, of: list), oldList)
    }

    func testTheOldDefaultMovesBackAndForeignLinesKeepEveryByte() throws {
        func contents(_ defaults: String, _ added: String) -> Data {
            Data("# mine\r\n[Default Applications]\r\ntext/html=firefox.desktop\r\n".utf8) + Data(defaults.utf8)
                + Data("# images\r\nimage/png=eog.desktop;\r\n\r\n[X-Other]\n\(tg)=x.desktop\nName=".utf8) + Data([0xff, 10])
                + Data("[Added Associations]\n#\(tg)=y.desktop\n".utf8) + Data(added.utf8) + Data("\n[Removed Associations]\n\(tg)=z.desktop\n\n".utf8)
        }
        let url = URL(fileURLWithPath: list)
        let before = contents("\(tg) = a.desktop ; b.desktop\r\n", "text/plain=vim.desktop\n")
        try before.write(to: url)
        try files.linkItem(atPath: list, toPath: root + "/before")
        handler().register(scheme: "tg")
        XCTAssertEqual(try Data(contentsOf: url), contents("\(tg)=\(id);a.desktop;b.desktop;\n", "text/plain=vim.desktop\n\(tg)=\(id);\n"))
        XCTAssertEqual(files.contents(atPath: root + "/before"), before)
        try contents("\(tg)=a.desktop;\n\(tg)=\(id);\n", "\(tg)=c.desktop\n").write(to: url)
        handler().register(scheme: "tg")
        XCTAssertEqual(try Data(contentsOf: url), contents("\(tg)=\(id);a.desktop;\n", "\(tg)=c.desktop;\(id);\n"))
    }

    func testAChoiceMadeAfterTheRegistrationIsKept() throws {
        let chosen = "[Added Associations]\n\(tg)=\(id);other.desktop;\n\n[Default Applications]\n\(tg)=other.desktop"
        let removed = "[Removed Associations]\n\(tg)=\(id);\n"
        for text in [chosen, removed] {
            try write(text, to: list)
            handler().register(scheme: "tg")
            XCTAssertEqual(try read(list), text)
        }
        try write("[Added Associations]\n\(tg)=\(id);\n[Default Applications]", to: list)
        handler().register(scheme: "tg")
        XCTAssertEqual(try read(list), "[Added Associations]\n\(tg)=\(id);\n[Default Applications]\n\(tg)=\(id);")
    }

    func testTheCommandFollowsTheQuotingRules() throws {
        var commands = [
            "/opt/Телеграм-1.0_b+c,d:e@f!/telegram": "/opt/Телеграм-1.0_b+c,d:e@f!/telegram",
            #"/a"b`c$d\e/telegram"#: #""/a\\"b\\`c\\$d\\\\e/telegram""#,
            "/a\"\u{301}/telegram": "\"/a\\\\\"\u{301}/telegram\"",
            "/50%u/telegram": "env /50%%u/telegram",
            "/50%F/telegram": "env /50%%F/telegram",
            "/50 %/telegram": #"env "/50 %%/telegram""#,
        ]
        for character in " '><~|&;*?#()" { commands["/a\(character)b"] = "\"/a\(character)b\"" }
        for (path, command) in commands {
            handler(path).register(scheme: "tg")
            XCTAssertTrue(try read(entry).contains("\nExec=\(command) %u\n"), path)
        }
        handler(#"/a\b c%"#).register(scheme: "tg")
        XCTAssertTrue(try read(entry).contains("\nTryExec=" + #"/a\\b c%"# + "\n"))
    }

    func testNoDefaultIsSetWithoutAValidEntry() throws {
        for path in ["telegram", "", "/a=b/telegram", "/a\nb/telegram", "/a\u{7f}/telegram"] {
            handler(path).register(scheme: "tg")
            XCTAssertFalse(files.fileExists(atPath: entry) || files.fileExists(atPath: list), path)
        }
        try write("not a directory", to: root + "/data")
        handler().register(scheme: "tg")
        XCTAssertFalse(files.fileExists(atPath: list))
    }

    func testMissingAndRelativeDirectoriesFallBackToHome() throws {
        var links = handler()
        links.environment = ["XDG_CONFIG_HOME": "relative"]
        links.register(scheme: "tg")
        XCTAssertTrue(files.fileExists(atPath: root + "/home/.local/share/applications/" + id))
        XCTAssertTrue(try read(root + "/home/.config/mimeapps.list").contains(id))
        XCTAssertEqual(try attribute(.posixPermissions, of: root + "/home/.config") as NSNumber, 0o700)
    }

    func testAnInstalledEntryIsUsedAndNotShadowed() throws {
        handler(installed: "org.telegram.app.desktop").register(scheme: "tg")
        XCTAssertTrue(try read(list).contains("\(tg)=org.telegram.app.desktop;"))
        XCTAssertFalse(files.fileExists(atPath: root + "/data"))
    }

    private func install(_ name: String, in folder: String = "system", _ lines: String = "Exec=other %u\nMimeType=x-scheme-handler/tg;") throws {
        try files.createDirectory(atPath: root + "/" + folder + "/applications", withIntermediateDirectories: true)
        try write("[Desktop Entry]\nType=Application\n\(lines)\n", to: root + "/" + folder + "/applications/" + name)
    }

    private func start(_ executable: String = "/opt/Telegram/telegram") {
        handler(executable).registerUnlessTaken(scheme: "tg", installedEntry: "telegram.desktop")
    }

    func testAFreeSchemeIsTakenOnce() throws {
        try install("firefox.desktop", "Exec=firefox %u\nMimeType=text/html;x-scheme-handler/https;")
        try install("gone.desktop", "Hidden=true\nMimeType=x-scheme-handler/tg;")
        try write("[Default Applications]\n\(tg)=uninstalled.desktop\n", to: list)
        start()
        XCTAssertEqual(try read(list), "[Default Applications]\n\(tg)=\(id);uninstalled.desktop;\n\n[Added Associations]\n\(tg)=\(id);\n")
        let written: (NSNumber, NSNumber) = try (attribute(.systemFileNumber, of: entry), attribute(.systemFileNumber, of: list))
        start()
        XCTAssertEqual(try attribute(.systemFileNumber, of: entry), written.0)
        XCTAssertEqual(try attribute(.systemFileNumber, of: list), written.1)
    }

    func testAnotherProgramKeepsTheScheme() throws {
        try install("org.telegram.desktop.desktop")
        start()
        XCTAssertFalse(files.fileExists(atPath: entry) || files.fileExists(atPath: list))
        try files.removeItem(atPath: root + "/system")
        try install("chosen.desktop", "Exec=chosen %u")
        let chosen = "[Default Applications]\n\(tg)=chosen.desktop\n"
        try write(chosen, to: list)
        start()
        XCTAssertEqual(try read(list), chosen)
        XCTAssertFalse(files.fileExists(atPath: entry))
    }

    func testAMovedProgramKeepsItsEntryRightAfterAnotherOneAppeared() throws {
        start()
        let written = try read(list)
        try install("org.telegram.desktop.desktop")
        start("/home/me/telegram")
        XCTAssertTrue(try read(entry).contains("\nExec=/home/me/telegram %u\n"))
        XCTAssertEqual(try read(list), written)
    }

    func testTheEntryOfAPackageIsNamedInsteadOfASecondOne() throws {
        for exec in [#"Exec="/opt/Telegram/telegram" %u"#, "Exec=/opt/Telegram/telegram %u"] {
            try install("telegram.desktop", in: "data", exec)
            start()
            XCTAssertEqual(try read(list), "[Default Applications]\n\(tg)=telegram.desktop;\n\n[Added Associations]\n\(tg)=telegram.desktop;\n")
            XCTAssertFalse(files.fileExists(atPath: entry))
            try files.removeItem(atPath: list)
        }
        try install("telegram.desktop", in: "data", "Exec=/usr/bin/other %u")
        start()
        XCTAssertTrue(try read(list).contains("\(tg)=\(id);"))
    }

    func testAReservedPackagePathIsNamedInsteadOfASecondOne() throws {
        let executable = "/opt/50% done/Telegram"
        try install("telegram.desktop", in: "data", #"Exec=/bin/sh "/opt/50%% done/Telegram" %u"#)
        start(executable)
        XCTAssertEqual(try read(list), "[Default Applications]\n\(tg)=telegram.desktop;\n\n[Added Associations]\n\(tg)=telegram.desktop;\n")
        XCTAssertFalse(files.fileExists(atPath: entry))
    }

    func testNothingIsWrittenInASandbox() throws {
        var links = handler()
        links.environment["SNAP"] = "/snap/telegram/1"
        links.register(scheme: "tg")
        try write("", to: root + "/flatpak-info")
        handler().register(scheme: "tg")
        XCTAssertFalse(files.fileExists(atPath: root + "/data") || files.fileExists(atPath: list))
    }

    func testALinkedListIsUpdatedInPlaceAndAProtectedOneIsLeftAlone() throws {
        try files.createDirectory(atPath: root + "/dotfiles", withIntermediateDirectories: true)
        try files.createSymbolicLink(atPath: list, withDestinationPath: "../dotfiles/list")
        handler().register(scheme: "tg")
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: list), "../dotfiles/list")
        try write("", to: root + "/dotfiles/list")
        handler().register(scheme: "tg")
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: list), "../dotfiles/list")
        XCTAssertTrue(try read(root + "/dotfiles/list").contains(id))
        try XCTSkipIf(getuid() == 0, "root may write to every file")
        for mode in [0o444, 0o200] {
            try files.removeItem(atPath: list)
            try write("text/html=firefox.desktop", to: list)
            try files.setAttributes([.posixPermissions: mode], ofItemAtPath: list)
            handler().register(scheme: "tg")
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list)
            XCTAssertEqual(try read(list), "text/html=firefox.desktop")
        }
    }

    func testAProtectedMimeappsListDoesNotLeaveADesktopEntryBehind() throws {
        try write("text/html=firefox.desktop", to: list)
        try files.setAttributes([.posixPermissions: 0o444], ofItemAtPath: list)
        try XCTSkipIf(getuid() == 0, "root may write to every file")
        defer { try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list) }

        handler().register(scheme: "tg")

        XCTAssertFalse(files.fileExists(atPath: entry))
        XCTAssertEqual(try read(list), "text/html=firefox.desktop")

        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list)
        handler().register(scheme: "tg")
        XCTAssertTrue(files.fileExists(atPath: entry))
        XCTAssertTrue(try read(list).contains(id))
    }

    func testTheWorkspaceRegistersThroughItsHandlerOrItsBase() {
        let bus = SilentPortalWorkspaceBus()
        let inner = PortalWorkspace(bus: bus, base: Platform.current.workspace)
        let outer = PortalWorkspace(bus: bus, base: inner)
        outer.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        XCTAssertFalse(files.fileExists(atPath: list))
        inner.linkHandler = handler()
        outer.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        XCTAssertTrue(files.fileExists(atPath: list))
    }
}
#endif
