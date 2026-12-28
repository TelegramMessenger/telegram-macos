import ChatModeTypes
import SwiftSignalKit
import XCTest

final class PickedFilesTests: XCTestCase {
    private func pick(_ urls: [URL], into folder: URL? = nil) throws -> [URL?] {
        var picked: [PickedFile?]?
        let done = expectation(description: "checked")
        _ = (pickedFiles(urls, temporaryDropRoot: folder) |> deliverOnMainQueue).start(next: { picked = $0 }, completed: { done.fulfill() })
        wait(for: [done], timeout: 10)
        return try XCTUnwrap(picked).map { $0?.isEmpty == false ? $0?.url : nil }
    }

    func testFilesWithOneNameStayApartAndKeepIt() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString), moved = root.appendingPathComponent("T")
        defer { try? manager.removeItem(at: root) }
        func file(_ folder: String, _ bytes: [UInt8]) throws -> URL {
            let folder = root.appendingPathComponent(folder)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(bytes).write(to: folder.appendingPathComponent("image.png"))
            return folder.appendingPathComponent("image.png")
        }
        let dropped = try (1...3).map { try file("T/TemporaryItems/\($0)", [UInt8($0)]) }, own = try file("T/TemporaryItems.backup/T/TemporaryItems/Reports", [4]), empty = try file("Empty", [])
        let originals = [own, own.deletingLastPathComponent()]
        XCTAssertEqual(try pick(originals + dropped), originals + dropped)
        XCTAssertEqual(try pick(originals, into: moved), originals)
        let picked = (try pick([dropped[0]], into: moved) + pick([dropped[1], dropped[2], own], into: moved)).compactMap { $0 }
        XCTAssertEqual(try picked.map { try Data(contentsOf: $0) }, (1...4).map { Data([$0]) })
        XCTAssertEqual(Set(picked.map(\.lastPathComponent)), ["image.png"])
        XCTAssertEqual(picked.last, own)
        XCTAssertEqual(dropped.filter { manager.fileExists(atPath: $0.path) }, [])
        XCTAssertEqual(try pick([dropped[0], root.appendingPathComponent("missing"), empty, own], into: moved), [nil, nil, nil, own])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: moved.path).sorted(), (["TemporaryItems", "TemporaryItems.backup"] + picked.prefix(3).map { $0.deletingLastPathComponent().lastPathComponent }).sorted())
        XCTAssertEqual(Set(refusedFilesTexts([(own, nil), (own, PickedFile(url: own, size: 2, isFolder: false)), (empty, PickedFile(url: empty, size: 0, isFolder: false))])).count, 2)
    }
    func testAFileOnAShareIsTaken() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "//localhost/C$"), "this computer has no administrative share")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), path = "//localhost/" + file.path.replacingOccurrences(of: ":", with: "$")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try pick([URL(fileURLWithPath: path), URL(fileURLWithPath: path + ".gone")]).map { $0?.path }, [path, nil])
    }
}
