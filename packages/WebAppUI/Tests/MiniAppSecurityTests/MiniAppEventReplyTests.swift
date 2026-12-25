import Foundation
import XCTest
@testable import MiniAppSecurity

final class MiniAppEventReplyTests: XCTestCase {
    private func json(_ event: MiniAppAnswer.Event) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(event.data.utf8)) as? [String: Any])
    }

    func testSecureStorageKeyReceivedUsesSnakeCaseCanRestore() throws {
        let restorable = MiniAppEventReply.storageKeyReceived(kind: .secure, requestId: "r1", value: nil, canRestore: true)
        XCTAssertEqual(restorable.name, "secure_storage_key_received")
        let body = try json(restorable)
        XCTAssertEqual(body["req_id"] as? String, "r1")
        XCTAssertTrue(body["value"] is NSNull)
        XCTAssertEqual(body["can_restore"] as? Bool, true)
        XCTAssertNil(body["canRestore"])
        XCTAssertNil(try json(MiniAppEventReply.storageKeyReceived(kind: .secure, requestId: "r2", value: nil))["can_restore"])
    }

    func testSafeAreaAndContentSafeAreaUseDistinctEventNames() throws {
        let safe = MiniAppEventReply.safeAreaChanged(top: 60)
        XCTAssertEqual(safe.name, "safe_area_changed")
        XCTAssertEqual(try json(safe)["top"] as? Double, 60)

        let content = MiniAppEventReply.contentSafeAreaChanged(top: 0)
        XCTAssertEqual(content.name, "content_safe_area_changed")
        XCTAssertEqual(try json(content)["top"] as? Double, 0)
    }

    func testBiometryInfoSafelyEscapesAndFallsBackWhenNil() throws {
        let hostile = "dev\"}, alert(\"xss\"), {\"x\":\"\u{2028}\u{2029}\u{00}\n\t\\"
        let escaped = MiniAppEventReply.biometryInfo(available: true, type: "face", accessRequested: true, accessGranted: true, tokenSaved: false, deviceId: hostile)
        XCTAssertEqual(escaped.name, "biometry_info_received")
        XCTAssertFalse(escaped.data.contains("\u{2028}"))
        XCTAssertFalse(escaped.data.contains("\u{2029}"))
        XCTAssertEqual(try json(escaped)["device_id"] as? String, hostile)
        XCTAssertEqual(try json(MiniAppEventReply.biometryInfo(available: false, type: "unknown", accessRequested: false, accessGranted: false, tokenSaved: false, deviceId: nil))["device_id"] as? String, "")
    }

    func testAllRepliesProduceValidJSON() throws {
        let events: [MiniAppAnswer.Event] = [
            MiniAppEventReply.themeChanged(hexParams: ["bg_color": "#FFFFFF", "text_color": "#000000"]),
            MiniAppEventReply.fullscreenChanged(true), MiniAppEventReply.popupClosed(buttonId: nil),
            MiniAppEventReply.popupClosed(buttonId: ""), MiniAppEventReply.popupClosed(buttonId: "ok"),
            MiniAppEventReply.biometryTokenUpdated(status: "updated"), MiniAppEventReply.biometryAuthRequested(status: "authorized", token: "tok\"en"),
            MiniAppEventReply.fileDownloadRequested(status: "downloading"), MiniAppEventReply.writeAccessRequested(allowed: true),
            MiniAppEventReply.phoneRequested(sent: false), MiniAppEventReply.clipboardTextReceived(requestId: "c1", text: "a\nb"),
            MiniAppEventReply.clipboardTextReceived(requestId: "c2", text: nil), MiniAppEventReply.storageKeySaved(kind: .device, requestId: "s1"),
            MiniAppEventReply.storageKeyRestored(requestId: "s2", value: "sec"), MiniAppEventReply.storageCleared(kind: .secure, requestId: "s3"),
            MiniAppEventReply.storageFailed(kind: .secure, requestId: "s4", error: .storageNotEmpty),
            MiniAppEventReply.customMethodInvoked(requestId: "m1", resultJSON: #"{"ok":true}"#),
            MiniAppEventReply.customMethodInvoked(requestId: "m2", resultJSON: "42"),
            MiniAppEventReply.customMethodInvoked(requestId: "m3", resultJSON: "not-json"),
            MiniAppEventReply.customMethodFailed(requestId: "m4"), MiniAppEventReply.invoiceClosed(slug: "inv", status: "paid"),
            MiniAppEventReply.requestedChat(requestId: "rc1", sent: true), MiniAppEventReply.requestedChat(requestId: "rc2", sent: false),
            MiniAppEventReply.preparedMessageFailed(error: .declined), MiniAppEventReply.emojiStatusFailed(error: .invalidDuration),
            MiniAppEventReply.emojiStatusAccessRequested(status: "allowed"),
        ]
        for event in events {
            _ = try json(event)
            XCTAssertNotNil(WebAppBridgeSecurity.responseScript(event: event.name, data: event.data, sameOrigin: false, origin: "https://shop.example"), event.name)
        }
        XCTAssertEqual(MiniAppEventReply.popupClosed(buttonId: nil).data, "{}")
        XCTAssertEqual(try json(MiniAppEventReply.popupClosed(buttonId: ""))["button_id"] as? String, "")
        XCTAssertEqual(try json(MiniAppEventReply.customMethodInvoked(requestId: "m2", resultJSON: "42"))["result"] as? Int, 42)
    }
}
