import XCTest
import ChatModeTypes
import LocalAgent
import LoomCore
@testable import AIAssistantUI

final class AIAssistantAlwaysAllowCardTests: XCTestCase {
    private func object(_ data: String) -> [String: Any] {
        return (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] ?? [:]
    }

    private func card(_ confirmation: LocalAgentConfirmation, state: AIAssistantConfirmWidget.State = .pending) throws -> ChatAssistantCard {
        let data = AIAssistantConfirmWidget.data(confirmation, state: state)
        return try XCTUnwrap(AIAssistantBuiltInCard.make(.confirm, json: data, data: XCTUnwrap(LoomJSON.decodeUTF8(Data(data.utf8), maxBytes: 65_536, maxNodes: 1_024))))
    }

    private func offered() -> LocalAgentConfirmation {
        var confirmation = LocalAgentConfirmation(title: "Agent request", text: "The agent wants to read messages in “Work Team”.", actionTitle: "Allow")
        confirmation.always = LocalAgentAlwaysOffer(scope: .rule(LocalAgentAlwaysRule(action: "read_messages", chat: "-100", title: "Work Team")), label: "Always allow this in Work Team")
        return confirmation
    }

    func testAnOfferedCardShowsAlwaysAllowNextToAllowAndCancel() throws {
        let shown = try card(offered())
        XCTAssertEqual(shown.buttons.map(\.request), ["confirm:no", "confirm:yes", "confirm:always"])
        XCTAssertEqual(shown.buttons.last?.title, "Always allow this in Work Team")
        XCTAssertEqual(AIAssistantConfirmWidget.answer("confirm:always"), true)
        XCTAssertTrue(AIAssistantConfirmWidget.isAlways("confirm:always"))
        XCTAssertFalse(AIAssistantConfirmWidget.isAlways("confirm:yes"))
        XCTAssertTrue(try card(offered(), state: .approved).buttons.isEmpty)
    }

    func testAnExceptionShowsTheReasonAndNoAlwaysButton() throws {
        for reason in [LocalAgentOneTime.outsideContent, .lockdown, .money, .agentAsks] {
            var confirmation = LocalAgentConfirmation(title: "Send as you?", text: "hi", actionTitle: "Send")
            confirmation.oneTime = reason
            let shown = try card(confirmation)
            XCTAssertEqual(shown.buttons.map(\.request), ["confirm:no", "confirm:yes"], "\(reason)")
            XCTAssertTrue(shown.body.hasSuffix(reason.text), "\(reason)")
        }
    }

    func testADraftCardOffersAlwaysOrTellsWhyNot() throws {
        let draft = AIAssistantRecord.Draft(chat: "Mom", action: "Send", state: .pending, peer: 1)
        var send = LocalAgentConfirmation(title: "Send as you?", text: "hi", actionTitle: "Send")
        send.always = LocalAgentAlwaysOffer(scope: .rule(LocalAgentAlwaysRule(action: "send_message", chat: "1", title: "Mom")), label: "Always allow sending to Mom")
        let offered = AIAssistantConfirmWidget.card(for: draft, sending: false, always: LocalAgentAlwaysStored.of(send))
        XCTAssertEqual(offered.buttons.map(\.request), ["confirm:no", "confirm:yes", AIAssistantConfirmWidget.alwaysRequest])
        XCTAssertEqual(offered.buttons.last?.title, "Always allow sending to Mom")
        send.always = nil
        send.oneTime = .outsideContent
        let once = AIAssistantConfirmWidget.card(for: draft, sending: false, always: LocalAgentAlwaysStored.of(send))
        XCTAssertEqual(once.buttons.count, 2)
        XCTAssertEqual(once.body, LocalAgentOneTime.outsideContent.text)
        var sent = draft
        sent.state = .sent
        XCTAssertTrue(AIAssistantConfirmWidget.card(for: sent, sending: false, always: LocalAgentAlwaysStored.of(send)).body.isEmpty)
    }

    func testAResetCausedQuestionExplainsItAndOpensDictator() throws {
        var confirmation = offered()
        let reset = LocalAgentPermissionsReset(at: 1_796_300_000, reason: .sealLost)
        confirmation.reset = reset
        let shown = try card(confirmation)
        XCTAssertEqual(shown.buttons.map(\.request), ["confirm:no", "confirm:yes", "confirm:always", AIAssistantConfirmWidget.dictatorRequest])
        XCTAssertTrue(shown.body.hasSuffix(reset.text))
        XCTAssertNil(AIAssistantConfirmWidget.answer(AIAssistantConfirmWidget.dictatorRequest), "opening Dictator answers nothing")
        XCTAssertFalse(try card(offered()).buttons.contains { $0.request == AIAssistantConfirmWidget.dictatorRequest })
        XCTAssertTrue(try card(confirmation, state: .approved).buttons.isEmpty)
        let draft = AIAssistantRecord.Draft(chat: "Mom", action: "Send", state: .pending, peer: 1)
        let drafted = AIAssistantConfirmWidget.card(for: draft, sending: false, always: LocalAgentAlwaysStored.of(confirmation))
        XCTAssertEqual(drafted.buttons.last?.request, AIAssistantConfirmWidget.dictatorRequest)
        XCTAssertEqual(drafted.body, reset.text)
    }

    func testARestoredCardKeepsItsOffer() throws {
        let stored = try XCTUnwrap(LocalAgentAlwaysStored.of(offered()))
        let restored = AIAssistantConfirmWidget.data(LocalAgentConfirmation(title: "Agent request", text: "x", actionTitle: "Allow"), state: .pending, expires: 1_900_000_000, always: stored)
        XCTAssertEqual(object(restored)["always"] as? String, "Always allow this in Work Team")
        XCTAssertNil(object(AIAssistantConfirmWidget.data(offered(), state: .declined))["always"])
    }
}
