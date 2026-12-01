import AppKit
import HarnessCore
import XCTest
import TGUIKit
@testable import AgentHarnessApp

@MainActor
final class TelegramActivityPageTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
    }

    private let date = ISO8601DateFormatter().date(from: "2026-11-06T00:45:10Z")!

    func testARowSaysWhatWasDoneWhereByWhomAndHowItEnded() {
        let entry = TelegramActivityEntry(date: date, action: "send_message", chat: "Mom", detail: "On my way", agent: 3, outcome: .declined)
        XCTAssertEqual(TelegramActivityPage.title(entry, titles: ["send_message": "Send a message"]), "Send a message · Mom")
        XCTAssertEqual(TelegramActivityPage.subtitle(entry, agents: [3: "Planner"], time: { _ in "12:45" }), "12:45 · Planner · You declined · \u{201C}On my way\u{201D}")
        let plain = TelegramActivityEntry(date: date, action: "press_control", source: "shortcut")
        XCTAssertEqual(TelegramActivityPage.title(plain, titles: [:]), "press_control")
        XCTAssertEqual(TelegramActivityPage.subtitle(plain, agents: [:], time: { _ in "12:45" }), "12:45 · Assistant · Shortcut")
        XCTAssertEqual(TelegramActivityPage.agentName(TelegramActivityEntry(date: date, action: "x", agent: 9), agents: [:]), "Deleted Agent")
        XCTAssertEqual(TelegramActivityPage.icon(.done).0, "checkmark")
        XCTAssertEqual(TelegramActivityPage.icon(.failed).0, "exclamationmark.triangle.fill")
        XCTAssertNil(TelegramActivityPage.outcomeText(.done))
        XCTAssertEqual(TelegramActivityPage.outcomeText(.blocked), "Blocked")
    }

    private func feed(_ count: Int) throws -> TelegramActivityFeed {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-activity-page-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = TelegramActivityLog.url(root: folder)
        let lines = (0 ..< count).map { #"{"action":"send_message","chat":"c\#($0)","date":"2026-11-06T00:\#(String(format: "%02d", $0 % 60)):00Z","outcome":"done","source":"agent"}"# }
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        let feed = TelegramActivityFeed(url: url)
        feed.reload(force: true)
        let deadline = Date().addingTimeInterval(5)
        while feed.snapshot.total != count, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(feed.snapshot.total, count)
        return feed
    }

    func testTheTabShowsTheNewestFirstAndOffersTheRest() throws {
        let feed = try feed(75)
        let state = TelegramPageState()
        var entries = SettingsEntries()
        TelegramActivityPage.build(&entries, agents: [:], feed, state, {})
        let ids = entries.list.map { "\($0.stableId)" }
        XCTAssertEqual(ids.first, "activityLog")
        XCTAssertEqual(ids.filter { $0.hasPrefix("entry.") }.count, TelegramActivityPage.pageSize)
        XCTAssertTrue(ids.contains("entry.74"))
        XCTAssertFalse(ids.contains("entry.0"))
        XCTAssertTrue(ids.contains("activityMore"))
        XCTAssertEqual(Set(ids).count, ids.count)
        state.showAll = true
        var all = SettingsEntries()
        TelegramActivityPage.build(&all, agents: [:], feed, state, {})
        let allIds = all.list.map { "\($0.stableId)" }
        XCTAssertEqual(allIds.filter { $0.hasPrefix("entry.") }.count, 75)
        XCTAssertTrue(allIds.contains("entry.0"))
        XCTAssertFalse(allIds.contains("activityMore"))
    }

    func testAnEmptyLogShowsOnlyTheSummary() throws {
        let feed = TelegramActivityFeed(url: URL(fileURLWithPath: "/nonexistent/telegram-actions.log"))
        var entries = SettingsEntries()
        TelegramActivityPage.build(&entries, agents: [:], feed, TelegramPageState(), {})
        XCTAssertEqual(entries.list.map { "\($0.stableId)" }, ["activityLog", "activityNote"])
    }

    func testTheFeedOnlyWatchesWhileAsked() {
        let feed = TelegramActivityFeed(url: URL(fileURLWithPath: "/nonexistent/telegram-actions.log"))
        XCTAssertFalse(feed.watching)
        feed.begin()
        feed.begin()
        XCTAssertTrue(feed.watching)
        feed.end()
        XCTAssertFalse(feed.watching)
    }
}
