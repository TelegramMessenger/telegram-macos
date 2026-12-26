#if os(Windows)
import Foundation
import PlatformWindows
import WinSDK
import XCTest

final class WindowsLongPathsTests: XCTestCase {
    func testAFileWithALongPathOpensWithoutTheSettingOfTheSystem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = (0 ..< 12).reduce(root) { place, _ in place.appendingPathComponent(String(repeating: "folder", count: 5), isDirectory: true) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("db_sqlite").path.replacingOccurrences(of: "/", with: "\\")
        XCTAssertGreaterThan(path.utf16.count, Int(MAX_PATH))
        WindowsLongPaths.allow()
        let file = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        XCTAssertNotEqual(file, INVALID_HANDLE_VALUE, "error \(GetLastError())")
        if file != INVALID_HANDLE_VALUE { CloseHandle(file) }
    }
}
#endif
