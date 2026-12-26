import Foundation
import PlatformServices
import XCTest

final class PlatformShareEntryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("share-entry-" + UUID().uuidString)
    private var entry: URL { root.appendingPathComponent("entry") }
    private var marker: URL { root.appendingPathComponent("written") }

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func write(for program: URL) -> Bool {
        PlatformShareEntry.write(to: entry.path, for: program.path, marker: marker.path, encoding: .utf8) { Data("\(program.lastPathComponent) --share".utf8) }
    }

    func testItIsWrittenOnceAndStaysGoneWhenAPersonRemovesIt() throws {
        XCTAssertTrue(write(for: root.appendingPathComponent("moved")))
        try FileManager.default.removeItem(at: entry)
        XCTAssertFalse(write(for: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: entry.path))
    }

    func testAnEntryOfThatNameThatSomebodyElseMadeIsLeftAlone() throws {
        try Data("theirs".utf8).write(to: entry)
        XCTAssertFalse(write(for: root.appendingPathComponent("moved")))
        XCTAssertFalse(write(for: root))
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), "theirs")
        try FileManager.default.removeItem(at: entry)
        XCTAssertFalse(write(for: root), "the choice is made once")
    }

    func testItIsWrittenAgainWhenItsProgramIsGoneAndNotForASecondCopy() throws {
        let first = root.appendingPathComponent("first"), second = root.appendingPathComponent("second")
        try [first, second].forEach { try Data().write(to: $0) }
        try Data("removed --share".utf8).write(to: entry)
        XCTAssertEqual([first, second, first].map(write), [true, false, false])
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), "first --share")
        try FileManager.default.removeItem(at: first)
        XCTAssertEqual([second, second].map(write), [true, false])
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), "second --share")
    }
}
