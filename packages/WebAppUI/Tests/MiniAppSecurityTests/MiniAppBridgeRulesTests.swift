import Foundation
import XCTest
@testable import MiniAppSecurity

final class MiniAppBridgeRulesTests: XCTestCase {
    func testVerifyAgeNeverTrapsAndMatchesUsernameCaseInsensitively() {
        XCTAssertFalse(MiniAppBridgeRules.isVerifyAgeBot(botUsername: nil, configuredUsername: ""))
        XCTAssertFalse(MiniAppBridgeRules.isVerifyAgeBot(botUsername: "", configuredUsername: ""))
        XCTAssertTrue(MiniAppBridgeRules.isVerifyAgeBot(botUsername: "VerifyBot", configuredUsername: "verifybot"))
        XCTAssertFalse(MiniAppBridgeRules.isVerifyAgeBot(botUsername: "other", configuredUsername: "verifybot"))

        for bad: [String: Any] in [
            ["passed": true, "age": Double.nan], ["passed": true, "age": Double.infinity],
            ["passed": true, "age": -Double.infinity], ["passed": true, "age": NSNumber(value: true)],
            ["passed": NSNumber(value: 1), "age": 25.0],
        ] {
            XCTAssertNil(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: bad), minimumAge: 18, isVerifyAgeBot: true))
        }
        XCTAssertNil(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: ["passed": true, "age": 25.0]), minimumAge: 18, isVerifyAgeBot: false))
        XCTAssertEqual(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: ["passed": true, "age": 1e20]), minimumAge: 18, isVerifyAgeBot: true), true)
        XCTAssertEqual(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: ["passed": true, "age": -1e20]), minimumAge: 18, isVerifyAgeBot: true), false)
        XCTAssertEqual(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: ["passed": true, "age": 18.0]), minimumAge: 18, isVerifyAgeBot: true), true)
        XCTAssertEqual(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: ["passed": true, "age": 17.9]), minimumAge: 18, isVerifyAgeBot: true), false)
        XCTAssertEqual(MiniAppBridgeRules.verifyAge(parsed: MiniAppPayload(dictionary: ["passed": false, "age": 30.0]), minimumAge: 18, isVerifyAgeBot: true), false)
    }

    func testTelegramLinkRejectsHostSpoofingFragmentsAndControlChars() {
        XCTAssertEqual(MiniAppBridgeRules.telegramLink(pathFull: "/durov?start=1", meUrlPrefix: "https://t.me/"), "https://t.me/durov?start=1")
        XCTAssertEqual(MiniAppBridgeRules.telegramLink(pathFull: "/+invite", meUrlPrefix: "https://t.me"), "https://t.me/+invite")
        for path in ["", "durov", "//evil.example/x", "@evil.example/x", "https://evil.example", "/a#b", "/a\nb", "/a b", "/a\u{00}", "/\\evil.example"] {
            XCTAssertNil(MiniAppBridgeRules.telegramLink(pathFull: path, meUrlPrefix: "https://t.me/"), path)
            XCTAssertNil(MiniAppBridgeRules.telegramLink(pathFull: path, meUrlPrefix: "https://t.me"), path)
        }
    }

    func testOpenLinkBlocksDangerousSchemesAndPreservesValidExternalSchemes() {
        XCTAssertEqual(
            MiniAppBridgeRules.openLink(parsed: MiniAppPayload(dictionary: ["url": "  https://example.org/a?x=1  ", "try_instant_view": true])),
            MiniAppOpenLink(url: "https://example.org/a?x=1", scheme: "https", tryInstantView: true)
        )
        XCTAssertEqual(MiniAppBridgeRules.openLink(parsed: MiniAppPayload(dictionary: ["url": "mailto:a@b.example"])), MiniAppOpenLink(url: "mailto:a@b.example", scheme: "mailto", tryInstantView: false))
        XCTAssertEqual(MiniAppBridgeRules.openLink(parsed: MiniAppPayload(dictionary: ["url": "https://example.org/my file.html"]))?.scheme, "https")
        for url in ["", "   ", "example.org/x", "javascript:alert(1)", "JAVASCRIPT:x", "data:text/html,x", "file:///etc/passwd", "vbscript:x", "blob:https://a/1", "about:blank", "https://example.org/\n", "https://example.org/a\nb"] {
            XCTAssertNil(MiniAppBridgeRules.openLink(parsed: MiniAppPayload(dictionary: ["url": url])), url)
        }
    }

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

    func testDownloadRequestAndShareToStoryBlockSSRFAndPathTraversal() {
        XCTAssertEqual(MiniAppBridgeRules.downloadRequest(parsed: nil), .ignore)
        XCTAssertEqual(MiniAppBridgeRules.downloadRequest(parsed: MiniAppPayload(dictionary: ["url": 7, "file_name": "a.pdf"])), .ignore)
        for url in ["http://cdn.example.com/a", "file:///etc/passwd", "https://127.0.0.1/a", "https://[::1]/a"] {
            XCTAssertEqual(MiniAppBridgeRules.downloadRequest(parsed: MiniAppPayload(dictionary: ["url": url, "file_name": "a.txt"])), .reject, url)
            XCTAssertNil(MiniAppBridgeRules.shareToStory(parsed: MiniAppPayload(dictionary: ["media_url": url])), url)
        }
        for name in ["", "   ", ".", "..", "../evil.pdf", "a/b.pdf", "a\\b.pdf", "a\u{00}b.pdf"] {
            XCTAssertEqual(MiniAppBridgeRules.downloadRequest(parsed: MiniAppPayload(dictionary: ["url": "https://cdn.example.com/a", "file_name": name])), .reject, name)
        }
        for ext in [".jpg", ".jpeg", ".png", ".gif", ".tiff", ".tif", ".webp", ".heic", ".heif"] {
            XCTAssertEqual(MiniAppBridgeRules.downloadRequest(parsed: MiniAppPayload(dictionary: ["url": "https://cdn.example.com/a", "file_name": "p\(ext)"])), .download(url: "https://cdn.example.com/a", fileName: "p\(ext)", kind: .photo))
        }
        for ext in [".mp4", ".mov", ".m4v", ".webm", ".mkv"] {
            XCTAssertEqual(MiniAppBridgeRules.downloadRequest(parsed: MiniAppPayload(dictionary: ["url": "https://cdn.example.com/a", "file_name": "v\(ext)"])), .download(url: "https://cdn.example.com/a", fileName: "v\(ext)", kind: .video))
        }
        XCTAssertEqual(MiniAppBridgeRules.downloadRequest(parsed: MiniAppPayload(dictionary: ["url": "https://cdn.example.com/a", "file_name": "r.pdf"])), .download(url: "https://cdn.example.com/a", fileName: "r.pdf", kind: .file))
        XCTAssertEqual([MiniAppDownloadKind.photo, .video, .file].map(\.savedNoticeKind), ["webPhoto", "webVideo", "file"])
        XCTAssertEqual(MiniAppBridgeRules.shareToStory(parsed: MiniAppPayload(dictionary: ["media_url": "https://cdn.example.com/a.png", "text": "Hi"])), MiniAppShareToStory(mediaUrl: "https://cdn.example.com/a.png", text: "Hi"))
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

    func testSwitchInlineSendDataCustomMethodAndWhitelistedBot() {
        XCTAssertNil(MiniAppBridgeRules.switchInlineQuery(parsed: MiniAppPayload(dictionary: ["query": "q"]), botUsername: nil))
        XCTAssertNil(MiniAppBridgeRules.switchInlineQuery(parsed: MiniAppPayload(dictionary: ["query": "q"]), botUsername: "  "))
        XCTAssertNil(MiniAppBridgeRules.switchInlineQuery(parsed: MiniAppPayload(dictionary: ["query": "q", "chat_types": ["bad"]]), botUsername: "shop"))
        XCTAssertEqual(MiniAppBridgeRules.switchInlineQuery(parsed: MiniAppPayload(dictionary: ["query": "q", "chat_types": ["groups", "bad", "users", "groups"]]), botUsername: "shop"), MiniAppSwitchInline(inputText: "@shop q", chatTypes: ["groups", "users"]))
        XCTAssertEqual(MiniAppBridgeRules.switchInlineQuery(parsed: MiniAppPayload(dictionary: ["query": "q"]), botUsername: "shop"), MiniAppSwitchInline(inputText: "@shop q", chatTypes: []))

        XCTAssertNil(MiniAppBridgeRules.sendData(parsed: MiniAppPayload(rawJSON: #"{"data":"ok"}"#), isSimple: false))
        for bad in [nil, "{", "{}", #"{"data":""}"#, #"{"data":null}"#, #"{"data":123}"#, #"{"data":true}"#] as [String?] {
            XCTAssertNil(MiniAppBridgeRules.sendData(parsed: MiniAppPayload(rawJSON: bad), isSimple: true))
        }
        let maxStr = String(repeating: "a", count: 4096)
        XCTAssertEqual(MiniAppBridgeRules.sendData(parsed: MiniAppPayload(rawJSON: "{\"data\":\"\(maxStr)\"}"), isSimple: true), maxStr)
        XCTAssertNil(MiniAppBridgeRules.sendData(parsed: MiniAppPayload(rawJSON: "{\"data\":\"\(maxStr)a\"}"), isSimple: true))
        XCTAssertNil(MiniAppBridgeRules.sendData(parsed: MiniAppPayload(rawJSON: "{\"data\":\"\(String(repeating: "я", count: 2049))\"}"), isSimple: true))
        XCTAssertEqual(MiniAppBridgeRules.sendData(parsed: MiniAppPayload(rawJSON: #"{"data":{"b":2,"a":1}}"#), isSimple: true), #"{"a":1,"b":2}"#)

        XCTAssertNil(MiniAppBridgeRules.customMethod(parsed: MiniAppPayload(dictionary: ["req_id": "1", "method": "", "params": [:]])))
        XCTAssertEqual(MiniAppBridgeRules.customMethod(parsed: MiniAppPayload(dictionary: ["req_id": "r1", "method": "m", "params": ["b": 2, "a": 1]])), MiniAppCustomMethod(requestId: "r1", method: "m", params: #"{"a":1,"b":2}"#))
        XCTAssertEqual(MiniAppBridgeRules.customMethod(parsed: MiniAppPayload(dictionary: ["req_id": "r2", "method": "m", "params": 123]))?.params, "123")
        XCTAssertEqual(MiniAppBridgeRules.customMethod(parsed: MiniAppPayload(dictionary: ["req_id": "r3", "method": "m", "params": NSNumber(value: true)]))?.params, "true")
        XCTAssertEqual(MiniAppBridgeRules.customMethod(parsed: MiniAppPayload(dictionary: ["req_id": "r4", "method": "m", "params": NSNull()]))?.params, "null")

        let cfg: [Any] = [Double.nan, Double.infinity, -Double.infinity, 1e30, Double(Int64.max), 123.5, NSNumber(value: true), 42.0]
        XCTAssertTrue(MiniAppBridgeRules.isWhitelistedBot(rawBotId: 42, configuredValues: cfg))
        XCTAssertFalse(MiniAppBridgeRules.isWhitelistedBot(rawBotId: 1, configuredValues: [NSNumber(value: true)]))
        XCTAssertFalse(MiniAppBridgeRules.isWhitelistedBot(rawBotId: Int64.max, configuredValues: [Double(Int64.max)]))
        XCTAssertFalse(MiniAppBridgeRules.isWhitelistedBot(rawBotId: 123, configuredValues: [123.5]))
    }

    func testPopupBiometryStorageAndEmojiStatusNullDuration() {
        for bad: [String: Any] in [
            ["message": "   "], ["message": String(repeating: "m", count: 257)],
            ["message": "Hi", "title": String(repeating: "t", count: 65)],
            ["message": "Hi", "buttons": [:]], ["message": "Hi", "buttons": [["type": "default", "text": "  "]]],
            ["message": "Hi", "buttons": [["type": "destructive"]]], ["message": "Hi", "buttons": [["type": 7, "text": "Ok"]]],
        ] {
            XCTAssertNil(MiniAppBridgeRules.popup(parsed: MiniAppPayload(dictionary: bad), defaultTitle: "Telegram"))
        }
        XCTAssertEqual(MiniAppBridgeRules.popup(parsed: MiniAppPayload(dictionary: ["message": "Saved", "title": "  "]), defaultTitle: "Telegram"), MiniAppPopup(title: "Telegram", message: "Saved", buttons: [MiniAppPopupButton(id: "", kind: .close, title: nil)]))
        let confirm = MiniAppBridgeRules.popup(parsed: MiniAppPayload(dictionary: ["title": "Confirm", "message": "Delete?", "buttons": [["id": "del", "type": "destructive", "text": "Delete"], ["type": "cancel"], ["id": "x", "type": "default", "text": " "], ["id": "ok", "type": "ok"], ["id": "4", "type": "close"]]]), defaultTitle: "Telegram")
        XCTAssertEqual(confirm?.buttons, [MiniAppPopupButton(id: "del", kind: .destructive, title: "Delete"), MiniAppPopupButton(id: "", kind: .cancel, title: nil), MiniAppPopupButton(id: "ok", kind: .ok, title: nil)])

        XCTAssertEqual(MiniAppBridgeRules.biometryTokenUpdate(parsed: MiniAppPayload(dictionary: ["token": 7])), .ignore)
        XCTAssertEqual(MiniAppBridgeRules.biometryTokenUpdate(parsed: MiniAppPayload(dictionary: ["token": String(repeating: "t", count: 1024)])), .update(token: String(repeating: "t", count: 1024)))
        XCTAssertEqual(MiniAppBridgeRules.biometryTokenUpdate(parsed: MiniAppPayload(dictionary: ["token": String(repeating: "t", count: 1025)])), .invalid)

        XCTAssertEqual(MiniAppBridgeRules.storageRequest(kind: .secure, operation: .restore, parsed: MiniAppPayload(dictionary: ["req_id": 7]), hasBot: true), .ignore)
        XCTAssertEqual(MiniAppBridgeRules.storageRequest(kind: .secure, operation: .restore, parsed: MiniAppPayload(dictionary: ["req_id": "r1"]), hasBot: true), .fail(requestId: "r1", error: .key))
        XCTAssertEqual(MiniAppBridgeRules.storageRequest(kind: .device, operation: .get, parsed: MiniAppPayload(dictionary: ["req_id": "r2", "key": "k"]), hasBot: false), .fail(requestId: "r2", error: .unknown))
        XCTAssertEqual(MiniAppBridgeRules.storageRequest(kind: .device, operation: .save, parsed: MiniAppPayload(dictionary: ["req_id": "r3", "key": "k", "value": NSNull()]), hasBot: true), .save(requestId: "r3", key: "k", value: nil))
        XCTAssertEqual(MiniAppBridgeRules.storageRequest(kind: .device, operation: .save, parsed: MiniAppPayload(dictionary: ["req_id": "r4", "key": "k", "value": 99]), hasBot: true), .fail(requestId: "r4", error: .value))
        XCTAssertEqual(MiniAppBridgeRules.storageRequest(kind: .secure, operation: .restore, parsed: MiniAppPayload(dictionary: ["req_id": "r5", "key": "tok"]), hasBot: true), .restore(requestId: "r5", key: "tok"))
        for value in [String(repeating: "v", count: 5 << 20), String(repeating: "\u{1}", count: 5 << 20)] {
            let saved = MiniAppPayload(rawJSON: #"{"req_id":"r6","key":"k","value":"# + WebAppBridgeSecurity.javaScriptString(value) + "}")
            XCTAssertTrue(MiniAppBridgeRules.storageRequest(kind: .device, operation: .save, parsed: saved, hasBot: true) == .save(requestId: "r6", key: "k", value: value))
        }

        XCTAssertEqual(MiniAppBridgeRules.parseEmojiStatus(parsed: MiniAppPayload(dictionary: ["custom_emoji_id": "12345", "duration": NSNull()]), timestamp: 1000), .success(MiniAppEmojiStatusParameters(fileId: 12345, duration: nil)))
    }

    func testParseAcceptsNumericAndStringDurations() {
        for (value, duration) in [(NSNull(), nil), (NSNumber(value: 0), nil), (NSNumber(value: 1), 1), (NSNumber(value: 3600), 3600), (60, 60), ("120", 120)] as [(Any, Int32?)] {
            XCTAssertEqual(MiniAppBridgeRules.parseEmojiStatus(parsed: MiniAppPayload(dictionary: ["custom_emoji_id": "12345", "duration": value]), timestamp: 1000), .success(MiniAppEmojiStatusParameters(fileId: 12345, duration: duration)))
        }
    }

    func testParseRejectsBooleanNegativeAndOverflowingDurations() {
        for bad: Any in [Double.nan, Double.infinity, 1.5, Int32.max, true, false, NSNumber(value: true), NSNumber(value: false), -1, Int64(Int32.max) + 1, Int64.max] {
            XCTAssertEqual(MiniAppBridgeRules.parseEmojiStatus(parsed: MiniAppPayload(dictionary: ["custom_emoji_id": "12345", "duration": bad]), timestamp: 1000), .failure(.invalidDuration))
        }
    }
}
