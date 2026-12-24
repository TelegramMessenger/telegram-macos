import XCTest
@testable import AssistantRules

final class AIAssistantStatusCardTests: XCTestCase {
    private typealias Card = AIAssistantStatusWidget.Card
    private typealias State = AIAssistantStatusWidget.State

    private let prefix = "The agent couldn't take this message"

    private func object(_ state: State, after: Int32? = nil, detail: String? = nil) -> [String: Any] {
        Card(state: state, after: after, detail: detail).object(title: "Title", kicker: "Kicker", text: "Text", waitingTitle: "Waiting")
    }

    func testTheStagesOfACard() {
        let stages: [State: AIAssistantStatusWidget.Stage] = [.offline: .offline, .opening: .offline, .retrying: .offline, .queued: .queued, .checking: .queued,
                                            .replaying: .queued, .answered: .settled, .superseded: .settled]
        XCTAssertEqual(stages.count, State.allCases.count)
        for state in State.allCases { XCTAssertEqual(state.stage, stages[state], state.rawValue) }
    }

    func testACardIsReadBackFromItsData() throws {
        for state in State.allCases {
            let data = try JSONSerialization.data(withJSONObject: object(state, after: 42, detail: "The model is busy"))
            let card = try XCTUnwrap(Card(data: String(decoding: data, as: UTF8.self)))
            XCTAssertEqual(card.state, state)
            XCTAssertEqual(card.after, 42)
            XCTAssertEqual(card.detail, state.stage == .queued ? "The model is busy" : nil)
        }
    }

    func testDamagedDataIsNotACard() {
        for data in ["", "{", "[]", "{}", "{\"state\":\"unknown\"}", "{\"state\":1}", "\"offline\""] {
            XCTAssertNil(Card(data: data), data)
        }
        let card = Card(data: "{\"state\":\"offline\",\"after\":\"42\",\"detail\":7}")
        XCTAssertEqual(card?.state, .offline)
        XCTAssertNil(card?.after)
        XCTAssertNil(card?.detail)
    }

    func testTheReasonReplacesTheTextOnlyWhileTheMessageWaits() {
        let plain = object(.queued)
        XCTAssertEqual(plain["title"] as? String, "Title")
        XCTAssertEqual(plain["text"] as? String, "Text")
        XCTAssertEqual(plain["kicker"] as? String, "Kicker")
        XCTAssertNil(plain["detail"])
        XCTAssertNil(plain["after"])
        let queued = object(.queued, after: 3, detail: "Busy")
        XCTAssertEqual(queued["title"] as? String, "Waiting")
        XCTAssertEqual(queued["text"] as? String, "Busy")
        XCTAssertEqual(queued["kicker"] as? String, "Kicker")
        XCTAssertEqual(queued["after"] as? Int, 3)
        let checking = object(.checking, detail: "Busy")
        XCTAssertEqual(checking["title"] as? String, "Title")
        XCTAssertEqual(checking["text"] as? String, "Text")
        XCTAssertEqual(checking["detail"] as? String, "Busy")
        XCTAssertNil(object(.offline, detail: "Busy")["detail"])
    }

    func testTheReasonInTheReplyOfDictator() {
        func detail(_ text: String) -> String? { AIAssistantStatusWidget.queuedDetail(text, prefix: prefix) }
        XCTAssertEqual(detail("\(prefix): the model is busy"), "the model is busy")
        XCTAssertEqual(detail("  \n\(prefix):  a: b \n"), "a: b")
        XCTAssertNil(detail(prefix))
        XCTAssertNil(detail("\(prefix): \n"))
        XCTAssertNil(detail("\(prefix) the model is busy"))
        XCTAssertNil(detail(String(repeating: "x", count: prefix.count) + ": the model is busy"))
    }
}
