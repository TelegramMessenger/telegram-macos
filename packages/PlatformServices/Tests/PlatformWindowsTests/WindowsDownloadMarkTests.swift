import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsDownloadMarkTests: XCTestCase {
    private let base = FakeBaseWorkspace()
    private var isAllowed = true
    private var files: [String] = []
    private var streams: [String] = []
    private var contents: [String] = []
    private lazy var mark = WindowsDownloadMark(isAllowed: { [unowned self] in isAllowed }, write: { [unowned self] content, stream, file in
        contents.append(String(decoding: content, as: UTF8.self))
        streams.append(stream)
        files.append(file)
    })

    private func workspace(_ mark: WindowsDownloadMark) -> WindowsWorkspace { WindowsWorkspace(shell: FakeShellBus(), base: base, downloadMark: mark) }

    func testTheMarkIsAStreamOfTheSavedFile() throws {
        let long = String(repeating: "a", count: 250)
        for address in ["file:///C:/Users/Alice/Downloads/report%20%231.pdf", "file:///D:/%D0%B7%D0%B2%D1%96%D1%82.docm", "file://server/share/setup.exe", "file:///C:/\(long).ps1"] {
            workspace(mark).markDownloaded(try XCTUnwrap(URL(string: address)))
        }
        XCTAssertEqual(files, ["\\\\?\\C:\\Users\\Alice\\Downloads\\report #1.pdf", "\\\\?\\D:\\звіт.docm", "\\\\?\\UNC\\server\\share\\setup.exe", "\\\\?\\C:\\\(long).ps1"])
        XCTAssertEqual(streams, files.map { $0 + ":Zone.Identifier" })
        XCTAssertEqual(contents, files.map { _ in "[ZoneTransfer]\r\nZoneId=3\r\n" })
        XCTAssertTrue(base.downloaded.isEmpty)
    }

    func testADocumentOpensOnlyWithTheInternetMark() throws {
        let shell = FakeShellBus()
        var saved: [UInt8]?
        let workspace = WindowsWorkspace(shell: shell, base: base, downloadMark: WindowsDownloadMark(isAllowed: { true }, write: { _, _, _ in }, read: { stream, limit in
            XCTAssertEqual(stream, "\\\\?\\C:\\a.pdf:Zone.Identifier")
            return saved.map { Array($0.prefix(limit)) }
        }))
        let file = try XCTUnwrap(URL(string: "file:///C:/a.pdf"))
        let mark = "[ZoneTransfer]\r\nZoneId=3\r\n"
        for content in [nil, "", "[ZoneTransfer]\r\nZoneId=4\r\n", mark + "x", mark] {
            saved = content.map { Array($0.utf8) }
            XCTAssertEqual(workspace.openDocument(file), content == mark, content ?? "no mark")
        }
        XCTAssertEqual(shell.files, ["C:\\a.pdf"])
    }

    func testThePolicyAndOtherAddressesLeaveNoMark() throws {
        for address in ["https://example.org/C:/a.exe", "file:///tmp/a.exe", "file:///C:/a%2Fb.exe", "file:///C:/a.exe?b", "file:///C:/a%00.exe"] {
            mark.apply(to: try XCTUnwrap(URL(string: address)))
        }
        isAllowed = false
        mark.apply(to: try XCTUnwrap(URL(string: "file:///C:/a.exe")))
        XCTAssertEqual(streams, [])
    }

    #if os(Windows)
    func testWindowsTakesSavedFilesForDownloads() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = workspace(WindowsDownloadMark(isAllowed: { true }, write: WindowsDownloadMark.writeStream))
        let longName = String(repeating: "a", count: 255 - folder.path.utf16.count)
        let saved = ["setup.exe", "звіт #1.docm", longName].map { folder.appendingPathComponent($0, isDirectory: false) }
        let own = folder.appendingPathComponent("own.exe", isDirectory: false)
        for file in saved + [own] { try Data("content".utf8).write(to: file) }
        XCTAssertEqual(try zones(saved + [own]), ["MyComputer", "MyComputer", "MyComputer", "MyComputer"])
        for file in saved + saved + [folder, folder.appendingPathComponent("gone.exe", isDirectory: false)] { workspace.markDownloaded(file) }
        XCTAssertEqual(try zones(saved + [own, folder]), ["Internet", "Internet", "Internet", "MyComputer", "MyComputer"])
        XCTAssertEqual(try saved.map { try String(decoding: Data(contentsOf: $0), as: UTF8.self) }, ["content", "content", "content"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 4)
    }

    private func zones(_ files: [URL]) throws -> [String] {
        let shell = Process(), output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        shell.arguments = ["-NoProfile", "-NonInteractive", "-Command", "$env:SAVED_FILES.Split('|') | ForEach-Object { [Security.Policy.Zone]::CreateFromUrl($_).SecurityZone }"]
        shell.environment = ProcessInfo.processInfo.environment.merging(["SAVED_FILES": files.compactMap(WindowsFilePath.windowsPath).joined(separator: "|")]) { $1 }
        shell.standardOutput = output
        try shell.run()
        let text = output.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        return String(decoding: text, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }
    #endif
}
