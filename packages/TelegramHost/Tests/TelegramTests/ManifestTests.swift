import Foundation
import XCTest

final class ManifestTests: XCTestCase {
    private func text(_ path: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: #filePath).appendingPathComponent("../../../\(path)").standardized, encoding: .utf8) }

    func testThePackageLinksItsOwnManifest() throws {
        let package = try text("Package.swift")
        XCTAssertTrue(package.contains("/Windows/Telegram.exe.manifest"))
        XCTAssertFalse(package.contains("LoomDesktop.exe.manifest"))
    }

    func testWindowsManifestSupportsLongPathsUTF8AndTheWindowHost() throws {
        let manifest = try text("Windows/Telegram.exe.manifest")
        for setting in ["<longPathAware xmlns=\"http://schemas.microsoft.com/SMI/2016/WindowsSettings\">true</longPathAware>", "<activeCodePage xmlns=\"http://schemas.microsoft.com/SMI/2019/WindowsSettings\">UTF-8</activeCodePage>",
                        "PerMonitorV2", "SegmentHeap", "Microsoft.Windows.Common-Controls", "asInvoker"] { XCTAssertTrue(manifest.contains(setting), setting) }
    }

    func testAndroidSendsBackToTheProgram() throws {
        XCTAssertTrue(try text("Android/AndroidManifest.xml").contains("android:enableOnBackInvokedCallback=\"false\""))
    }
}
