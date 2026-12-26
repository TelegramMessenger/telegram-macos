import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsToastTests: XCTestCase {
    private let toasts = FakeToasts()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(String(repeating: "&", count: 24) + UUID().uuidString)
    private lazy var center = WindowsNotificationCenter(bus: toasts, pictures: folder, isolate: { $0() }, deliver: { $0() }, sounds: { PlayedSounds() })

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testDefaultAndSilentReplacementsHaveDistinctAudio() {
        var request = PlatformNotificationRequest(identifier: "a", title: "A", body: "", soundName: PlatformNotificationRequest.defaultSoundName)
        XCTAssertEqual(show(request)?.attributes("audio"), [["src": "ms-winsoundevent:Notification.Default"]])
        request.soundName = nil
        XCTAssertEqual(show(request)?.attributes("audio"), [["silent": "true"]])
        XCTAssertEqual(toasts.shown.count, 1)
    }

    func testOnlyAToneThatTheAppPlaysLeavesTheToastSilent() {
        let files = ["C:/Users/private/AppData/Roaming/Telegram/media/1", "C:\\private\\Я & #1%.mp3", "\\\\private\\share\\tone.ogg", "/private/tone.ogg"]
        let names = ["ms-appx:///private.wav", "ms-winsoundevent:Notification.private", "Default", "", "/private\0.ogg"]
        for unrestricted in [true, false] {
            toasts.unrestricted = unrestricted
            for (sound, silent) in files.map({ ($0, unrestricted) }) + names.map({ ($0, false) }) {
                let audio = show(PlatformNotificationRequest(identifier: "a", title: "A", body: "", soundName: sound))?.attributes("audio")
                XCTAssertEqual(audio, [silent ? ["silent": "true"] : ["src": "ms-winsoundevent:Notification.IM"]], sound)
                XCTAssertFalse(toasts.posted.last?.xml.contains("private") ?? true, sound)
            }
        }
    }

    func testEveryPartOfARequestIsMapped() {
        offerReply(placeholder: "Message", button: "Send")
        var request = PlatformNotificationRequest(identifier: "a", title: "A & B", subtitle: "Group", body: "1 < 2 \"3\"", soundName: "tone", categoryIdentifier: "reply")
        request.dismissButtonTitle = "Mark as Read"
        XCTAssertEqual(xml(request), """
        <toast launch="S.1.open"><visual><binding template="ToastGeneric">\
        <text>A &amp; B</text><text>Group</text><text>1 &lt; 2 &quot;3&quot;</text></binding></visual>\
        <actions><input id="text" type="text" placeHolderContent="Message"/>\
        <action content="Send" arguments="S.1.reply" activationType="background" hint-inputId="text"/>\
        <action content="Mark as Read" arguments="S.1.dismiss" activationType="background"/></actions>\
        <audio src="ms-winsoundevent:Notification.IM"/></toast>
        """)
    }

    func testAPlainRequestIsSilentAndHasNoButtons() {
        XCTAssertEqual(xml(PlatformNotificationRequest(identifier: "a", title: "A", body: "")), """
        <toast launch="S.1.open"><visual><binding template="ToastGeneric"><text>A</text></binding></visual><audio silent="true"/></toast>
        """)
    }

    func testToastPreservesLineEndingsAndControlLabelWhitespace() {
        let text = "one\r\ntwo\tthree"
        offerReply(placeholder: text, button: text)
        var request = PlatformNotificationRequest(identifier: "a", title: text, body: text, categoryIdentifier: "reply")
        request.dismissButtonTitle = text
        let document = show(request)
        XCTAssertEqual(document?.texts, [text, text])
        XCTAssertEqual(document?.attributes("input").first?["placeHolderContent"], text)
        XCTAssertEqual(document?.attributes("action").map { $0["content"] }, [text, text])
    }

    func testTextIsShownAsWritten() {
        for text in ["<b>&amp;</b>", "Привет 🦋 東京", "שלום \"עולם\"", "one\ntwo\tthree", "]]> ' `"] {
            let document = show(PlatformNotificationRequest(identifier: "a", title: text, subtitle: text, body: text))
            XCTAssertEqual(document?.texts, [text, text, text])
        }
    }

    func testCharactersThatXMLForbidsDoNotLoseTheAlert() {
        let text = "a\u{0}\u{1}b\u{B}\u{1F}c\u{FFFE}\u{FFFF}"
        offerReply(placeholder: text, button: text)
        var request = PlatformNotificationRequest(identifier: "a", title: text, body: text, categoryIdentifier: "reply")
        request.dismissButtonTitle = text
        let document = show(request)
        XCTAssertEqual(document?.texts, ["abc", "abc"])
        XCTAssertEqual(document?.attributes("action").map { $0["content"] }, ["abc", "abc"])
        XCTAssertEqual(document?.attributes("input").first?["placeHolderContent"], "abc")
    }

    func testLongTextIsCutToFit() {
        let stacked = "e" + String(repeating: "\u{301}", count: 3000)
        for (piece, count) in [("a", 5000), ("ж", 5000), ("&", 5000), ("\"", 5000), ("🦋", 5000), ("👨‍👩‍👧‍👦", 1000), (stacked, 2)] {
            let text = String(repeating: piece, count: count)
            offerReply(placeholder: text, button: text)
            var request = PlatformNotificationRequest(identifier: "a", title: text, subtitle: text, body: text, soundName: "tone", categoryIdentifier: "reply")
            request.dismissButtonTitle = text
            request.image = .empty
            let document = show(request)
            XCTAssertEqual(document?.attributes("image").count, 1)
            XCTAssertLessThanOrEqual(toasts.posted.last?.xml.utf8.count ?? .max, WindowsToast.sizeLimit)
            XCTAssertEqual(document?.texts.count, 3)
            for shown in document?.texts ?? [] {
                XCTAssertEqual(shown.last, "…")
                XCTAssertTrue(text.hasPrefix(shown.dropLast()))
            }
        }
        XCTAssertEqual(show(PlatformNotificationRequest(identifier: "a", title: "A", body: String(repeating: "ж", count: 1400)))?.texts.last?.count, 1400)
    }

    func testUserInfoAndIdentifiersStayLocal() {
        let long = "secret" + String(repeating: "0", count: 100)
        _ = show(PlatformNotificationRequest(identifier: long, title: "A", body: "", userInfo: ["accountId": Int64(777), "hidden": "secret"]))
        let toast = toasts.posted[0]
        for value in [toast.xml, toast.tag, toast.group] {
            XCTAssertFalse(value.contains("secret"))
            XCTAssertFalse(value.contains("accountId"))
        }
    }

    private func offerReply(placeholder: String, button: String) {
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: button, placeholder: placeholder)
        center.setCategories([PlatformNotificationCategory(identifier: "reply", reply: reply)])
    }

    private func show(_ request: PlatformNotificationRequest, line: UInt = #line) -> ToastDocument? {
        center.post(request) { XCTAssertNil($0, line: line) }
        return toasts.posted.last.flatMap { ToastDocument($0.xml) }
    }

    private func xml(_ request: PlatformNotificationRequest) -> String? {
        _ = show(request)
        return toasts.posted.last.map { $0.xml.replacingOccurrences(of: $0.group, with: "S") }
    }
}
