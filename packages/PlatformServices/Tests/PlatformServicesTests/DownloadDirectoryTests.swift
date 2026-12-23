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
        try write("# XDG_DOWNLOAD_DIR=\"/old\"\r\n XDG_DOWNLOAD_DIR = \"$HOME/Téléchargements 1/\" # local\r\n")
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: "relative"), home.path + "/Téléchargements 1")
    }

    func testExplicitConfigAndLastAssignment() throws {
        try write(#"XDG_DOWNLOAD_DIR="$HOME/Default""#)
        let relative = "custom #1"
        try write("XDG_DOWNLOAD_DIR=\"/first\"\n" + #"XDG_DOWNLOAD_DIR="/mnt/a\"b\$c\\d""#, in: relative)
        let absolute = try XCTUnwrap(URLComponents(url: home.appendingPathComponent(relative), resolvingAgainstBaseURL: true)?.path)
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: relative), home.path + "/Default")
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: absolute), #"/mnt/a"b$c\d"#)
    }

    func testDisabledDirectoryUsesHome() throws {
        try write(#"XDG_DOWNLOAD_DIR="$HOME/""#)
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: nil), home.path)
    }

    func testMissingMalformedAndOversizedSettings() throws {
        let fallback = home.path + "/Downloads"
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: nil), fallback)
        for value in ["relative", "$HOMELESS/a", "$HOME/$(cmd)", "/a\0b", "/`cmd`", "/a\" trailing", "/" + String(repeating: "a", count: 65536)] {
            try write("XDG_DOWNLOAD_DIR=\"\(value)\"")
            XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: nil), fallback)
        }
    }

    #if os(Linux)
    func testRelativeSymlinkToUserDirs() throws {
        let config = home.appendingPathComponent(".config")
        let target = home.appendingPathComponent("dotfiles/user-dirs.dirs")
        let fallback = home.path + "/Downloads"
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: config.appendingPathComponent("user-dirs.dirs").path,
                                                   withDestinationPath: "../dotfiles/user-dirs.dirs")
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: nil), fallback)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: nil), fallback)
        try FileManager.default.removeItem(at: target)
        try write(#"XDG_DOWNLOAD_DIR="$HOME/Téléchargements 1""#, in: "dotfiles")
        XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: nil), home.path + "/Téléchargements 1")
        for value in ["$HOME/$(cmd)", "$HOME/" + String(repeating: "a", count: 65536)] {
            try write("XDG_DOWNLOAD_DIR=\"\(value)\"", in: "dotfiles")
            XCTAssertEqual(DownloadDirectory.resolve(home: home.path, configHome: nil), fallback)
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
