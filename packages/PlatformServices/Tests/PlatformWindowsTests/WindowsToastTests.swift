import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsToastTests: XCTestCase {
    private let toasts = FakeToasts()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(String(repeating: "&", count: 24) + UUID().uuidString)
    private lazy var center = WindowsNotificationCenter(bus: toasts, pictures: folder, isolate: { $0() }, deliver: { $0() })

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testDefaultAndSilentReplacementsHaveDistinctAudio() {
        var request = PlatformNotificationRequest(identifier: "a", title: "A", body: "", soundName: PlatformNotificationRequest.defaultSoundName)
        XCTAssertEqual(show(request)?.attributes("audio"), [["src": "ms-winsoundevent:Notification.Default"]])
        request.soundName = nil
        XCTAssertEqual(show(request)?.attributes("audio"), [["silent": "true"]])
        XCTAssertEqual(toasts.shown.count, 1)
    }

    func testPackagedSoundsUseOnlyTheMappedAsset() {
        center = WindowsNotificationCenter(bus: toasts, packagedSounds: ["C:\\private\\1": "Audio/Я & #1%.WAV", "two": "Audio/2.m4a"], isolate: { $0() }, deliver: { $0() })
        var request = PlatformNotificationRequest(identifier: "a", title: "A", body: "", soundName: "C:\\private\\1")
        XCTAssertEqual(show(request)?.attributes("audio"), [["src": "ms-appx:///Audio/%D0%AF%20%26%20%231%25.WAV"]])
        XCTAssertFalse(toasts.posted.last?.xml.contains("private") ?? true)
        request.soundName = "two"
        XCTAssertEqual(show(request)?.attributes("audio"), [["src": "ms-appx:///Audio/2.m4a"]])
        XCTAssertEqual(toasts.shown.count, 1)
    }

    func testInvalidAssetsFallBackToIM() {
        let paths = ["../tone.wav", "a/./tone.wav", "a//tone.wav", "/tone.wav", "a\\tone.wav", "a\0.wav", "https://example.com/a.wav", "a.exe", "C:/a.wav"]
        center = WindowsNotificationCenter(bus: toasts, packagedSounds: Dictionary(uniqueKeysWithValues: paths.map { ($0, $0) }), isolate: { $0() }, deliver: { $0() })
        for name in paths + ["ms-appx:///unregistered.wav"] {
            let request = PlatformNotificationRequest(identifier: "a", title: "A", body: "", soundName: name)
            XCTAssertEqual(show(request)?.attributes("audio"), [["src": "ms-winsoundevent:Notification.IM"]])
        }
    }

    func testEncodedAudioFitsRemainingSpaceOrKeepsTheButtonsAndFallsBack() {
        let path = String(repeating: " ", count: 300) + "tone.wav"
        center = WindowsNotificationCenter(bus: toasts, packagedSounds: ["tone": path], isolate: { $0() }, deliver: { $0() })
        let text = String(repeating: "a", count: 3000)
        offerReply(placeholder: text, button: text)
        var request = PlatformNotificationRequest(identifier: "a", title: text, subtitle: text, body: text, soundName: "tone", categoryIdentifier: "reply", dismissButtonTitle: text)
        let document = show(request)
        XCTAssertEqual(document?.attributes("audio").first?["src"], "ms-winsoundevent:Notification.IM")
        XCTAssertEqual(document?.attributes("action").count, 2)
        request.body = "short"
        XCTAssertTrue(show(request)?.attributes("audio").first?["src"]?.hasPrefix("ms-appx:///") == true)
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
