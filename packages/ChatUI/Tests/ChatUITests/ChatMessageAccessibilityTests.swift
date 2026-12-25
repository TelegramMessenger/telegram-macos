import XCTest
import Foundation
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
@testable import ChatUI

final class ChatMessageAccessibilityTests: XCTestCase {
    private let timestamp: Int32 = 1_791_626_400

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        applyMacEnglishStrings()
    }

    private var date: String {
        let formatter = DateFormatter()
        formatter.locale = SystemLanguage.formats
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    /// The spoken length of 65 seconds in the machine's region, as the document writes it: with the system's formatter on the Mac, with Foundation's duration style where that does not exist.
    private var minuteAndFiveSeconds: String {
        #if canImport(AppKit)
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = SystemLanguage.formats
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.allowedUnits = [.minute, .second]
        formatter.unitsStyle = .full
        return formatter.string(from: 65) ?? ""
        #else
        return Duration.seconds(65).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(SystemLanguage.formats))
        #endif
    }

    private func make(_ kind: ChatMessageAccessibility.Kind, incoming: Bool = true, author: String? = "Bob", group: Bool = false, caption: String? = nil, status: ChatMessageAccessibility.Status = .none, reply: ChatMessageAccessibility.Reply? = nil, forward: ChatMessageAccessibility.Forward? = nil, selected: Bool? = nil) -> ChatMessageAccessibility.Spoken {
        ChatMessageAccessibility(kind: kind, isIncoming: incoming, authorName: author, announceAuthor: group, caption: caption, timestamp: timestamp, status: status, reply: reply, forward: forward, isSelected: selected, pluralRecipients: group).spoken
    }

    func testTextMessageReadsAuthorTextAndDate() {
        let message = make(.text("Hello"))
        XCTAssertEqual(message.label, "Bob")
        XCTAssertEqual(message.value, "Hello\n\(date)")
        XCTAssertNil(message.help)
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
        XCTAssertEqual(message.value, "Duration: \(minuteAndFiveSeconds)\n\(date)\nSeen by recipient, Not played by recipient")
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
