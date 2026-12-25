import XCTest
@testable import AssistantRules

final class AIAssistantConfirmCardTests: XCTestCase {
    private typealias Confirm = AIAssistantConfirmWidget

    private func data(_ state: Confirm.State = .pending, title: String = "Agent request", text: String = "Open the chat?", action: String = "Allow", expires: Int32? = 1_900_000_000) -> String {
        Confirm.data(title: title, text: text, action: action, state: state, expires: expires, always: "Always allow", once: "Only once", reset: "Rules were reset")
    }

    private func object(_ data: String?) -> [String: Any] {
        data.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] } ?? [:]
    }

    func testOnlyAWaitingCardOffersMoreThanItsText() {
        let waiting = object(data())
        XCTAssertEqual(waiting["title"] as? String, "Agent request")
        XCTAssertEqual(waiting["text"] as? String, "Open the chat?")
        XCTAssertEqual(waiting["action"] as? String, "Allow")
        XCTAssertEqual(waiting["expires"] as? Int, 1_900_000_000)
        XCTAssertEqual(waiting["always"] as? String, "Always allow")
        XCTAssertEqual(waiting["once"] as? String, "Only once")
        XCTAssertEqual(waiting["reset"] as? String, "Rules were reset")
        for state in Confirm.State.allCases {
            XCTAssertEqual(Confirm.state(data(state)), state)
            if state != .pending { XCTAssertEqual(Set(object(data(state)).keys), ["title", "text", "action", "state"]) }
        }
        let plain = Confirm.data(title: "T", text: "", action: "A", state: .pending, expires: nil, always: nil, once: nil, reset: nil)
        XCTAssertEqual(Set(object(plain).keys), ["title", "text", "action", "state"])
    }

    func testTheTitleAndTheButtonAreShort() {
        let long = object(data(title: String(repeating: "t", count: 81), action: String(repeating: "a", count: 25)))
        XCTAssertEqual(long["title"] as? String, String(repeating: "t", count: 80))
        XCTAssertEqual(long["action"] as? String, String(repeating: "a", count: 24))
    }

    func testALongRequestIsStillShown() throws {
        for text in ["请把这条消息发给所有人。", "この文を全員に送ります。", "यह संदेश सबको भेजें। ", "🎉🎂🥳"] {
            let whole = String(repeating: text, count: 400)
            let card = data(text: whole)
            let shown = try XCTUnwrap(object(card)["text"] as? String)
            XCTAssertLessThanOrEqual(card.utf8.count, 1000, text)
            XCTAssertTrue(shown.hasSuffix("…"), text)
            XCTAssertTrue(whole.hasPrefix(shown.dropLast()), text)
            XCTAssertGreaterThan(shown.utf8.count, 600, text)
        }
    }

    func testAnUnansweredCardExpires() {
        let expired = Confirm.expired(data())
        XCTAssertEqual(Confirm.state(expired), .expired)
        XCTAssertEqual(expired, "{\"action\":\"Allow\",\"always\":\"Always allow\",\"once\":\"Only once\",\"reset\":\"Rules were reset\",\"state\":\"expired\",\"text\":\"Open the chat?\",\"title\":\"Agent request\"}")
        for text in ["", "{", "[]", "{\"state\":\"approved\",\"expires\":5}", data(.approved), data(.declined), data(.expired)] { XCTAssertEqual(Confirm.expired(text), text) }
        XCTAssertNil(Confirm.expired(nil))
    }

    func testOnlyAWaitingCardCountsDown() {
        XCTAssertEqual(Confirm.deadline(object(data())), 1_900_000_000)
        XCTAssertNil(Confirm.deadline(object(data(expires: nil))))
        XCTAssertNil(Confirm.deadline(["state": "approved", "expires": 5]))
        XCTAssertNil(Confirm.deadline(["state": "pending", "expires": "5"]))
        XCTAssertNil(Confirm.deadline([:]))
    }

    func testDamagedDataHasNoState() {
        for data in [nil, "", "{", "[]", "{\"state\":\"pending\"}", "{\"action\":\"A\"}", "{\"action\":\"A\",\"state\":\"later\"}", "{\"action\":\"A\",\"state\":1}"] {
            XCTAssertNil(Confirm.state(data), data ?? "nil")
        }
    }

    func testWhatAnAnswerMeans() {
        XCTAssertEqual(Confirm.answer("confirm:yes"), true)
        XCTAssertEqual(Confirm.answer("confirm:always"), true)
        XCTAssertEqual(Confirm.answer("confirm:no"), false)
        for data in [Confirm.dictatorRequest, "confirm:", "confirm:YES", "confirm:yes ", "yes", "always", "xconfirm:yes", "command:yes", ""] { XCTAssertNil(Confirm.answer(data), data) }
        XCTAssertEqual(Confirm.alwaysRequest, "confirm:always")
        XCTAssertEqual(Confirm.dictatorRequest, "confirm:dictator")
        XCTAssertTrue(Confirm.isAlways("confirm:always"))
        for data in ["confirm:yes", "always", ""] { XCTAssertFalse(Confirm.isAlways(data), data) }
    }
}
