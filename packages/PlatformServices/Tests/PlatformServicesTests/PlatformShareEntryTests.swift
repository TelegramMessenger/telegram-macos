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
        for text in ["theirs", "/usr/bin/other --share", "/usr/bin/Telegram --share"] {
            try Data(text.utf8).write(to: entry)
            let programs = [root.appendingPathComponent("Telegram"), root.appendingPathComponent("new/Telegram"), root.appendingPathComponent("moved"), root]
            XCTAssertEqual(programs.map(write), [false, false, false, false])
            XCTAssertEqual(try String(contentsOf: entry, encoding: .utf8), text)
            try FileManager.default.removeItem(at: entry)
            XCTAssertFalse(write(for: root), "the choice is made once")
            try FileManager.default.removeItem(at: marker)
        }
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
