#if os(Windows)
import Foundation
import PlatformWindows
import XCTest

final class WindowsProgramTests: XCTestCase {
    func testAConsoleProgramRunsInItsFolderWithoutAWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Папка " + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = "$w = Add-Type -PassThru -Name W -Member '[DllImport(\"kernel32\")] public static extern IntPtr GetConsoleWindow();'; exit 7 + ($w::GetConsoleWindow() -ne 0)"
        try Data(script.utf8).write(to: folder.appendingPathComponent("look.ps1"))
        let shell = WindowsProgram.systemFolder + "\\WindowsPowerShell\\v1.0\\powershell.exe"
        XCTAssertEqual(try WindowsProgram("\"\(shell)\" -NoProfile -ExecutionPolicy Bypass -File look.ps1", in: folder).waitUntilExit(), 7)
        XCTAssertThrowsError(try WindowsProgram("no such program"))
    }
}
#endif
