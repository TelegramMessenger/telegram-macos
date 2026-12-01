import Foundation
import XCTest
@testable import HarnessCore

final class TelegramActivityTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-activity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private let lines = [
        #"{"action":"send_message","chat":"9869861520","chatKey":"438078-24","date":"2026-11-01T21:14:02Z","detail":"Привет","error":"The user declined this request.","outcome":"declined","source":"agent"}"#,
        #"{"action":"press_control","date":"2026-11-06T00:45:10Z","outcome":"done","source":"agent","agent":7}"#,
        "not json at all",
        #"{"action":"download_file","chat":"12568002889","date":"2026-11-06T02:19:00Z","outcome":"something new","source":"shortcut"}"#,
    ]

    func testTheLogTelegramWritesIsReadNewestFirst() throws {
        let snapshot = TelegramActivityLog.parse(Data(lines.joined(separator: "\n").utf8))
        XCTAssertEqual(snapshot.total, 3)
        XCTAssertEqual(snapshot.entries.map(\.action), ["download_file", "press_control", "send_message"])
        let first = snapshot.entries[2]
        XCTAssertEqual(first.chat, "9869861520")
        XCTAssertEqual(first.detail, "Привет")
        XCTAssertEqual(first.outcome, .declined)
        XCTAssertEqual(first.error, "The user declined this request.")
        XCTAssertEqual(first.date, ISO8601DateFormatter().date(from: "2026-11-01T21:14:02Z"))
        XCTAssertEqual(snapshot.entries[1].agent, 7)
        XCTAssertNil(snapshot.entries[1].chat)
        XCTAssertEqual(snapshot.entries[0].outcome, .failed, "an outcome this build doesn't know is shown as a failure rather than dropped")
        XCTAssertEqual(snapshot.entries[0].source, "shortcut")
    }

    func testOnlyTheNewestAreKeptButAllAreCounted() {
        let many = (0 ..< 30).map { #"{"action":"a\#($0)","date":"2026-11-06T00:00:00Z","outcome":"done","source":"agent"}"# }
        let snapshot = TelegramActivityLog.parse(Data(many.joined(separator: "\n").utf8), limit: 10)
        XCTAssertEqual(snapshot.total, 30)
        XCTAssertEqual(snapshot.entries.count, 10)
        XCTAssertEqual(snapshot.entries.first?.action, "a29")
        XCTAssertEqual(snapshot.entries.last?.action, "a20")
    }

    func testAMissingOrEmptyFileIsAnEmptyLog() throws {
        let root = try folder()
        let url = TelegramActivityLog.url(root: root)
        XCTAssertEqual(url.lastPathComponent, "telegram-actions.log")
        XCTAssertEqual(TelegramActivityLog.read(url), .empty)
        try Data().write(to: url)
        XCTAssertEqual(TelegramActivityLog.read(url), .empty)
        XCTAssertNoThrow(try TelegramActivityLog.clear(root.appendingPathComponent("absent.log")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("absent.log").path))
    }

    func testClearingEmptiesTheFileAndKeepsItPrivate() throws {
        let root = try folder()
        let url = TelegramActivityLog.url(root: root)
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertEqual(TelegramActivityLog.read(url).total, 3)
        let exported = root.appendingPathComponent("export.jsonl")
        try TelegramActivityLog.export(url, to: exported)
        XCTAssertEqual(try Data(contentsOf: exported), try Data(contentsOf: url))
        try TelegramActivityLog.clear(url)
        XCTAssertEqual(TelegramActivityLog.read(url), .empty)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        let handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
        handle.write(Data((lines[1] + "\n").utf8))
        handle.closeFile()
        XCTAssertEqual(TelegramActivityLog.read(url).total, 1, "Telegram's next append lands in the cleared file")
    }

    func testEntriesAreGroupedByDayInOrder() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let snapshot = TelegramActivityLog.parse(Data(lines.joined(separator: "\n").utf8))
        let days = TelegramActivityLog.days(snapshot.entries, calendar: calendar)
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days[0].entries.map(\.action), ["download_file", "press_control"])
        XCTAssertEqual(days[1].entries.map(\.action), ["send_message"])
        XCTAssertGreaterThan(days[0].day, days[1].day)
    }
}
