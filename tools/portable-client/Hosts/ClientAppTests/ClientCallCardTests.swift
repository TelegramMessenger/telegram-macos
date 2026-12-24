@testable import ClientApp
import Foundation
import LoomCompiler
import LoomCore
import PlatformServices
import Postbox
import TelegramCore
import XCTest

final class ClientCallCardTests: XCTestCase {
    private func phone(_ seconds: Int32?, _ reason: PhoneCallDiscardReason, video: Bool = false) -> TelegramMediaActionType { .phoneCall(callId: 1, discardReason: reason, duration: seconds, isVideo: video) }
    private func group(_ seconds: Int32?, _ flags: TelegramMediaActionType.ConferenceCall.Flags = []) -> TelegramMediaActionType { .conferenceCall(.init(callId: 1, duration: seconds, flags: flags, otherParticipants: [])) }

    private func card(_ action: TelegramMediaActionType, incoming: Bool = true, age: Int32 = 60) throws -> [String] {
        let peer = SamplePeers.user(2), message = SamplePeers.service(action, in: peer, by: peer)
        let events = try SamplePeers.labels().events
        let card = try XCTUnwrap(ClientCallCard(incoming ? message : message.withUpdatedFlags([]), events, incoming: incoming, now: message.timestamp + age))
        return [card.title.text, card.subtitle.text] + card.marks.map { $0.name.replacingOccurrences(of: "theme:Icon_", with: "").replacingOccurrences(of: ":palette.", with: " ") } + [card.canCall ? "call" : ""]
    }

    func testACardSaysWhatTheCallWas() throws {
        XCTAssertEqual(try card(phone(312, .hangup)), ["Incoming Call", "5 min", "callNavigationHeader textBubble_incoming", "MessageCallOutgoing greenBubble_outgoing", "call"])
        XCTAssertEqual(try card(phone(45, .hangup), incoming: false), ["Outgoing Call", "45 sec", "callNavigationHeader textBubble_outgoing", "MessageCallOutgoing greenBubble_outgoing", "call"])
        XCTAssertEqual(try card(phone(nil, .missed)), ["Incoming Call", "Missed", "callNavigationHeader textBubble_incoming", "MessageCallIncoming redBubble_incoming", "call"])
        XCTAssertEqual(try card(phone(nil, .missed), incoming: false), ["Outgoing Call", "Canceled", "callNavigationHeader textBubble_outgoing", "MessageCallOutgoing redBubble_outgoing", "call"])
        XCTAssertEqual(try card(phone(60, .hangup, video: true)), ["Incoming Video Call", "1 min", "VideoCall textBubble_incoming", "MessageCallOutgoing greenBubble_outgoing", "call"])
        XCTAssertEqual(try card(group(nil), age: 5).first, "Incoming Group Call")
        XCTAssertEqual(try card(group(nil), age: 5).last, "call")
        XCTAssertEqual(try card(group(600)).suffix(1), [""])
        XCTAssertEqual(try card(group(nil, .isMissed)).first, "Declined Group Call")
        XCTAssertEqual(try card(group(nil)).first, "Missed Group Call")
    }

