import Foundation
import PlatformServices
import XCTest

final class PlatformShareEntryTests: FolderTestCase {
    private var entry: URL { root.appendingPathComponent("entry") }
    private var marker: URL { root.appendingPathComponent("written") }

    private func write(for program: URL) -> Bool {
        PlatformShareEntry.write(to: entry.path, for: program.path, marker: marker.path, encoding: .utf8) { Data("\(program.path) --share".utf8) }
    }

    func testItIsWrittenOnceAndStaysGoneWhenAPersonRemovesIt() throws {
        XCTAssertTrue(write(for: root.appendingPathComponent("moved")))
        try FileManager.default.removeItem(at: entry)
        XCTAssertFalse(write(for: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: entry.path))
    }

    func testAnEntryOfThatNameThatSomebodyElseMadeIsLeftAlone() throws {
        try Data("/usr/bin/other --share".utf8).write(to: entry)
        XCTAssertFalse(write(for: root.appendingPathComponent("moved")))
        XCTAssertFalse(write(for: root))
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), "/usr/bin/other --share")
        try FileManager.default.removeItem(at: entry)
        XCTAssertFalse(write(for: root), "the choice is made once")
    }

    func testAnEntryForAnotherProgramWithTheSameNameIsLeftAlone() throws {
        try Data("/usr/bin/Telegram --share".utf8).write(to: entry)
        XCTAssertFalse(write(for: root.appendingPathComponent("Telegram")))
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), "/usr/bin/Telegram --share")
    }

    func testForeignSameBasenameAfterRelocationIsLeftAlone() throws {
        let old = root.appendingPathComponent("old/Telegram")
        let current = root.appendingPathComponent("new/Telegram")
        try Data(old.path.utf8).write(to: marker)
        try Data("/usr/bin/Telegram --share".utf8).write(to: entry)
        XCTAssertFalse(write(for: current))
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), "/usr/bin/Telegram --share")
    }

    func testItIsWrittenAgainWhenItsProgramIsGoneAndNotForASecondCopy() throws {
        let first = root.appendingPathComponent("first"), second = root.appendingPathComponent("second")
        try [first, second].forEach { try Data().write(to: $0) }
        try Data("\(first.path) --share".utf8).write(to: entry)
        XCTAssertEqual([first, second, first].map(write), [true, false, false])
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), "\(first.path) --share")
        try FileManager.default.removeItem(at: first)
        XCTAssertEqual([second, second].map(write), [true, false])
        XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), "\(second.path) --share")
    }
}
