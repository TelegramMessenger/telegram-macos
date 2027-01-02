import Foundation
import XCTest
@testable import MiniAppSecurity

final class MiniAppBridgeRulesTests: XCTestCase {
    func testUserGestureRefreshesOnNewClickAndRejectsBackwardsClockSkew() {
        var gesture = MiniAppUserGesture()
        XCTAssertFalse(gesture.isRecent(now: 5))
        gesture.record(now: 1.0); gesture.record(now: 9.0)
        XCTAssertTrue(gesture.isRecent(now: 11.5))
        XCTAssertFalse(gesture.isRecent(now: 8.5))
        XCTAssertTrue(gesture.consumeIfRecent(now: 19.0))
        XCTAssertFalse(gesture.isRecent(now: 19.0))
        gesture.record(now: 20.0)
        XCTAssertFalse(gesture.consumeIfRecent(now: 30.1))
        gesture.record(now: 40.0); gesture.reset()
        XCTAssertFalse(gesture.isRecent(now: 40.5))
    }

    func testAFileIsWrittenUnderTheNameThatADownloadGetsHere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for raw in ["Report 12:30.pdf", "Who?.jpg", "a|b*.mp4", "NUL", "\"list\".csv", "отчёт 1.pdf"] {
            guard case let .download(_, name, _) = MiniAppBridgeRules.downloadRequest(parsed: MiniAppPayload(dictionary: ["url": "https://cdn.example.com/a", "file_name": raw])) else { return XCTFail(raw) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            XCTAssertNoThrow(try Data([1]).write(to: folder.appendingPathComponent(name), options: .atomic), raw)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [name], raw)
        }
    }

    func testSwiftBridgeForwardsRulesAndReplies() throws {
        XCTAssertEqual(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: ["passed": NSNumber(value: true), "age": 18.0]), minimumAge: 18, isVerifyAgeBot: true), true)
        XCTAssertNil(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: ["passed": NSNumber(value: 1), "age": 25.0]), minimumAge: 18, isVerifyAgeBot: true))
        XCTAssertFalse(MiniAppBridgeRules.isWhitelistedBot(rawBotId: 1, configuredValues: [NSNumber(value: true)]))
        XCTAssertTrue(MiniAppBridgeRules.isWhitelistedBot(rawBotId: 42, configuredValues: [42.0]))
        XCTAssertEqual(MiniAppBridgeRules.customMethod(parsed: MiniAppPayload(dictionary: ["req_id": "r3", "method": "m", "params": NSNumber(value: true)]))?.params, "true")
        XCTAssertEqual(MiniAppBridgeRules.parseEmojiStatus(parsed: MiniAppPayload(dictionary: ["custom_emoji_id": "12345", "duration": NSNull()]), timestamp: 1000), .success(MiniAppEmojiStatusParameters(fileId: 12345, duration: nil)))
        XCTAssertEqual(MiniAppBridgeRules.parseEmojiStatus(parsed: MiniAppPayload(dictionary: ["custom_emoji_id": "12345", "duration": NSNumber(value: true)]), timestamp: 1000), .failure(.invalidDuration))
        XCTAssertEqual(MiniAppBridgeRules.storageRequest(kind: .secure, operation: .save, parsed: MiniAppPayload(dictionary: ["req_id": "r1", "key": "k", "value": NSNull()]), hasBot: true), .save(requestId: "r1", key: "k", value: nil))
        XCTAssertEqual(MiniAppDownloadKind.photo.savedNoticeKind, "webPhoto")
        let reply = MiniAppEventReply.storageKeyReceived(kind: .secure, requestId: "r1", value: nil, canRestore: true)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(reply.data.utf8)) as? [String: Any])
        XCTAssertEqual(reply.name, "secure_storage_key_received")
        XCTAssertEqual(body["can_restore"] as? Bool, true)
    }
}
