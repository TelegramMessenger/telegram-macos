import ClientDownloads
import XCTest

final class DownloadFolderTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func text(_ url: URL) throws -> String { try String(decoding: Data(contentsOf: url), as: UTF8.self) }

    private var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted() }

    func testFilesAreKeptUnderFreeNamesInAFolderThatIsMadeOnDemand() throws {
        let folder = DownloadFolder(root.appendingPathComponent("new/downloads")), name = DownloadName("notes.txt")
        let first = try folder.keep(file("a", "one").path, as: name), second = try folder.keep(file("b", "two").path, as: name)
        XCTAssertEqual([first, second].map(\.lastPathComponent), ["notes.txt", "notes (1).txt"])
        XCTAssertEqual(try [first, second].map(text), ["one", "two"])
    }

    func testTheSameFileIsNotKeptTwice() throws {
        let folder = DownloadFolder(root.appendingPathComponent("downloads")), name = DownloadName("notes.txt"), source = try file("a", "one")
        XCTAssertEqual(try folder.keep(source.path, as: name), try folder.keep(source.path, as: name))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.url.path), ["notes.txt"])
    }

    func testMissingFilesAndUnusableFoldersFail() throws {
        let source = try file("a", "one"), missing = root.appendingPathComponent("gone").path
        XCTAssertThrowsError(try DownloadFolder(root).keep(missing, as: DownloadName("b")))
        XCTAssertThrowsError(try DownloadFolder.write(missing, to: root.appendingPathComponent("b"), replacing: true))
        XCTAssertThrowsError(try DownloadFolder(source).keep(source.path, as: DownloadName("b")))
        XCTAssertThrowsError(try DownloadFolder.write(source.path, to: root.appendingPathComponent("none/b"), replacing: false))
        XCTAssertThrowsError(try DownloadFolder.write(source.path, to: root, replacing: true))
        XCTAssertEqual(names, ["a"])
    }

    func testSavingOverAFileReplacesItOnlyWhenTheCopySucceeds() throws {
        let source = try file("a", "new"), target = try file("b", "a longer old text")
        XCTAssertThrowsError(try DownloadFolder.write(root.appendingPathComponent("gone").path, to: target, replacing: true))
        XCTAssertEqual(try text(target), "a longer old text")
        XCTAssertThrowsError(try DownloadFolder.write(source.path, to: target, replacing: false))
        XCTAssertEqual(try text(target), "a longer old text")
        try DownloadFolder.write(source.path, to: target, replacing: true)
        XCTAssertEqual(try text(target), "new")
        XCTAssertEqual(names, ["a", "b"])
    }

    #if !os(Windows)
    func testReplacingKeepsTheLinkAndThePermissionsOfTheOldFile() throws {
        let source = try file("a", "new"), target = try file("b", "old"), link = root.appendingPathComponent("link")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        try DownloadFolder.write(source.path, to: link, replacing: true)
        XCTAssertEqual(try text(target), "new")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int, 0o644)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
    }
    #endif
}
