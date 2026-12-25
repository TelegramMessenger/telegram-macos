import Foundation
import XCTest

/// The manifest that `Telegram.exe` links on Windows. Read as text, so the check runs on every system.
final class WindowsManifestTests: XCTestCase {
    private let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ path: String) throws -> String { try String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8) }

    func testThePackageLinksItsOwnManifest() throws {
        let package = try text("Package.swift")
        XCTAssertTrue(package.contains("/Windows/Telegram.exe.manifest"))
        XCTAssertFalse(package.contains("LoomDesktop.exe.manifest"))
    }

    func testPathsOfAnyLengthAndNamesInAnyLanguageReachTheProgram() throws {
        let manifest = try text("Windows/Telegram.exe.manifest")
        XCTAssertTrue(manifest.contains("<longPathAware xmlns=\"http://schemas.microsoft.com/SMI/2016/WindowsSettings\">true</longPathAware>"))
        XCTAssertTrue(manifest.contains("<activeCodePage xmlns=\"http://schemas.microsoft.com/SMI/2019/WindowsSettings\">UTF-8</activeCodePage>"))
    }

    func testWhatTheWindowHostNeedsStaysInTheManifest() throws {
        let manifest = try text("Windows/Telegram.exe.manifest")
        for needed in ["PerMonitorV2", "SegmentHeap", "Microsoft.Windows.Common-Controls", "asInvoker"] { XCTAssertTrue(manifest.contains(needed), needed) }
    }
}
