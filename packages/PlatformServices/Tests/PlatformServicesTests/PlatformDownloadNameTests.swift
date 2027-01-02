import Foundation
@testable import PlatformServices
import XCTest

final class PlatformDownloadNameTests: FolderTestCase {
    private var folder: URL { root }

    func testPreservesFinalExtensionAndOnlyLooksUpMissingTypes() throws {
        func unexpected() -> String? { XCTFail("Unexpected MIME lookup"); return nil }
        let name = try XCTUnwrap(PlatformDownloadName("archive.tar.GZ", fallbackExtension: unexpected()))
        XCTAssertEqual(name.fileName, "archive.tar.GZ")
        XCTAssertEqual(PlatformDownloadName("photo", fallbackExtension: "jpg")?.fileName, "photo.jpg")
        XCTAssertNil(PlatformDownloadName("x", fallbackExtension: "../y"))
        XCTAssertNil(PlatformDownloadName("x." + String(repeating: "z", count: 255), fallbackExtension: nil))
        XCTAssertNil(name.copy(in: "") { _ in XCTFail() })
    }

    func testEachQuestionReachesItsRule() {
        XCTAssertEqual(PlatformDownloadName.windowsComponent("CON\u{202E}.txt"), "CON_.txt")
        XCTAssertEqual(["CON", "notes"].map(PlatformDownloadName.isWindowsDeviceName), [true, false])
        XCTAssertEqual(["a//é.pdf", "a//é.exe"].map(PlatformDownloadName.isDocument), [true, false])
        #if os(Windows)
        XCTAssertEqual(["hta", "snap"].map(PlatformDownloadName.isRiskyForSystem), [true, false])
        #elseif os(Linux)
        XCTAssertEqual(["hta", "snap"].map(PlatformDownloadName.isRiskyForSystem), [false, true])
        #else
        XCTAssertEqual(["hta", "snap"].map(PlatformDownloadName.isRiskyForSystem), [false, false])
        #endif
    }

    func testLeadingMarkDoesNotJoinTheFolderSeparator() throws {
        for (raw, saved) in [("\u{301}report.pdf", "_report.pdf"), ("\u{93E}.txt", "_.txt"), ("\u{301}", "_")] {
            let name = try XCTUnwrap(PlatformDownloadName(raw, fallbackExtension: nil))
            let path = try XCTUnwrap(name.copy(in: folder.path) { _ in })
            XCTAssertEqual(name.fileName, saved)
            XCTAssertEqual((path as NSString).lastPathComponent, saved)
            XCTAssertEqual((path as NSString).deletingLastPathComponent, folder.path)
        }
    }

    func testRealCopiesKeepExistingFileAndNumberBeforeLastExtension() throws {
        let name = try XCTUnwrap(PlatformDownloadName("a.tar.gz", fallbackExtension: nil))
        let source = try writeFile("source", [1])
        let original = try writeFile(name.fileName, [2])
        for index in 1...2 {
            let path = try XCTUnwrap(name.copy(in: folder.path) { try FileManager.default.copyItem(atPath: source.path, toPath: $0) })
            XCTAssertEqual(path, folder.appendingPathComponent("a.tar (\(index)).gz").path)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data([1]))
        }
        XCTAssertEqual(try Data(contentsOf: original), Data([2]))
    }

    func testCollisionAfterCheckRecomputesUnicodeBudget() throws {
        let unit = "🌊"
        let name = try XCTUnwrap(PlatformDownloadName(String(repeating: unit, count: 80), fallbackExtension: "mp4", windows: false))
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
        let name = try XCTUnwrap(PlatformDownloadName(String(repeating: "a", count: 300) + ".pdf", fallbackExtension: nil, windows: false))
        for ending in [".pdf", " (1).pdf"] {
            let path = try XCTUnwrap(name.copy(in: folder.path) { try Data([1]).write(to: URL(fileURLWithPath: $0), options: .withoutOverwriting) })
            XCTAssertEqual((path as NSString).lastPathComponent, String(repeating: "a", count: 255 - ending.utf8.count) + ending)
        }
    }

    func testWindowsPathsStayWithinTheClassicLimit() throws {
        let name = try XCTUnwrap(PlatformDownloadName(String(repeating: "a", count: 240) + ".pdf", fallbackExtension: nil, windows: true))
        var attempts: [String] = []
        let folder = "C:/Users/me/Downloads"
        let path = try XCTUnwrap(name.copy(in: folder) {
            attempts.append($0)
            if attempts.count == 1 { throw CocoaError(.fileWriteFileExists) }
        })
        XCTAssertEqual(attempts.map(\.utf16.count), [259, 259])
        XCTAssertTrue(path.hasSuffix("a (1).pdf"))
        let deep = "C:/" + String(repeating: "d", count: 250)
        XCTAssertEqual(name.copy(in: deep) { _ in }, deep + "/" + name.fileName)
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

    func testARefusedNameBecomesNeutralAndNeverReplacesAFile() throws {
        for (raw, expected) in [("report\u{378}.PDF", "file.PDF"), ("report.p\u{378}df", "file"), ("a.library-ms", "file.library-ms"), ("run.command ", "file"),
                                ("a.b c", "file"), ("a." + String(repeating: "x", count: 40), "file"), ("report", "file")] {
            let name = try XCTUnwrap(PlatformDownloadName(raw, fallbackExtension: nil, windows: false))
            XCTAssertEqual(name.neutral.fileName, expected, raw.debugDescription)
            let present = folder.appendingPathComponent(expected)
            try Data("other file".utf8).write(to: present)
            defer { try? FileManager.default.removeItem(at: present) }
            var attempts: [String] = []
            let path = name.copy(in: folder.path) {
                attempts.append(($0 as NSString).lastPathComponent)
                if attempts.count == 1 { throw CocoaError(.fileWriteUnknown) }
            }
            let next = expected.replacingOccurrences(of: "file", with: "file (1)")
            XCTAssertEqual(attempts, [name.fileName, next])
            XCTAssertEqual(path, folder.appendingPathComponent(next).path)
            XCTAssertEqual(try String(contentsOf: present, encoding: .utf8), "other file")
        }
        var attempts = 0
        XCTAssertNil(PlatformDownloadName("notes", fallbackExtension: nil)?.copy(in: folder.path) { _ in
            attempts += 1
            throw CocoaError(.fileWriteUnknown)
        })
        XCTAssertEqual(attempts, 2)
    }

    #if os(macOS)
    func testNamesThatTheDiskRefusesAreSaved() throws {
        for (raw, expected) in [("a\u{378}.pdf", "file.pdf"), ("a\u{FFFF}.sh", "file.sh"), ("a.p\u{378}df", "file")] {
            let name = try XCTUnwrap(PlatformDownloadName(raw, fallbackExtension: nil))
            XCTAssertThrowsError(try Data().write(to: folder.appendingPathComponent(name.fileName)))
            let staged = folder.appendingPathComponent("staged")
            try Data(raw.utf8).write(to: staged)
            let path = name.copy(in: folder.path) { try PlatformRegularFiles().moveFile(staged.path, toUnused: $0) }
            XCTAssertEqual(path, folder.appendingPathComponent(expected).path)
            XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(expected), encoding: .utf8), raw)
        }
    }
    #endif
}
