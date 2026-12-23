import Foundation
@testable import PlatformServices
import XCTest

final class DownloadDirectoryTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: home.path) { try FileManager.default.removeItem(at: home) }
    }

    private func write(_ text: String, in directory: String = ".config") throws {
        let root = home.appendingPathComponent(directory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: root.appendingPathComponent("user-dirs.dirs"))
    }

    func testLocalizedFolderAndRelativeConfigFallback() throws {
        for name in ["Téléchargements 1", "\u{301}Archive", "Music\u{2028}Photo", "A\u{85}B"] {
            try write("# XDG_DOWNLOAD_DIR=\"/old\"\r\n XDG_DOWNLOAD_DIR = \"$HOME/\(name)/\" # local\r\n")
            XCTAssertEqual(DownloadDirectory.resolve(home: home.path, environment: ["XDG_CONFIG_HOME": "relative"]), home.path + "/" + name)
        }
    }

    func testExplicitConfigAndLastAssignment() throws {
        try write(#"XDG_DOWNLOAD_DIR="$HOME/Default""#)
        let relative = "custom #1"
        try write("XDG_DOWNLOAD_DIR=\"/first\"\n" + #"XDG_DOWNLOAD_DIR="/mnt/a\"b\$c\\d""#, in: relative)
        let absolute = try XCTUnwrap(URLComponents(url: home.appendingPathComponent(relative), resolvingAgainstBaseURL: true)?.path)
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, environment: ["HOME": "relative", "XDG_CONFIG_HOME": relative]), home.path + "/Default")
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, environment: ["XDG_CONFIG_HOME": absolute]), #"/mnt/a"b$c\d"#)
    }

    func testDisabledDirectoryUsesHome() throws {
        try write(#"XDG_DOWNLOAD_DIR="$HOME/""#)
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path), home.path)
    }

    func testMissingMalformedAndOversizedSettings() throws {
        let fallback = home.path + "/Downloads"
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path), fallback)
        for value in ["relative", "$HOMELESS/a", "$HOME/$(cmd)", "/a\0b", "/`cmd`", "/a\" trailing", "/" + String(repeating: "a", count: 65536)] {
            try write("XDG_DOWNLOAD_DIR=\"\(value)\"")
            XCTAssertEqual(DownloadDirectory.resolve(home: home.path), fallback)
        }
    }

    #if os(Linux)
    func testRelocatedHomeForConfigAndExpansion() throws {
        try write(#"XDG_DOWNLOAD_DIR="$HOME/Local""#)
        XCTAssertEqual(DownloadDirectory.resolve(home: "/other", environment: ["HOME": home.path]), home.path + "/Local")
    }

    func testRelativeSymlinkToUserDirs() throws {
        let config = home.appendingPathComponent(".config")
        let target = home.appendingPathComponent("dotfiles/user-dirs.dirs")
        let fallback = home.path + "/Downloads"
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: config.appendingPathComponent("user-dirs.dirs").path,
                                                   withDestinationPath: "../dotfiles/user-dirs.dirs")
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path), fallback)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path), fallback)
        try FileManager.default.removeItem(at: target)
        try write(#"XDG_DOWNLOAD_DIR="$HOME/Téléchargements 1""#, in: "dotfiles")
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path), home.path + "/Téléchargements 1")
        for value in ["$HOME/$(cmd)", "$HOME/" + String(repeating: "a", count: 65536)] {
            try write("XDG_DOWNLOAD_DIR=\"\(value)\"", in: "dotfiles")
            XCTAssertEqual(DownloadDirectory.resolve(home: home.path), fallback)
        }
    }
    #endif

    func testRedirectedAndMissingDownloadsFolder() {
        let redirected = home.appendingPathComponent("Téléchargements 1", isDirectory: true)
        XCTAssertEqual(DownloadDirectory.resolve(downloads: redirected), redirected.path)
        XCTAssertEqual(DownloadDirectory.resolve(downloads: nil), ("~/Downloads/" as NSString).expandingTildeInPath)
    }

    #if os(Windows)
    func testDefaultUsesWindowsDownloadsFolder() {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        XCTAssertEqual(Platform.current.workspace.defaultDownloadDirectory, downloads?.path ?? ("~/Downloads/" as NSString).expandingTildeInPath)
    }
    #endif

    #if os(macOS)
    func testExistingDefault() {
        XCTAssertEqual(Platform.current.workspace.defaultDownloadDirectory, ("~/Downloads/" as NSString).expandingTildeInPath)
    }
    #endif
}
