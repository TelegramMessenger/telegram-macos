import Foundation
@testable import PlatformWindows
import XCTest

final class WindowsSendToTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("send-to-" + UUID().uuidString)
    private var sendTo: String { root.appendingPathComponent("SendTo").path }
    private var marker: String { root.appendingPathComponent("data/send-to-written").path }
    private var shortcut: String { sendTo + "/Telegram.lnk" }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(atPath: sendTo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root.appendingPathComponent("data").path, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func install(_ program: String = #"C:\Program Files\Telegram\Telegram.exe"#, folder: String? = nil) -> Bool {
        WindowsSendTo(folder: folder ?? sendTo, program: program, marker: marker).installOnce()
    }

    #if os(Windows)
    func testWindowsStartsTheProgramWithTheOptionAndTheFile() throws {
        let folder = root.appendingPathComponent("Телеграм & 100% #1"), program = folder.appendingPathComponent("Telegram.cmd"), shell = Process()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("@echo %1 %2>\"%~dp0got\"".utf8).write(to: program)
        try Data().write(to: URL(fileURLWithPath: marker))
        try XCTUnwrap("--share".data(using: .utf16LittleEndian)).write(to: URL(fileURLWithPath: shortcut))
        XCTAssertTrue(install(program.path), "the shortcut of an earlier version is written again")
        shell.executableURL = URL(fileURLWithPath: #"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"#)
        shell.arguments = ["-NoProfile", "-NonInteractive", "-Command", "Start-Process -Wait -WindowStyle Hidden '\(shortcut)' picture.png"]
        try shell.run()
        shell.waitUntilExit()
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("got"), encoding: .utf8), "--share picture.png\r\n")
    }
    #endif

    func testWithoutAFolderOrAPathNothingIsWrittenAndItIsTriedAgainNextTime() throws {
        XCTAssertFalse(install(folder: root.appendingPathComponent("missing").path))
        XCTAssertFalse(install("Telegram.exe"))
        XCTAssertFalse(install(#"C:\"# + String(repeating: "a", count: 256) + #"\Telegram.exe"#))
        XCTAssertFalse(WindowsSendTo(folder: nil, program: #"C:\Telegram.exe"#, marker: marker).installOnce())
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shortcut))
        XCTAssertTrue(install())
    }

    func testTheFolderComesFromTheRoamingFolderOfThePerson() {
        XCTAssertEqual(WindowsSendTo.folder(environment: ["AppData": #"C:\Users\a\AppData\Roaming"#]), #"C:\Users\a\AppData\Roaming\Microsoft\Windows\SendTo"#)
        XCTAssertNil(WindowsSendTo.folder(environment: ["APPDATA": ""]))
        XCTAssertNil(WindowsSendTo.folder(environment: [:]))
    }
}
