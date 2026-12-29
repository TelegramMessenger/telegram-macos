#if os(Linux)
import Foundation
@testable import PlatformLinux
import XCTest

final class DesktopShareEntryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("share-entry-\(UUID().uuidString)").path
    private var entry: String { root + "/data/applications/" + DesktopShareEntry.name }
    private var marker: String { root + "/written" }

    override func setUpWithError() throws { try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: root) }

    private func make(_ executable: String = "/opt/Telegram/Telegram", icon: String? = nil) -> DesktopShareEntry {
        var made = DesktopShareEntry(executable: executable, icon: icon, marker: marker)
        made.environment = ["XDG_DATA_HOME": root + "/data", "SNAP": ""]
        (made.home, made.flatpakInfo) = (root + "/home", root + "/flatpak-info")
        return made
    }

    private func read(_ path: String) throws -> String { try String(contentsOfFile: path, encoding: .utf8) }

    func testTheEntryStartsTheProgramWithTheFilesAndHasNoType() throws {
        XCTAssertTrue(make(icon: "/opt/Telegram/telegram.png").writeOnce())
        let text = try read(entry)
        XCTAssertEqual(text, """
        [Desktop Entry]
        Type=Application
        Name=Send files with Telegram
        TryExec=/opt/Telegram/Telegram
        Exec="/opt/Telegram/Telegram" --share %F
        Icon=/opt/Telegram/telegram.png
        Terminal=false
        StartupWMClass=telegram

        """)
        XCTAssertFalse(text.contains("MimeType"), "a type would make the program the default for it")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: root + "/data/applications")[.posixPermissions] as? Int, 0o700)
    }

    func testNothingIsWrittenInASandboxOrForAPathTheFormatCannotHold() throws {
        var snap = make()
        snap.environment["SNAP"] = "/snap/telegram/1"
        XCTAssertFalse(snap.writeOnce())
        try Data().write(to: URL(fileURLWithPath: root + "/flatpak-info"))
        XCTAssertFalse(make().writeOnce())
        try FileManager.default.removeItem(atPath: root + "/flatpak-info")
        for executable in ["Telegram", "/opt/a\nb/Telegram"] {
            XCTAssertFalse(make(executable).writeOnce(), executable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/data"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
    }

    func testAnEqualsPathUsesTheShellWrapper() throws {
        XCTAssertTrue(make("/opt/a=b/Telegram").writeOnce())
        let text = try read(entry)
        XCTAssertTrue(text.contains("TryExec=/opt/a=b/Telegram"))
        XCTAssertTrue(text.contains(#"Exec=/bin/sh -c "exec \\"\\$0\\" \\"\\$@\\"" "/opt/a=b/Telegram" --share %F"#))
    }

    func testAnEqualsPathStartsAnElfThroughTheShellWrapper() throws {
        let executable = root + "/a=b/Telegram"
        try FileManager.default.createDirectory(atPath: root + "/a=b", withIntermediateDirectories: false)
        try FileManager.default.copyItem(atPath: "/bin/true", toPath: executable)
        XCTAssertTrue(make(executable).writeOnce())

        let process = try Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", #"exec "$0" "$@""#, executable, "--share"])
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testAPathWithBackslashesCanBeMoved() throws {
        let old = root + #"/old/a\b/Telegram"#
        let current = root + #"/new/a\b/Telegram"#
        XCTAssertTrue(make(old).writeOnce())
        XCTAssertTrue(make(current).writeOnce())
        XCTAssertTrue(try read(entry).contains(#"TryExec=/new/a\\b/Telegram"#))
    }

    func testAPathWithBackslashesIsNotRewrittenWhenItDidNotMove() throws {
        let executable = root + #"/a\b/Telegram"#
        try FileManager.default.createDirectory(atPath: root + #"/a\b"#, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: executable))
        XCTAssertTrue(make(executable).writeOnce())
        XCTAssertFalse(make(executable).writeOnce())
    }

    func testForeignEntryContainingExecutablePathIsLeftAlone() throws {
        let executable = root + "/Telegram"
        try FileManager.default.createDirectory(atPath: root + "/data/applications", withIntermediateDirectories: true)
        let foreign = """
        [Desktop Entry]
        Type=Application
        Name=Other
        Icon=\(executable)-icon
        Exec=/usr/bin/other --share %F
        """
        try Data(foreign.utf8).write(to: URL(fileURLWithPath: entry))
        XCTAssertFalse(make(executable).writeOnce())
        XCTAssertEqual(try read(entry), foreign)
    }

    func testForeignTryExecWithoutShareIsLeftAlone() throws {
        let executable = root + "/Telegram"
        try FileManager.default.createDirectory(atPath: root + "/data/applications", withIntermediateDirectories: true)
        let foreign = """
        [Desktop Entry]
        Type=Application
        Name=Other
        TryExec=\(executable)
        Exec=\(executable) %F
        """
        try Data(foreign.utf8).write(to: URL(fileURLWithPath: entry))
        XCTAssertFalse(make(executable).writeOnce())
        XCTAssertEqual(try read(entry), foreign)
    }

    func testForeignShareHelperIsNotTreatedAsShareEntry() throws {
        let executable = root + "/Telegram"
        try FileManager.default.createDirectory(atPath: root + "/data/applications", withIntermediateDirectories: true)
        let foreign = """
        [Desktop Entry]
        Type=Application
        Name=Other
        TryExec=\(executable)
        Exec=\(executable) --share-helper %F
        """
        try Data(foreign.utf8).write(to: URL(fileURLWithPath: entry))
        XCTAssertFalse(make(executable).writeOnce())
        XCTAssertEqual(try read(entry), foreign)
    }

    func testAPathWithSpacesAndSpecialLettersIsQuotedForTheFormat() throws {
        XCTAssertTrue(make(#"/opt/My "Tele" $gram/100%/Telegram"#).writeOnce())
        let line = try read(entry).split(separator: "\n").first { $0.hasPrefix("Exec=") }
        XCTAssertTrue(try read(entry).contains(#"TryExec=/opt/My "Tele" $gram/100%/Telegram"#))
        XCTAssertEqual(line.map(String.init), #"Exec=env "/opt/My \\"Tele\\" \\$gram/100%%/Telegram" --share %F"#)
    }

    func testTheProgramFindsItsPlaceWithoutXdgDataHome() throws {
        var made = make()
        made.environment = ["SNAP": ""]
        XCTAssertTrue(made.writeOnce())
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/home/.local/share/applications/" + DesktopShareEntry.name))
    }

    func testTheDesktopAcceptsTheEntry() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/desktop-file-validate") else { throw XCTSkip("desktop-file-validate is not installed") }
        XCTAssertTrue(make(icon: "/opt/Telegram/telegram.png").writeOnce())
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/desktop-file-validate")
        process.arguments = [entry]
        (process.standardOutput, process.standardError) = (output, output)
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, text)
    }
}
#endif
