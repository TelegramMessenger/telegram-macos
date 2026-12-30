#if os(Windows)
import Foundation
@testable import PlatformWindows
import WinSDK
import XCTest

final class WindowsAutostartTests: XCTestCase {
    private let folder = #"Software\TelegramAutostartTests-"# + UUID().uuidString, entry = WindowsAutostart.name
    private let program = #"C:\Program Files\Telegram\Telegram.exe"#, registry = WindowsRegistryReader()
    private var run: String { folder + #"\Run"# }

    override func tearDown() { RegDeleteTreeW(HKEY_CURRENT_USER, Array(folder.utf16) + [0]) }

    private func autostart(_ program: String) throws -> WindowsAutostart {
        var autostart = try XCTUnwrap(WindowsAutostart(executable: program))
        autostart.folder = folder
        return autostart
    }

    private func write(_ units: [UInt16], to value: String, at key: String, type: DWORD = DWORD(REG_SZ)) {
        XCTAssertEqual(RegSetKeyValueW(HKEY_CURRENT_USER, Array(key.utf16) + [0], Array(value.utf16) + [0], type, units, DWORD(units.count * 2)), ERROR_SUCCESS)
    }

    func testTheEntryFollowsTheSwitchAndTheSwitchFollowsTheEntry() throws {
        let autostart = try autostart(program.replacingOccurrences(of: "\\", with: "/")), approval = folder + #"\Explorer\StartupApproved\Run"#
        XCTAssertFalse(autostart.isOn)
        autostart.set(true)
        XCTAssertTrue(autostart.isOn)
        XCTAssertEqual(registry.string(entry, at: run), "\"\(program)\"")
        XCTAssertFalse(try self.autostart(#"C:\New\Telegram.exe"#).isOn, "the program was moved")
        for (mark, isOn) in [(UInt16(2), true), (3, false), (6, true), (7, false)] {
            write([mark, 0, 0, 0, 0, 0], to: entry, at: approval, type: DWORD(REG_BINARY))
            XCTAssertEqual(autostart.isOn, isOn, "the Task Manager wrote \(mark)")
        }
        autostart.set(true)
        XCTAssertTrue(autostart.isOn)
        for (command, isOn) in [("\"\(program.uppercased())\" --hidden", true), ("\"\(program).old\"", false), (program, false)] {
            write(Array(command.utf16) + [0], to: entry, at: run)
            XCTAssertEqual(autostart.isOn, isOn, command)
        }
        write([0x41, 0], to: "Telegram Desktop", at: run)
        write([2, 0, 0, 0, 0, 0], to: entry, at: approval, type: DWORD(REG_BINARY))
        autostart.set(false)
        XCTAssertFalse(autostart.isOn)
        XCTAssertNil(registry.string(entry, at: run))
        XCTAssertNil(registry.value(entry, at: approval), "the mark of the Task Manager goes too")
        XCTAssertEqual(registry.string("Telegram Desktop", at: run), "A", "an entry of another program stays")
    }

    func testWindowsTakesNoCommandLongerThan260Characters() {
        let longest = #"C:\"# + String(repeating: "a", count: 255)
        XCTAssertNotNil(WindowsAutostart(executable: longest))
        XCTAssertNil(WindowsAutostart(executable: longest + "a"))
    }

    func testTheReaderKeepsToTheKindOfAValue() {
        write([0x41, 0x42], to: entry, at: run)
        XCTAssertEqual(registry.string(entry, at: run), "AB", "a text without its final zero")
        XCTAssertNil(registry.number(entry, at: run))
        write([0x5678, 0x1234], to: entry, at: run, type: DWORD(REG_DWORD))
        XCTAssertEqual(registry.number(entry, at: run), 0x1234_5678)
        XCTAssertNil(registry.string(entry, at: run))
    }
}
#endif
