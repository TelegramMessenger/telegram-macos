import Foundation
import TelegramCore
import XCTest
@testable import ChatInputText

final class ComposerDraftEqualityTests: XCTestCase {
    func testEquivalentSpellingsDoNotShareUTF16Offsets() {
        for (first, second) in [("éZ", "e\u{301}Z"), ("éze\u{301}", "e\u{301}zé")] {
            XCTAssertEqual(first, second)
            let a = ChatTextInputState(inputText: first, selectionRange: 0 ..< 0, attributes: [])
            let b = ChatTextInputState(inputText: second, selectionRange: 0 ..< 0, attributes: [])
            XCTAssertNotEqual(a, b)
            XCTAssertNotEqual(a.textInputState(), b.textInputState())
            XCTAssertEqual(a.textInputState(), a.textInputState())
        }
    }

    private let formats: [MessageTextEntityType.DateTimeFormat?] = [
        nil, .relative, .full(timeFormat: nil, dateFormat: .short, dayOfWeek: false), .full(timeFormat: .long, dateFormat: nil, dayOfWeek: false),
        .full(timeFormat: .short, dateFormat: .long, dayOfWeek: true), .dateAndTime
    ]

    private func message(_ text: String, _ format: MessageTextEntityType.DateTimeFormat?) -> (entities: [MessageTextEntity], state: ChatTextInputState) {
        let length = text.utf16.count, entities = [MessageTextEntity(range: 0 ..< length, type: .FormattedDate(format: format, date: 1_700_000_000))]
        return (entities, ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities))))
    }

    func testAnEditedMessageKeepsTheFormatOfItsDates() throws {
        for format in formats {
            let (entities, state) = message("tomorrow", format), length = state.inputText.utf16.count
            XCTAssertEqual(state.messageTextEntities([]), entities)
            XCTAssertEqual(state.subInputState(from: NSRange(location: 0, length: length)).messageTextEntities([]), entities)
            XCTAssertEqual(try JSONDecoder().decode(ChatTextInputState.self, from: JSONEncoder().encode(state)).messageTextEntities([]), entities)
            XCTAssertEqual(chatTextAttributes(from: chatInputStateText(state.inputText, attributes: state.attributes)), state.attributes)
            let typed = state.textInputState().replacing(0 ..< 0, with: Updated_ChatTextInputState(string: "See you "))
            XCTAssertEqual(typed.textInputState().messageTextEntities([]), [MessageTextEntity(range: 8 ..< 8 + length, type: entities[0].type)])
        }
    }

    func testTouchingDatesOfDifferentFormatsStayApart() {
        let attributes = formats.enumerated().map { ChatTextInputAttribute.date($0 * 2 ..< $0 * 2 + 2, 1_700_000_000, format: $1) }
        XCTAssertEqual(Updated_ChatTextInputState(string: "aabbccddeeff", attributes: attributes).attributes, attributes)
        XCTAssertEqual(chatTextAttributes(from: chatInputStateText("aabbccddeeff", attributes: attributes)), attributes)
    }

    private let touching: [ChatTextInputAttribute] = [
        .uid(4 ..< 6, 7), .uid(6 ..< 8, 8), .url(0 ..< 2, "https://telegram.org/faq"), .url(2 ..< 4, "https://core.telegram.org/api"),
        .animated(12 ..< 14, "0", 9, nil, nil), .animated(14 ..< 16, "1", 10, nil, nil), .date(8 ..< 10, 5), .date(10 ..< 12, 6), .quote(16 ..< 18, true), .quote(18 ..< 20, false),
    ]

    func testTouchingLinksMentionsDatesEmojiAndQuotesStayApart() {
        let text = "aabbccddeeffgghhiijj", state = Updated_ChatTextInputState(string: text, attributes: touching)
        XCTAssertEqual(state.attributes, touching)
        XCTAssertEqual(state.textInputState().messageTextEntities([]).map(\.range).sorted { $0.lowerBound < $1.lowerBound }, (0 ..< 10).map { $0 * 2 ..< $0 * 2 + 2 })
        XCTAssertEqual(Updated_ChatTextInputState(string: text, attributes: chatTextAttributes(from: chatInputStateText(text, attributes: touching))), state)
    }

    func testFoundationCanCompareEveryStoredValue() {
        var keys: Set<NSAttributedString.Key> = []
        chatInputStateText("aabbccddeeffgghhiijj", attributes: touching).enumerateAttributes(in: NSRange(location: 0, length: 20)) { attributes, _, _ in
            for (key, value) in attributes {
                keys.insert(key)
                #if !canImport(ObjectiveC)
                XCTAssertEqual((value as? NSArray)?.count, 1, key.rawValue)
                #endif
            }
        }
        XCTAssertEqual(keys, [TextInputAttributes.textUrl, TextInputAttributes.textMention, TextInputAttributes.formattedDate, TextInputAttributes.customEmoji, TextInputAttributes.quote])
    }

    func testADateOfAnOlderDraftHasDateAndTime() throws {
        let draft = Data(#"{"t":"tomorrow","s0":0,"s1":0,"t.a":[{"_rawValue":11,"start":0,"end":8,"date":1700000000}]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ChatTextInputState.self, from: draft).attributes.first, .date(0 ..< 8, 1_700_000_000, format: .dateAndTime))
    }

    func testADateInAnEditedMessageIsNotFoundAgain() {
        let key = "AutomaticDateDetectionEnabled1TGGrowingTextView", before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.set(true, forKey: key)
        for format in formats {
            let (entities, state) = message("in 5 minutes", format)
            XCTAssertEqual(state.messageTextEntities([], extractDates: true), entities)
        }
        let added = ChatTextInputState(inputText: "in 5 minutes, not in 10 minutes", selectionRange: 0 ..< 0, attributes: [.date(0 ..< 12, 1_700_000_000, format: .relative)])
        XCTAssertEqual(added.messageTextEntities([], extractDates: true).map(\.range), [0 ..< 12, 18 ..< 31])
    }
}
