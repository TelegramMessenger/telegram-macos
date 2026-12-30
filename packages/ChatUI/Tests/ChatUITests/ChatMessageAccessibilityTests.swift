import XCTest
import Foundation
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
@testable import ChatUI

final class ChatMessageAccessibilityTests: ChatEnglishUITestCase {
    private let timestamp = Int32(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 10, day: 10, hour: 10))!.timeIntervalSince1970)

    private var date: String {
        let formatter = DateFormatter()
        formatter.locale = SystemLanguage.formats
        formatter.timeStyle = .short
        return "Oct 10, 2026 at " + formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    private func make(_ kind: ChatMessageAccessibility.Kind, incoming: Bool = true, author: String? = "Bob", group: Bool = false, caption: String? = nil, status: ChatMessageAccessibility.Status = .none, reply: ChatMessageAccessibility.Reply? = nil, forward: ChatMessageAccessibility.Forward? = nil, selected: Bool? = nil) -> ChatMessageAccessibility.Spoken {
        ChatMessageAccessibility(kind: kind, isIncoming: incoming, authorName: author, announceAuthor: group, caption: caption, timestamp: timestamp, status: status, reply: reply, forward: forward, isSelected: selected, pluralRecipients: group).spoken
    }

    func testTextMessageReadsAuthorTextAndDate() {
        let message = make(.text("Hello"))
        XCTAssertEqual(message.label, "Bob")
        XCTAssertEqual(message.value, "Hello\n\(date)")
        XCTAssertNil(message.help)
        XCTAssertEqual(make(.text("Winner: \u{FFFC}")).value, "Winner: Spoiler\n\(date)")
    }

    func testOutgoingStatusAndScheduledDate() {
        XCTAssertEqual(make(.text("Hi"), incoming: false, status: .sent(read: true, played: nil)).value, "Hi\n\(date)\nSeen by recipient")
        let scheduled = ChatMessageAccessibility(kind: .photo, isIncoming: true, authorName: nil, announceAuthor: false, caption: nil,
                                                 timestamp: timestamp, untilOnline: true, status: .none).spoken
        XCTAssertEqual(scheduled.value, "Scheduled until online")
    }

    func testVoiceMessageReadsDurationPlayStateAndHint() {
        let message = make(.voice(duration: 65), incoming: false, status: .sent(read: true, played: false))
        XCTAssertEqual(message.label, "Your voice message")
        XCTAssertEqual(message.value, "Duration: 1 minute, 5 seconds\n\(date)\nSeen by recipient, Not played by recipient")
        XCTAssertEqual(message.help, "Press to play")
    }

    func testPollFileAndPrefixesReachTheDocument() {
        let options = [ChatMessageAccessibility.PollOption(text: "Yes", selected: true, percent: 75), ChatMessageAccessibility.PollOption(text: "No", selected: false, percent: 25)]
        let poll = make(.poll(question: "Lunch?", anonymous: true, options: options, votes: 4, closed: true))
        XCTAssertEqual(poll.label, "Anonymous poll")
        XCTAssertEqual(poll.value.components(separatedBy: "\n").first, "Title: Lunch?. 2 options: Yes, selected, 75%, No, 25%. 4 votes. Final results")
        XCTAssertEqual(make(.file(name: "report.pdf", size: 2_048_000)).value.components(separatedBy: "\n").first, "report.pdf. Size: \(String.prettySized(with: Int64(2_048_000)))")
        let reply = ChatMessageAccessibility.Reply(authorName: "Alice", isIncoming: true, text: "Where?")
        let message = make(.text("Here"), reply: reply, forward: .from("News"))
        XCTAssertEqual(message.label, "Forwarded from: News. Reply to message from: Alice. Bob")
        XCTAssertTrue(message.value.hasSuffix("In reply to message: Where?"))
        XCTAssertEqual(make(.voice(duration: 5), selected: true).value.components(separatedBy: "\n").first, "Selected")
    }
}
