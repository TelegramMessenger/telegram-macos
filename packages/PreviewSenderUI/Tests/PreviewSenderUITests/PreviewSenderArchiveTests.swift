import Foundation
import XCTest
@testable import PreviewSenderUI

final class PreviewSenderArchiveTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func file(_ path: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func contents(_ path: String) throws -> [String: String] {
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) })
    }

    func testDuplicateNamesKeepBothContentsAndSkipOccupiedSuffixes() throws {
        let files = try [
            file("January/report.txt", "100"), file("January/report (1).txt", "150"),
            file("February/report.txt", "200"), file("January/notes", "A"), file("February/notes", "B")
        ]
        let archive = try preparePreviewArchive(files: files, previous: nil, in: root)
        XCTAssertEqual(try contents(archive.path), [
            "report.txt": "100", "report (1).txt": "150", "report (2).txt": "200", "notes": "A", "notes (1)": "B"
        ])
    }

    func testOnlyUnchangedSelectionReusesArchive() throws {
        let a = try file("A.txt", "A")
        let b = try file("B.txt", "B")
        let c = try file("C.txt", "C")
        let initial = try preparePreviewArchive(files: [a, b], previous: nil, in: root)
        let unchanged = try preparePreviewArchive(files: [a, b], previous: initial, in: root)
        XCTAssertEqual(unchanged.path, initial.path)
        let added = try preparePreviewArchive(files: [a, b, c], previous: initial, in: root)
        XCTAssertNotEqual(added.path, initial.path)
        XCTAssertEqual(try contents(initial.path), ["A.txt": "A", "B.txt": "B"])
        XCTAssertEqual(try contents(added.path), ["A.txt": "A", "B.txt": "B", "C.txt": "C"])
        let removed = try preparePreviewArchive(files: [b, c], previous: added, in: root)
        XCTAssertNotEqual(removed.path, added.path)
        XCTAssertEqual(try contents(removed.path), ["B.txt": "B", "C.txt": "C"])
    }

    func testCopyFailureDiscardsPartialDirectory() throws {
        let a = try file("A.txt", "A")
        let missing = root.appendingPathComponent("missing.txt")
        XCTAssertThrowsError(try preparePreviewArchive(files: [a, missing], previous: nil, in: root))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["A.txt"])
    }
}
