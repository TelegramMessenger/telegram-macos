import XCTest
import AppKit
import ChatModeTypes
@testable import ChatUI

final class ChatActivityOneLineTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func activity(_ state: ChatCustomActivity.State, headline: String, title: String? = nil, start: Int32 = 1000, end: Int32? = 1023, total: Int = 1, compaction: ChatCustomActivity.Compaction? = nil) -> ChatCustomActivity {
        return ChatCustomActivity(state: state, headline: headline, title: title, start: start, end: end, total: total, steps: [], canStop: state == .running, canRetry: state != .running, hasDetails: true, compaction: compaction)
    }

    func testRunningAndSettledCardsAreOneLine() {
        for state in [ChatCustomActivity.State.running, .done, .failed, .stopped] {
            XCTAssertTrue(ChatActivityRowItem.isOneLine(activity(state, headline: "Done")))
        }
        XCTAssertFalse(ChatActivityRowItem.isOneLine(activity(.done, headline: "Summarized", compaction: ChatCustomActivity.Compaction(count: 12, summary: "Summary", error: nil))))
        XCTAssertFalse(ChatActivityRowItem.isOneLine(activity(.running, headline: "Summarizing", end: nil, compaction: ChatCustomActivity.Compaction(count: 12, summary: "", error: nil))))
    }

    func testRunningAndFinishedCardsShareOneHeight() {
        let headline = ChatActivityRowItem.lineHeight(.medium(.text))
        let subtitle = ChatActivityRowItem.lineHeight(.normal(.short))
        let running = ChatActivityRowItem.headerHeight(oneLine: ChatActivityRowItem.isOneLine(activity(.running, headline: "Writing file…", end: nil)), headline: headline, subtitle: subtitle)
        for state in [ChatCustomActivity.State.done, .failed, .stopped] {
            let settled = ChatActivityRowItem.headerHeight(oneLine: ChatActivityRowItem.isOneLine(activity(state, headline: "Done")), headline: headline, subtitle: subtitle)
            XCTAssertEqual(running, settled, "running to finished never resizes the row")
        }
        XCTAssertEqual(running, ChatActivityRowItem.minimumHeaderHeight)
        XCTAssertGreaterThanOrEqual(running, headline + ChatActivityRowItem.textPadding * 2)
        XCTAssertGreaterThanOrEqual(running, ChatActivityRowItem.buttonSize + 2, "the buttons stay inside the header")
        XCTAssertEqual(ChatActivityRowItem.headerHeight(oneLine: true, headline: 16, subtitle: 15), 24)
        XCTAssertEqual(ChatActivityRowItem.headerHeight(oneLine: false, headline: 16, subtitle: 15), 33)
    }

    func testOneLineStatsFollowTheHeadline() {
        XCTAssertEqual(ChatActivityRowItem.subtitle(activity(.running, headline: "Writing file…", end: nil, total: 10), now: 1053), "· 53s · 10 steps")
        XCTAssertEqual(ChatActivityRowItem.subtitle(activity(.done, headline: "Done"), now: 2000), "· took 23s · 1 step")
        XCTAssertEqual(ChatActivityRowItem.subtitle(activity(.failed, headline: "Didn\u{2019}t finish", end: 1080, total: 3), now: 2000), "· after 1:20 · 3 steps")
        XCTAssertEqual(ChatActivityRowItem.subtitle(activity(.stopped, headline: "Stopped", end: 1012, total: 0), now: 2000), "· after 12s")
        XCTAssertEqual(ChatActivityRowItem.subtitle(activity(.stopped, headline: "Stopped", start: 0, end: 0, total: 0), now: 2000), "", "a stop converted from an old chat has no duration to show")
        XCTAssertEqual(ChatActivityRowItem.spokenSummary(activity(.stopped, headline: "Stopped", start: 0, end: 0, total: 0), now: 2000), "Stopped")
        XCTAssertEqual(ChatActivityRowItem.subtitle(activity(.done, headline: "Done", title: "Doom widget", total: 2), now: 2000), "· took 23s · 2 steps", "the task title moves to the tooltip and the expanded steps")
    }

    func testSettlingOnlyRollsInTook() {
        let running = ChatActivityRowItem.subtitle(activity(.running, headline: "Writing file…", end: nil), now: 1023)
        let settled = ChatActivityRowItem.subtitle(activity(.done, headline: "Done"), now: 2000)
        XCTAssertEqual(running, "· 23s · 1 step")
        XCTAssertTrue(running.hasPrefix("· "))
        XCTAssertEqual(settled, "· took " + running.dropFirst(2), "the rolling counter keeps the stats and only rolls took in")
    }

    func testSpokenSummary() {
        XCTAssertEqual(ChatActivityRowItem.spokenSummary(activity(.done, headline: "Done"), now: 2000), "Done, took 23 seconds, 1 step")
        XCTAssertEqual(ChatActivityRowItem.spokenSummary(activity(.failed, headline: "Didn\u{2019}t finish", end: 1065, total: 4), now: 2000), "Didn\u{2019}t finish, after 1 minute 5 seconds, 4 steps")
        XCTAssertEqual(ChatActivityRowItem.spokenSummary(activity(.running, headline: "Writing file…", title: "Doom widget", end: nil, total: 10), now: 1053), "Working, Writing file, Doom widget, 53 seconds, 10 steps")
        XCTAssertEqual(ChatActivityRowItem.spokenSummary(activity(.running, headline: "Doom widget…", title: "Doom widget", end: nil, total: 10), now: 1053), "Working, Doom widget, 53 seconds, 10 steps")
        XCTAssertEqual(ChatActivityRowItem.spokenDuration(120), "2 minutes")
        XCTAssertEqual(ChatActivityRowItem.spokenDuration(1), "1 second")
    }
}