    func testIconsAndTimeStandWhereTheMacPutsThem() throws {
        let sample = try SampleApp(self), account = sample.account, pictures = ClientPictures(account), labels = try SamplePeers.labels(), screen = try XCTUnwrap(sample.app.screens["chats"]), peer = SamplePeers.user(2)
        let bubble = ClientBubble(screen: screen, labels: labels, account: account.peerId, width: 592, media: ClientMedia(account, engine: TelegramEngine(account: account), pictures: pictures), avatars: ClientAvatars(labels, pictures: pictures))
        func fields(_ message: Message) throws -> [String: Value] {
            try XCTUnwrap(bubble.row(MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)), previous: nil, next: nil).data.fields)
        }
        func number(_ fields: [String: Value]?, _ key: String) throws -> Double { try XCTUnwrap(fields?[key]?.asDouble) }
        let message = SamplePeers.service(phone(312, .hangup), in: peer, by: peer), card = try XCTUnwrap(ClientCallCard(message, labels.events, incoming: true))
        XCTAssertEqual(card.marks.map(\.frame), [CGRect(x: 0, y: 3, width: 30, height: 30), CGRect(x: 46, y: 23, width: 9, height: 9)])
        let call = try fields(message), text = try fields(message.withUpdatedMedia([]).withUpdatedText("Good evening"))
        XCTAssertEqual(try number(call, "dx") - number(call["blocks"]?.asList?.last?.fields, "x"), 10)
        XCTAssertEqual(try number(call, "y") + number(call, "h") - number(call, "dy"), try number(text, "y") + number(text, "h") - number(text, "dy"))
    }

    func testAPressSaysThatCallsAreUnavailableWithoutTheEngine() throws {
        try XCTSkipUnless(ClientCallEngines.versions.isEmpty)
        let sample = try SampleApp(self, opensSettings: false)
        sample.app.main?.open(SamplePeers.id(5))
        try sample.settle("card") { sample.shows("Canceled") }
        XCTAssertTrue(sample.shows("Outgoing Call"))
        try sample.tap("Canceled")
        try sample.settle("notice") { sample.dialog == "Unavailable" }
        try sample.tap("primary")
        sample.app.main?.open(SamplePeers.id(6))
        try sample.settle("ended group call") { sample.shows("Missed Group Call") }
        try sample.tap("Missed Group Call")
        sample.draw(5)
        XCTAssertEqual(sample.dialog, "")
    }

    func testAJumpToACallLightsUpTheCard() throws {
        let sample = try SampleApp(self, opensSettings: false), peer = SamplePeers.id(2)
        let call = try XCTUnwrap(first(sample.account.postbox.transaction { transaction -> Message? in
            var found: Message?
            transaction.withAllMessages(peerId: peer) { if ClientCallCard.handles($0) { found = $0 }; return found == nil }
            return found
        }) ?? nil)
        sample.app.main?.open(PeerAndThreadId(peerId: peer, threadId: nil), message: call.id)
        func lit() -> [String] { sample.app.screens["history"]?.value("ix").fields?.filter { $0.value.fields?["mh"] != nil }.map(\.key) ?? [] }
        try sample.settle("a highlight") { !lit().isEmpty }
        XCTAssertEqual(lit(), ["\(call.stableId)"])
        try sample.settle("card") { sample.shows("Outgoing Call") }
        try sample.settle("no highlight") { lit().isEmpty }
    }

    func testAnOldDateFollowsTheLanguage() throws {
        for (language, date) in [("en-US", "3/5/24"), ("en-GB", "5/03/24"), ("de-DE", "5.03.24"), ("ru-RU", "5.03.24"), ("nl-NL", "5-03-24")] {
            let labels = try SamplePeers.labels(language)
            XCTAssertEqual(labels.brief(Int32(1_709_640_000)), date, language)
            XCTAssertEqual(labels.presence(TelegramUserPresence(status: .present(until: 1_709_640_000), lastActivity: 0)), "last seen 5.03.24", language)
        }
    }

    func testDocumentsWriteTheClockAndDatesOfTheSystemLanguage() throws {
        let source = "state output = nil\non read(locale) { output = [shortTime(14, 21, locale), formatDatePattern(1709640000, datePattern(\"MdY\", locale), locale)] }\nSpacer()\n"
        let strings = try Environment(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized)
        let document = LoomDocumentEvaluator(id: "dates", document: try LoomCompiler.compile(source), environment: { strings }, libraries: .standard, trust: .app, memoizePureResults: 0)
        func read(_ locale: Value) -> [String] { document.value("read", [locale], slot: "output")?.asList?.compactMap { $0.asString } ?? [] }
        XCTAssertEqual(read(.null), read(.string(SystemLanguage.current.documents.identifier)))
        XCTAssertEqual(read(.null).first, "14:21")
        for (language, date) in [("en-US", "3/5/2024"), ("de-DE", "5.3.2024"), ("ru-RU", "05.03.2024")] {
            XCTAssertEqual(read(.string(SystemLanguage(preferred: [language]).documents.identifier)), ["14:21", date], language)
        }
    }

    func testAPlayButtonIsRoundAndHasNoBoxBehindIt() throws {
        let sample = try SampleApp(self, opensSettings: false)
        sample.app.main?.open(SamplePeers.id(4))
        var button: Element?
        try sample.settle("play button") {
            sample.app.screens["history"]?.root.forEachDescendant { if $0.kind == .radialProgress { button = $0 } }
            return button != nil
        }
        let look = Look(try XCTUnwrap(button), try Palette(file: nil, name: "Day"), 0)
        guard case .none = look.surface else { return XCTFail("a box behind the circle") }
    }
}
