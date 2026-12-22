import Foundation
import XCTest
@testable import PlatformLinux

final class FreedesktopTrashTests: XCTestCase {
    private struct MoveFailure: Error {}

    private func makeTemp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trash-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func infoFields(_ url: URL) throws -> [String: String] {
        let text = try String(contentsOf: url, encoding: .utf8)
        var fields: [String: String] = [:]
        for line in text.split(separator: "\n") {
            if let equals = line.firstIndex(of: "=") {
                fields[String(line[..<equals])] = String(line[line.index(after: equals)...])
            }
        }
        return fields
    }

    func testMoveKeepsOriginalPathDateAndContents() throws {
        let root = try makeTemp()
        let sourceDir = root.appendingPathComponent("Мои файлы", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        let source = sourceDir.appendingPathComponent("Отчёт #1.txt")
        let contents = Data("important text".utf8)
        try contents.write(to: source)
        let oldDate = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: source.path)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let trash = FreedesktopTrash(dataHome: root.appendingPathComponent("home/Trash"), uid: 1000, now: { date })

        let entry = try trash.move(source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(entry.trashedURL.lastPathComponent, "Отчёт #1.txt")
        XCTAssertEqual(entry.trashedURL.deletingLastPathComponent().lastPathComponent, "files")
        XCTAssertEqual(entry.infoURL.deletingLastPathComponent().lastPathComponent, "info")
        XCTAssertEqual(try Data(contentsOf: entry.trashedURL), contents)

        let attributes = try FileManager.default.attributesOfItem(atPath: entry.trashedURL.path)
        let modified = attributes[.modificationDate] as? Date
        XCTAssertEqual(modified?.timeIntervalSince1970 ?? 0, oldDate.timeIntervalSince1970, accuracy: 2)

        let info = try String(contentsOf: entry.infoURL, encoding: .utf8)
        XCTAssertTrue(info.hasPrefix("[Trash Info]\n"))
        let fields = try infoFields(entry.infoURL)
        let expectedPath = entry.originalURL.path
        XCTAssertEqual(fields["Path"]?.removingPercentEncoding, expectedPath)
        XCTAssertFalse(fields["Path"]?.contains(" ") ?? true)
        XCTAssertEqual(fields["DeletionDate"], FreedesktopTrash.deletionDate(date))
        XCTAssertNotNil(fields["DeletionDate"]?.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$"#, options: .regularExpression))
    }

    func testEqualNamesNeverReplaceEachOther() throws {
        let root = try makeTemp()
        let trashRoot = root.appendingPathComponent("home/Trash")
        let trash = FreedesktopTrash(dataHome: trashRoot, uid: 1000)
        let firstDir = root.appendingPathComponent("a", isDirectory: true), secondDir = root.appendingPathComponent("b", isDirectory: true)
        try FileManager.default.createDirectory(at: firstDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondDir, withIntermediateDirectories: true)
        let first = firstDir.appendingPathComponent("note.txt"), second = secondDir.appendingPathComponent("note.txt")
        try Data("first".utf8).write(to: first)
        try Data("second".utf8).write(to: second)

        let firstEntry = try trash.move(first)
        let secondEntry = try trash.move(second)
        XCTAssertNotEqual(firstEntry.trashedURL, secondEntry.trashedURL)
        XCTAssertNotEqual(firstEntry.infoURL, secondEntry.infoURL)
        XCTAssertEqual(try String(contentsOf: firstEntry.trashedURL, encoding: .utf8), "first")
        XCTAssertEqual(try String(contentsOf: secondEntry.trashedURL, encoding: .utf8), "second")
        XCTAssertEqual(try infoFields(firstEntry.infoURL)["Path"]?.removingPercentEncoding, firstEntry.originalURL.path)
        XCTAssertEqual(try infoFields(secondEntry.infoURL)["Path"]?.removingPercentEncoding, secondEntry.originalURL.path)
        XCTAssertEqual(secondEntry.trashedURL.lastPathComponent, "note.1.txt")
    }

    func testFailedMoveLeavesFileAndRemovesInfo() throws {
        let root = try makeTemp()
        let trashRoot = root.appendingPathComponent("home/Trash")
        let source = root.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: source)
        let trash = FreedesktopTrash(dataHome: trashRoot, uid: 1000, move: { _, _ in throw MoveFailure() })

        XCTAssertThrowsError(try trash.move(source)) { error in
            XCTAssertEqual(error as? FreedesktopTrash.TrashError, .moveFailed)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let files = trashRoot.appendingPathComponent("files"), info = trashRoot.appendingPathComponent("info")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: files.path), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: info.path), [])
    }

    func testMissingSourceThrows() throws {
        let root = try makeTemp()
        let trash = FreedesktopTrash(dataHome: root.appendingPathComponent("home/Trash"), uid: 1000)
        XCTAssertThrowsError(try trash.move(root.appendingPathComponent("missing"))) { error in
            XCTAssertEqual(error as? FreedesktopTrash.TrashError, .missingSource)
        }
    }

    func testOtherVolumeUsesPerUserTrashDirectory() throws {
        let root = try makeTemp()
        let volume = root.appendingPathComponent("media/usb", isDirectory: true)
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        let source = volume.appendingPathComponent("Photo.jpg")
        try Data("pixels".utf8).write(to: source)
        let homeTrash = root.appendingPathComponent("home/Trash")
        let trash = FreedesktopTrash(dataHome: homeTrash, uid: 1001, volumeRoot: { url in
            url.path.hasPrefix(volume.path) ? volume : nil
        })

        let entry = try trash.move(source)
        let expectedRoot = volume.appendingPathComponent(".Trash-1001", isDirectory: true)
        XCTAssertEqual(entry.trashedURL, expectedRoot.appendingPathComponent("files/Photo.jpg"))
        XCTAssertEqual(entry.infoURL, expectedRoot.appendingPathComponent("info/Photo.jpg.trashinfo"))
        XCTAssertEqual(try String(contentsOf: entry.trashedURL, encoding: .utf8), "pixels")
        XCTAssertFalse(FileManager.default.fileExists(atPath: homeTrash.path))
        XCTAssertEqual(try infoFields(entry.infoURL)["Path"]?.removingPercentEncoding, entry.originalURL.path)
    }

    func testCandidateNamesKeepExtension() {
        XCTAssertEqual(FreedesktopTrash.candidateName("note.txt", index: 0), "note.txt")
        XCTAssertEqual(FreedesktopTrash.candidateName("note.txt", index: 2), "note.2.txt")
        XCTAssertEqual(FreedesktopTrash.candidateName("README", index: 1), "README.1")
        XCTAssertEqual(FreedesktopTrash.candidateName(".env", index: 1), ".env.1")
    }
}
