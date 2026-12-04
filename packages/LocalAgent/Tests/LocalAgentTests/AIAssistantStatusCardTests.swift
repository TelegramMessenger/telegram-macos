import XCTest
@testable import LocalAgent

final class AIAssistantStatusCardTests: LocalAgentTestCase {
    private func card(_ id: Int32) -> AIAssistantRecord {
        return AIAssistantRecord(id: id, outgoing: false, text: "", date: 0, widget: AIAssistantRecord.Widget(html: "card", width: 0, height: 0, data: nil))
    }

    private func settle(_ records: [AIAssistantRecord], _ kinds: [Int32: AIAssistantStatusCard]) -> [Int32: AIAssistantStatusCardSettlement] {
        return AIAssistantHistory.settledStatusCards(records, card: { kinds[$0.id] })
    }

    func testAQueuedCardSettlesWhenTheAnswerArrives() {
        let records = [
            AIAssistantRecord(id: 1, outgoing: true, text: "Hi", date: 0),
            card(2),
            AIAssistantRecord(id: 3, outgoing: false, text: "Hello!", date: 0),
        ]
        XCTAssertEqual(settle(records, [2: .queued]), [2: .answered])
    }

    func testAQueuedCardWaitsThroughErrorsThinkingRowsAndNewQuestions() {
        let records = [
            AIAssistantRecord(id: 1, outgoing: true, text: "Hi", date: 0),
            card(2),
            AIAssistantRecord(id: 3, outgoing: true, text: "Are you there?", date: 0),
            AIAssistantRecord(id: 4, outgoing: false, text: "", date: 0),
            AIAssistantRecord(id: 5, outgoing: false, text: "Dictator isn't running", date: 0, kind: .error),
        ]
        XCTAssertEqual(settle(records, [2: .queued]), [:])
    }

    func testAnOfflineCardIsSupersededByTheNextQuestionOnly() {
        let records = [
            AIAssistantRecord(id: 1, outgoing: true, text: "Hi", date: 0),
            card(2),
            AIAssistantRecord(id: 3, outgoing: false, text: "A delivered note", date: 0),
        ]
        XCTAssertEqual(settle(records, [2: .offline]), [:])
        let asked = records + [AIAssistantRecord(id: 4, outgoing: true, text: "Again", date: 0)]
        XCTAssertEqual(settle(asked, [2: .offline]), [2: .superseded])
    }

    func testCardsDoNotSettleEachOther() {
        let records = [
            AIAssistantRecord(id: 1, outgoing: true, text: "Hi", date: 0),
            card(2),
            card(3),
            card(4),
        ]
        XCTAssertEqual(settle(records, [2: .queued, 3: .offline, 4: .settled]), [:])
        let answered = records + [AIAssistantRecord(id: 5, outgoing: false, text: "", date: 0, widget: AIAssistantRecord.Widget(html: "chart", width: 0, height: 0, data: nil))]
        XCTAssertEqual(settle(answered, [2: .queued, 3: .offline, 4: .settled]), [2: .answered])
    }
}
