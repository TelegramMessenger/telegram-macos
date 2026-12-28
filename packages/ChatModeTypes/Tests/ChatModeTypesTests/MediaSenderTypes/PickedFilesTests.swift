import ChatModeTypes
import XCTest

final class PickedFilesTests: XCTestCase {
    func testFilesWithOneNameStayApartAndKeepIt() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString), moved = root.appendingPathComponent("moved")
        try manager.createDirectory(at: moved, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        func file(_ folder: String, _ bytes: [UInt8]) throws -> URL {
            let folder = root.appendingPathComponent(folder)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(bytes).write(to: folder.appendingPathComponent("image.png"))
            return folder.appendingPathComponent("image.png")
        }
        let dropped = try (1...3).map { try file("T/TemporaryItems/\($0)", [UInt8($0)]) }, own = try file("Documents", [4]), empty = try file("Empty", [])
        let picked = pickedFiles([dropped[0]], movedInto: moved) + pickedFiles([dropped[1], dropped[2], own], movedInto: moved)
        XCTAssertEqual(try picked.map { try Data(contentsOf: $0) }, (1...4).map { Data([$0]) })
        XCTAssertEqual(Set(picked.map(\.lastPathComponent)), ["image.png"])
        XCTAssertEqual(picked.last, own)
        XCTAssertEqual(dropped.filter { manager.fileExists(atPath: $0.path) }, [])
        XCTAssertEqual(pickedFiles([dropped[0], root.appendingPathComponent("missing"), empty, own], movedInto: moved), [own])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: moved.path).count, 3)
    }
    func testAFileOnAShareIsTaken() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "//localhost/C$"), "this computer has no administrative share")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), path = "//localhost/" + file.path.replacingOccurrences(of: ":", with: "$")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(readableFiles([URL(fileURLWithPath: path), URL(fileURLWithPath: path + ".gone")]) { _ in }.map(\.path), [path])
    }
}
