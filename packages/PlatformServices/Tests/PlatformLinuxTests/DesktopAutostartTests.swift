#if os(Linux)
import Foundation
@testable import PlatformLinux
import XCTest

final class DesktopAutostartTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("autostart-\(UUID().uuidString)").path
    private var entry: String { root + "/config/autostart/" + DesktopAutostart.name + ".desktop" }

    override func setUpWithError() throws { try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: root) }

    private func make(_ program: String = "/opt/Telegram/Telegram") -> DesktopAutostart {
        var made = DesktopAutostart(executable: program)
        (made.environment, made.home) = (["XDG_CONFIG_HOME": root + "/config"], root + "/home")
        return made
    }

    func testTheEntryFollowsTheSwitchAndTheSwitchFollowsTheEntry() throws {
        XCTAssertFalse(make().isOn)
        make().set(true)
        XCTAssertEqual(try String(contentsOfFile: entry, encoding: .utf8), "[Desktop Entry]\nType=Application\nName=Telegram\nTryExec=/opt/Telegram/Telegram\nExec=\"/opt/Telegram/Telegram\"\nTerminal=false\n")
        XCTAssertTrue(make().isOn)
        XCTAssertFalse(make("/new/Telegram").isOn, "the program was moved")
        for line in ["Hidden=true", "X-GNOME-Autostart-enabled=false"] {
            make().set(true)
            try Data((try String(contentsOfFile: entry, encoding: .utf8) + line + "\n").utf8).write(to: URL(fileURLWithPath: entry))
            XCTAssertFalse(make().isOn, line)
        }
        let other = root + "/config/autostart/telegramdesktop.desktop"
        try Data("[Desktop Entry]\nExec=telegram-desktop -autostart\n".utf8).write(to: URL(fileURLWithPath: other))
        make().set(false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: entry))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other), "an entry of another program stays")
        make(#"/opt/My "Tele" $gram/100%/Telegram"#).set(true)
        XCTAssertTrue(make(#"/opt/My "Tele" $gram/100%/Telegram"#).isOn)
    }
}
#endif
