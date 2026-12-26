import XCTest
import ChatModeTypes
import LocalAgent
import LoomCore
@testable import AIAssistantUI

final class AIAssistantDeferredApprovalTests: XCTestCase {
    private let asked = Date(timeIntervalSince1970: 1_800_000_000)

    private func install() -> LocalAgentConfirmation {
        var confirmation = LocalAgentConfirmation(title: "Install Лисёнок-почтальон?", text: "By Dictator", actionTitle: "Install")
        confirmation.call = LocalAgentDeferredCall(action: "addon_apply", params: ["id": "assistant.fox", "summary": "Mail fox"], chatKey: "438078-6")
        return confirmation
    }

    private func object(_ data: String) -> [String: Any] {
        return (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] ?? [:]
    }

    func testACardThatCanWaitIsStoredWithItsCallForTwelveHours() throws {
        let approval = try XCTUnwrap(AIAssistantChatContents.approval(for: install(), asked: asked))
        XCTAssertEqual(approval.call?.action, "addon_apply")
        XCTAssertEqual(approval.fingerprint, LocalAgentApprovalFingerprint(title: "Install Лисёнок-почтальон?", text: "By Dictator", action: "Install"))
        XCTAssertEqual(TimeInterval(approval.expires - approval.asked), LocalAgentApprovalWindow.lifetime)
        XCTAssertTrue(approval.isLive(now: asked.addingTimeInterval(LocalAgentApprovalWindow.lifetime - 1)))
        XCTAssertFalse(approval.isLive(now: asked.addingTimeInterval(LocalAgentApprovalWindow.lifetime)))
    }

    func testADraftWaitsAsADraftAndOtherKindsKeepTheShortWindow() throws {
        var send = LocalAgentConfirmation(title: "Send as you?", text: "hi", actionTitle: "Send")
        send.draft = LocalAgentConfirmation.Draft(chat: "Mom", text: "hi", peer: 9, tool: "send_message", params: "{\"chat\":\"9\",\"text\":\"hi\"}")
        let draft = try XCTUnwrap(AIAssistantChatContents.approval(for: send, asked: asked))
        XCTAssertNil(draft.call, "a draft is sent again from its stored text and file")
        var unsendable = LocalAgentConfirmation(title: "Send as you?", text: "hi", actionTitle: "Send")
        unsendable.draft = LocalAgentConfirmation.Draft(chat: "Mom", text: "hi", peer: 9)
        XCTAssertNil(AIAssistantChatContents.approval(for: unsendable, asked: asked))
        XCTAssertNil(AIAssistantChatContents.approval(for: LocalAgentConfirmation(title: "Let the agent open evil.example?", text: "why", actionTitle: "Allow"), asked: asked), "Dictator's own approvals end with the short wait")
        var handedOff = install()
        handedOff.handsOff = true
        XCTAssertNil(AIAssistantChatContents.approval(for: handedOff, asked: asked))
    }

    private func clock(_ data: String) -> ChatAssistantCard.Clock? {
        LoomJSON.decodeUTF8(Data(data.utf8), maxBytes: 65_536, maxNodes: 1_024).flatMap { AIAssistantBuiltInCard.make(.confirm, json: data, data: $0) }?.clock
    }

    func testAWaitingCardShowsTheTimeLeftQuietlyAndLosesItWhenSettled() {
        let expires = Int32(asked.addingTimeInterval(LocalAgentApprovalWindow.lifetime).timeIntervalSince1970)
        let waiting = AIAssistantConfirmWidget.data(install(), state: .pending, expires: expires)
        XCTAssertEqual(AIAssistantConfirmWidget.state(waiting), .pending)
        XCTAssertEqual(clock(waiting), .countdown(to: expires))
        XCTAssertNil(clock(AIAssistantConfirmWidget.data(install(), state: .pending)), "no clock during the short wait")
        let approved = AIAssistantConfirmWidget.data(install(), state: .approved, expires: expires)
        XCTAssertNil(object(approved)["expires"])
        XCTAssertNil(clock(approved))
    }

    func testACardLeftPendingWithoutAStoredApprovalExpiresOnRelaunch() {
        let expires = Int32(asked.addingTimeInterval(LocalAgentApprovalWindow.lifetime).timeIntervalSince1970)
        let waiting = AIAssistantConfirmWidget.data(install(), state: .pending, expires: expires)
        let expired = AIAssistantConfirmWidget.expired(waiting)
        XCTAssertEqual(AIAssistantConfirmWidget.state(expired), .expired, "the existing Timed out text")
        XCTAssertNil(expired.map(object)?["expires"])
        let declined = AIAssistantConfirmWidget.data(install(), state: .declined)
        XCTAssertEqual(AIAssistantConfirmWidget.expired(declined), declined, "an answered card is left alone")
    }
}
