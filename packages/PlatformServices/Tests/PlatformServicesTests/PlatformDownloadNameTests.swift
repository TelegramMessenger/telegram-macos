import Foundation
@testable import PlatformServices
import XCTest

final class PlatformDownloadNameTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testPreservesFinalExtensionAndOnlyLooksUpMissingTypes() throws {
        func unexpected() -> String? { XCTFail("Unexpected MIME lookup"); return nil }
        let name = try XCTUnwrap(PlatformDownloadName("archive.tar.GZ", fallbackExtension: unexpected()))
        XCTAssertEqual(name.fileName, "archive.tar.GZ")
        XCTAssertEqual(PlatformDownloadName("photo", fallbackExtension: "jpg")?.fileName, "photo.jpg")
        XCTAssertEqual(PlatformDownloadName(".profile", fallbackExtension: nil)?.fileName, "_profile")
        XCTAssertEqual(PlatformDownloadName("", fallbackExtension: "bin")?.fileName, "_.bin")
        XCTAssertNil(PlatformDownloadName("x", fallbackExtension: "../y"))
        XCTAssertNil(PlatformDownloadName("x." + String(repeating: "z", count: 255), fallbackExtension: nil))
    }

    func testWindowsDeviceNamesAndSeparators() {
        for raw in ["CON.txt", "com¹.tar.gz", "lpt9 .png", "AUX", "CONOUT$"] {
            XCTAssertEqual(PlatformDownloadName(raw, fallbackExtension: nil, windows: true)?.fileName, "_" + raw)
        }
        XCTAssertEqual(PlatformDownloadName("a\\b:c*?.txt. ", fallbackExtension: nil, windows: true)?.fileName, "a_b_c__.txt")
        XCTAssertEqual(PlatformDownloadName("a\\b:c*?.txt", fallbackExtension: nil, windows: false)?.fileName, "a\\b:c*?.txt")
    }

    func testSingleComponentEvenWithCombiningMarks() throws {
        let name = try XCTUnwrap(PlatformDownloadName("../\u{301}a/b\0c", fallbackExtension: nil))
        XCTAssertFalse(name.fileName.hasPrefix("."))
        XCTAssertFalse(name.fileName.utf8.contains(47))
        XCTAssertFalse(name.fileName.utf8.contains(0))
        XCTAssertNil(name.copy(in: "") { _ in XCTFail() })
    }

    func testRealCopiesKeepExistingFileAndNumberBeforeLastExtension() throws {
        let name = try XCTUnwrap(PlatformDownloadName("a.tar.gz", fallbackExtension: nil))
        let source = folder.appendingPathComponent("source")
        try Data([1]).write(to: source)
        let original = folder.appendingPathComponent(name.fileName)
        try Data([2]).write(to: original)
        for index in 1...2 {
            let path = try XCTUnwrap(name.copy(in: folder.path) { try FileManager.default.copyItem(atPath: source.path, toPath: $0) })
            XCTAssertEqual(path, folder.appendingPathComponent("a.tar (\(index)).gz").path)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data([1]))
        }
        XCTAssertEqual(try Data(contentsOf: original), Data([2]))
    }

    func testCollisionAfterCheckRecomputesUnicodeBudget() throws {
        let unit = "🌊"
        let name = try XCTUnwrap(PlatformDownloadName(String(repeating: unit, count: 80), fallbackExtension: "mp4"))
        var attempts = 0
        let path = try XCTUnwrap(name.copy(in: folder.path) { _ in
            attempts += 1
            if attempts <= 10 { throw CocoaError(.fileWriteFileExists) }
        })
        let leaf = (path as NSString).lastPathComponent
        XCTAssertEqual(leaf, String(repeating: unit, count: (255 - " (10).mp4".utf8.count) / unit.utf8.count) + " (10).mp4")
        XCTAssertLessThanOrEqual(leaf.utf8.count, 255)
    }

    func testRealWriteAtComponentLimit() throws {
        let name = try XCTUnwrap(PlatformDownloadName(String(repeating: "a", count: 300) + ".pdf", fallbackExtension: nil))
        for ending in [".pdf", " (1).pdf"] {
            let path = try XCTUnwrap(name.copy(in: folder.path) { try Data([1]).write(to: URL(fileURLWithPath: $0), options: .withoutOverwriting) })
            XCTAssertEqual((path as NSString).lastPathComponent, String(repeating: "a", count: 255 - ending.utf8.count) + ending)
        }
    }

    func testOtherCopyErrorsStopImmediately() throws {
        let name = try XCTUnwrap(PlatformDownloadName("notes", fallbackExtension: nil))
        var attempts = 0
        XCTAssertNil(name.copy(in: folder.path) { _ in
            attempts += 1
            throw CocoaError(.fileWriteNoPermission)
        })
        XCTAssertEqual(attempts, 1)
    }

    func testPathExtensionHandlesRepeatedSlashesAndMatchesFoundationRules() {
        let cases: [(String, String)] = [
            ("a//é", ""),
            ("a///a//", ""),
            ("a//é.txt", "txt"),
            ("a/b.tar.gz", "gz"),
            ("a/b.tar.gz/", "gz"),
            ("a/b.tar.gz///", "gz"),
            (".hidden", ""),
            (".hidden.txt", "txt"),
            ("a/.hidden", ""),
            ("a/.hidden/", ""),
            ("a/.hidden.txt", "txt"),
            (".", ""),
            ("..", ""),
            ("a/.", ""),
            ("a/..", ""),
            ("..foo", "foo"),
            ("a/b.", ""),
            ("a/b.c/d", ""),
            ("a/b.c/d/", ""),
            ("a/b.c/d.e", "e"),
            ("a/b\\c.txt", "txt"),
            ("a.\u{0301}", "\u{0301}"),
            ("a/.\u{0301}", ""),
            ("/", ""),
            ("///", ""),
            ("", ""),
            ("foo", ""),
            ("foo.MP4", "MP4"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(PlatformDownloadName.pathExtension(input), expected, "input: \(input)")
        }
    }
}
