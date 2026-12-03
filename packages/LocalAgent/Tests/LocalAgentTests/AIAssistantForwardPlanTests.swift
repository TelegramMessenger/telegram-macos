import XCTest
import TelegramCore
@testable import LocalAgent

final class AIAssistantForwardPlanTests: LocalAgentTestCase {
    private let quote = AIAssistantRecord.Quote(peer: 42, namespace: 0, id: 7, chat: "News", author: "Bot", text: "Claim")

    func testQuotedOriginalIsForwardedOnceAndCopiesReplyToIt() {
        let records = [
            AIAssistantRecord(id: 1, outgoing: true, text: " Fact-check ", date: 0, quote: quote),
            AIAssistantRecord(id: 2, outgoing: false, text: "**True**, see link", date: 0, replyTo: 1),
            AIAssistantRecord(id: 3, outgoing: true, text: "And this?", date: 0, quote: quote)
        ]
        let steps = AIAssistantForwardPlan.steps(records, parsed: [2: ("True, see link", [MessageTextEntity(range: 0 ..< 4, type: .Bold)])], file: { _ in nil })
        XCTAssertEqual(steps.map(\.content), [
            .original(peer: 42, namespace: 0, id: 7),
            .text("Fact-check", []),
            .text("True, see link", [MessageTextEntity(range: 0 ..< 4, type: .Bold)]),
            .text("And this?", [])
        ])
        XCTAssertEqual(steps.map(\.replyTo), [nil, 0, 1, 0])
        XCTAssertEqual(AIAssistantForwardPlan.referenced(steps), [0, 1])
    }

    func testRepliesOutsideTheSelectionAndCardsAreDropped() {
        let records = [
            AIAssistantRecord(id: 5, outgoing: false, text: "Answer", date: 0, replyTo: 4),
            AIAssistantRecord(id: 6, outgoing: false, text: "", date: 0, widget: AIAssistantRecord.Widget(html: "<b>x</b>", width: 0, height: 0)),
            AIAssistantRecord(id: 7, outgoing: false, text: "oops", date: 0, kind: .error)
        ]
        let steps = AIAssistantForwardPlan.steps(records, file: { _ in nil })
        XCTAssertEqual(steps, [AIAssistantForwardStep(content: .text("Answer", []), replyTo: nil)])
    }

    func testFilesKeepTheirCaptionUnlessItIsTooLong() {
        let url = URL(fileURLWithPath: "/tmp/photo.jpg")
        let long = String(repeating: "a", count: AIAssistantForwardPlan.maxCaption + 1)
        let records = [
            AIAssistantRecord(id: 1, outgoing: true, text: "Look", date: 0),
            AIAssistantRecord(id: 2, outgoing: true, text: long, date: 0, replyTo: 1)
        ]
        let steps = AIAssistantForwardPlan.steps(records, file: { _ in (url, .photo) })
        XCTAssertEqual(steps.map(\.content), [
            .file(url, .photo, caption: "Look", entities: []),
            .file(url, .photo, caption: "", entities: []),
            .text(long, [])
        ])
        XCTAssertEqual(steps.map(\.replyTo), [nil, 0, 0])
    }

    func testLongTextSplitsOnLinesAndKeepsEntitiesInPlace() {
        let line = String(repeating: "b", count: 2999) + "\n"
        let text = line + line + "tail"
        let entity = MessageTextEntity(range: 2998 ..< 3002, type: .Italic)
        let chunks = AIAssistantForwardPlan.chunks(text, [entity])
        XCTAssertEqual(chunks.map(\.0), [line, line + "tail"])
        XCTAssertEqual(chunks[0].1, [MessageTextEntity(range: 2998 ..< 3000, type: .Italic)])
        XCTAssertEqual(chunks[1].1, [MessageTextEntity(range: 0 ..< 2, type: .Italic)])
    }
}
