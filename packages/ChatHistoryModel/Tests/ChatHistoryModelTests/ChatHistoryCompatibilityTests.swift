import XCTest
import TelegramCore
import ChatHistoryModel

final class ChatHistoryCompatibilityTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))

    func testComposerDefaultsForMissingFieldsAndStrictForwardingFlags() throws {
        let decoder = JSONDecoder()
        for json in ["{}", #"{"ts":"invalid","is":false}"#] {
            let decoded = try decoder.decode(ChatInterfaceState.self, from: Data(json.utf8))
            XCTAssertTrue(decoded.isValueEqual(to: ChatInterfaceState()))
        }
        XCTAssertThrowsError(try decoder.decode(ChatInterfaceState.self, from: Data(#"{"f.hc":"invalid"}"#.utf8)))
    }

    func testKeyboardStateRequiresAllThreeFieldsAndEncodesExplicitNulls() throws {
        let json: [String: Any] = [
            "cb.p": peerId.toInt64(), "cb.n": Namespaces.Message.Cloud, "cb.i": 7,
            "pb.p": peerId.toInt64(), "pb.n": "invalid", "pb.i": 9,
        ]
        let state = try JSONDecoder().decode(ChatInterfaceMessageActionsState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(state.closedButtonKeyboardMessageId, EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7))
        XCTAssertNil(state.processedSetupReplyMessageId)
        let encoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        XCTAssertEqual(encoded["cb.p"] as? Int64, peerId.toInt64())
        XCTAssertEqual(encoded["cb.n"] as? Int32, Namespaces.Message.Cloud)
        XCTAssertEqual(encoded["cb.i"] as? Int32, 7)
        for key in ["pb.p", "pb.n", "pb.i"] {
            XCTAssertTrue(encoded[key] is NSNull)
        }
    }

    func testForwardingOptionsSurviveReplacingOneNonemptySelection() {
        let first = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7)
        let second = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 9)
        let state = ChatInterfaceState()
            .withUpdatedForwardMessageIds([first])
            .withUpdatedHideSendersName(true, saveTempValue: true)
            .withUpdatedHideCaption(true)
            .withUpdatedTimestamp(37)
        let replacement = state.withUpdatedForwardMessageIds([second])
        XCTAssertEqual(replacement.forwardMessageIds, [second])
        XCTAssertTrue(replacement.hideSendersName)
        XCTAssertTrue(replacement.hideCaptions)
        XCTAssertEqual(replacement.tempSenderName, true)
        XCTAssertEqual(replacement.timestamp, 37)
        let cleared = replacement.withUpdatedForwardMessageIds([])
        XCTAssertFalse(cleared.hideSendersName)
        XCTAssertFalse(cleared.hideCaptions)
        XCTAssertNil(cleared.tempSenderName)
        XCTAssertEqual(cleared.timestamp, 37)
        XCTAssertEqual(state.forwardMessageIds, [first])
    }
}
