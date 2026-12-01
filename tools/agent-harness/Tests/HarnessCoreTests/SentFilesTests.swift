import XCTest
@testable import HarnessCore

final class SentFilesTests: XCTestCase {
    private func sendFile(_ broker: ActionBroker, chat: String, data: Data) throws -> [String: Any] {
        let params = try JSONSerialization.data(withJSONObject: ["chat": chat, "name": "nick.html", "data": data.base64EncodedString(), "caption": "Генератор ников"])
        guard case let .success(body) = broker.call(action: "send_file", paramsJSON: params, fromAgent: true, account: "42") else {
            XCTFail("send_file should succeed")
            return [:]
        }
        return (try JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    func testTheSameFileIsNotSentTwiceToTheSameChat() throws {
        let broker = ActionBroker(journal: Journal(url: nil))
        let app = FakeApp(broker: broker) { request in
            guard request.action == "send_file" else {
                return .failure("unexpected")
            }
            let target = (request.json["params"] as? [String: Any])?["chat"] as? String ?? ""
            return .success((try? JSONSerialization.data(withJSONObject: ["drafted": "nick.html", "awaiting_user": true, "chat": ["title": target]])) ?? Data())
        }
        defer { app.stop() }
        app.waitUntilConnected()
        let page = Data("<html>nick</html>".utf8)
        let first = try sendFile(broker, chat: "vl", data: page)
        XCTAssertEqual(first["awaiting_user"] as? Bool, true)
        let second = try sendFile(broker, chat: "VL ", data: page)
        XCTAssertEqual(second["already_sent"] as? Bool, true)
        XCTAssertTrue((second["note"] as? String ?? "").contains("waiting for them to press Send"))
        XCTAssertEqual(app.handled.count, 1, "the repeat never reached Telegram")
        _ = try sendFile(broker, chat: "anna", data: page)
        _ = try sendFile(broker, chat: "vl", data: Data("<html>v2</html>".utf8))
        XCTAssertEqual(app.handled.count, 3, "another chat or another file still goes out")
    }

    func testFailedSendsAndOldSendsDontBlock() {
        let ledger = SentFiles()
        let digest = SentFiles.digest(Data([1, 2, 3]))
        let then = Date(timeIntervalSince1970: 1_000_000)
        ledger.note(chat: "42", digest: digest, target: "vl", text: "sent", now: then)
        XCTAssertNotNil(ledger.earlier(chat: "42", digest: digest, target: "vl", now: then.addingTimeInterval(60)))
        XCTAssertNotNil(ledger.earlier(chat: "42", digest: digest, target: nil, now: then.addingTimeInterval(60)), "the card is already in the AI chat")
        XCTAssertNil(ledger.earlier(chat: "42", digest: digest, target: "anna", now: then.addingTimeInterval(60)))
        XCTAssertNil(ledger.earlier(chat: "7", digest: digest, target: "vl", now: then.addingTimeInterval(60)))
        XCTAssertNil(ledger.earlier(chat: "42", digest: digest, target: "vl", now: then.addingTimeInterval(SentFiles.window + 1)))
        XCTAssertNil(ActionBroker.sentFile(action: "send_message", params: ["chat": "vl", ActionBroker.accountParameter: "42"]))
        XCTAssertNil(ActionBroker.sentFile(action: "send_file", params: ["chat": "vl", "data": Data([1]).base64EncodedString()]), "without the calling chat there's nothing to compare")
        XCTAssertEqual(ActionBroker.sentFile(action: "send_file", params: ["chat": "vl", "topic": 5, "data": Data([1]).base64EncodedString(), ActionBroker.accountParameter: "42"])?.target, "vl#5")
    }
}
