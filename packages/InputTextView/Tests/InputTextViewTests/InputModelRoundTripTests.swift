import Foundation
import InputView
import FoundationUtils; import Colors
import TelegramCore
import XCTest
@testable import InputTextView

final class InputModelRoundTripTests: InputEditorTestCase {
    private static let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(77))
    private static let date = MessageTextEntityType.FormattedDate(format: .full(timeFormat: .short, dateFormat: .short, dayOfWeek: false), date: 1_700_000_000)

    private struct Sample {
        let name: String
        let text: String
        let entities: [MessageTextEntity]
    }

    private func utf16(_ text: String, _ part: String, from: Int = 0) -> Range<Int> {
        let ns = text as NSString
        let found = ns.range(of: part, options: [], range: NSMakeRange(from, ns.length - from))
        precondition(found.location != NSNotFound, part)
        return found.location ..< NSMaxRange(found)
    }

    private var samples: [Sample] {
        var result: [Sample] = []
        let latin = "Hello bold italic code world\nsecond line"
        let kinds: [(String, MessageTextEntityType)] = [
            ("bold", .Bold), ("italic", .Italic), ("code", .Code), ("pre", .Pre(language: "swift")), ("prePlain", .Pre(language: nil)),
            ("mention", .TextMention(peerId: Self.peer)), ("url", .TextUrl(url: "https://telegram.org")), ("strike", .Strikethrough),
            ("spoiler", .Spoiler), ("underline", .Underline), ("emoji", .CustomEmoji(stickerPack: nil, fileId: 5_000_000_001)),
            ("quote", .BlockQuote(isCollapsed: false)), ("collapsedQuote", .BlockQuote(isCollapsed: true)), ("date", Self.date)
        ]
        for (name, type) in kinds {
            let range: Range<Int>
            if case .BlockQuote = type {
                range = utf16(latin, "Hello bold italic code world")
            } else {
                range = utf16(latin, "bold italic")
            }
            result.append(Sample(name: name, text: latin, entities: [MessageTextEntity(range: range, type: type)]))
        }
        result.append(Sample(name: "nested", text: latin, entities: [
            MessageTextEntity(range: utf16(latin, "Hello bold italic"), type: .Bold),
            MessageTextEntity(range: utf16(latin, "bold italic code"), type: .Italic),
            MessageTextEntity(range: utf16(latin, "italic"), type: .Underline),
            MessageTextEntity(range: utf16(latin, "code world"), type: .Strikethrough),
            MessageTextEntity(range: utf16(latin, "world"), type: .TextUrl(url: "https://t.me")),
            MessageTextEntity(range: utf16(latin, "second"), type: .Spoiler),
            MessageTextEntity(range: 0 ..< (latin as NSString).length, type: .BlockQuote(isCollapsed: false))
        ]))
        let rtl = "שלום עולם مرحبا بالعالم"
        result.append(Sample(name: "rtl", text: rtl, entities: [
            MessageTextEntity(range: utf16(rtl, "עולם"), type: .Bold),
            MessageTextEntity(range: utf16(rtl, "مرحبا"), type: .Italic),
            MessageTextEntity(range: utf16(rtl, "بالعالم"), type: .TextMention(peerId: Self.peer))
        ]))
        let emoji = "Hi 👨‍👩‍👧‍👦 and 🇦🇪 then 👍🏽 e\u{301} 😀 end"
        result.append(Sample(name: "emojiSequences", text: emoji, entities: [
            MessageTextEntity(range: utf16(emoji, "👨‍👩‍👧‍👦"), type: .Bold),
            MessageTextEntity(range: utf16(emoji, "🇦🇪 then"), type: .Italic),
            MessageTextEntity(range: utf16(emoji, "👍🏽"), type: .Spoiler),
            MessageTextEntity(range: utf16(emoji, "e\u{301}"), type: .Underline),
            MessageTextEntity(range: utf16(emoji, "😀"), type: .CustomEmoji(stickerPack: nil, fileId: 5_000_000_002))
        ]))
        let twoQuotes = "first quote\nsecond quote"
        result.append(Sample(name: "adjacentQuotes", text: twoQuotes, entities: [
            MessageTextEntity(range: utf16(twoQuotes, "first quote"), type: .BlockQuote(isCollapsed: false)),
            MessageTextEntity(range: utf16(twoQuotes, "second quote"), type: .BlockQuote(isCollapsed: true))
        ]))
        let emojis = "😀😀😀"
        result.append(Sample(name: "adjacentCustomEmoji", text: emojis, entities: [
            MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 1)),
            MessageTextEntity(range: 2 ..< 4, type: .CustomEmoji(stickerPack: nil, fileId: 1)),
            MessageTextEntity(range: 4 ..< 6, type: .CustomEmoji(stickerPack: nil, fileId: 2))
        ]))
        return result
    }

    private func key(_ entities: [MessageTextEntity]) -> [String] {
        var merged: [(range: Range<Int>, type: String, joins: Bool)] = []
        for entity in entities.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            var type = "\(entity.type)"
            if case .Pre(language: "") = entity.type {
                type = "\(MessageTextEntityType.Pre(language: nil))"
            }
            let joins: Bool
            switch entity.type {
            case .BlockQuote, .CustomEmoji: joins = false
            default: joins = true
            }
            if joins, let index = merged.lastIndex(where: { $0.type == type && $0.range.upperBound >= entity.range.lowerBound }) {
                merged[index].range = merged[index].range.lowerBound ..< max(merged[index].range.upperBound, entity.range.upperBound)
            } else {
                merged.append((entity.range, type, joins))
            }
        }
        return merged.map { "\($0.range) \($0.type)" }.sorted()
    }

    private func draft(_ sample: Sample) -> ChatTextInputState {
        let attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: sample.entities))
        let end = (sample.text as NSString).length
        return ChatTextInputState(inputText: sample.text, selectionRange: end ..< end, attributes: attributes)
    }

    func testEntitiesSurviveTheModelAndTheEditorStorage() {
        for sample in samples {
            let draft = self.draft(sample)
            XCTAssertEqual(key(draft.messageTextEntities([])), key(sample.entities), sample.name)

            let model = draft.textInputState()
            XCTAssertEqual(model.string, sample.text, sample.name)
            XCTAssertEqual(key(model.textInputState().messageTextEntities([])), key(sample.entities), sample.name)

            let editor = InputEditingSession(size: CGSize(width: 400, height: 200))
            editor.set(draft)
            XCTAssertEqual(editor.string(), sample.text, sample.name)
            let live = editor.inputTextState
            XCTAssertEqual(live.string, sample.text, sample.name)
            XCTAssertEqual(live.selectionRange, draft.selectionRange, sample.name)
            XCTAssertEqual(live, editor.interactions.presentation, sample.name)
            XCTAssertEqual(key(live.textInputState().messageTextEntities([])), key(sample.entities), sample.name)
        }
    }

    func testDraftsSurviveCodingWithEveryEntityKind() throws {
        for sample in samples {
            let draft = self.draft(sample).excludingAnalytics
            let data = try JSONEncoder().encode(draft)
            let decoded = try JSONDecoder().decode(ChatTextInputState.self, from: data)
            XCTAssertEqual(decoded.inputText, draft.inputText, sample.name)
            XCTAssertEqual(decoded.selectionRange, draft.selectionRange, sample.name)
            XCTAssertTrue(decoded.hasExcludedAnalytics, sample.name)
            XCTAssertEqual(key(decoded.messageTextEntities([])), key(sample.entities), sample.name)

            let editor = InputEditingSession(size: CGSize(width: 400, height: 200))
            editor.set(decoded)
            let restored = editor.inputTextState.textInputState()
            XCTAssertTrue(restored.hasExcludedAnalytics, sample.name)
            XCTAssertEqual(key(restored.messageTextEntities([])), key(sample.entities), sample.name)
        }
    }

    func testEditingInsideTheEditorKeepsEntitiesAroundTheEdit() {
        let text = "Hello bold world"
        let sample = Sample(name: "typing", text: text, entities: [
            MessageTextEntity(range: utf16(text, "bold"), type: .Bold),
            MessageTextEntity(range: utf16(text, "world"), type: .TextUrl(url: "https://t.me"))
        ])
        let editor = InputEditingSession(size: CGSize(width: 400, height: 200))
        editor.set(draft(sample))
        editor.inputView.setSelectedRange(NSMakeRange(0, 0))
        editor.inputView.insertText("Oh ", replacementRange: NSMakeRange(0, 0))
        let state = editor.interactions.presentation
        XCTAssertEqual(state.string, "Oh " + text)
        XCTAssertEqual(state.selectionRange, 3 ..< 3)
        XCTAssertEqual(key(state.textInputState().messageTextEntities([])), key([
            MessageTextEntity(range: 9 ..< 13, type: .Bold),
            MessageTextEntity(range: 14 ..< 19, type: .TextUrl(url: "https://t.me"))
        ]))
    }

    private func entities(_ state: Updated_ChatTextInputState) -> [String] {
        key(state.textInputState().messageTextEntities([]))
    }

    private func editor(_ text: String, _ entities: [MessageTextEntity], selection: Range<Int>) -> InputEditingSession {
        let editor = InputEditingSession(size: CGSize(width: 400, height: 200))
        let attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities))
        editor.set(ChatTextInputState(inputText: text, selectionRange: selection, attributes: attributes))
        return editor
    }

    func testFormattingCommandsProduceTheSameEntities() {
        let text = "one two three"
        let two = utf16(text, "two")
        let editor = self.editor(text, [MessageTextEntity(range: utf16(text, "one two"), type: .Italic)], selection: two)
        editor.inputApplyTransform(.attribute(.bold))
        XCTAssertEqual(entities(editor.interactions.presentation), key([
            MessageTextEntity(range: two, type: .Bold), MessageTextEntity(range: 0 ..< 7, type: .Italic)
        ]))
        XCTAssertEqual(editor.interactions.presentation.selectionRange, two)
        editor.inputApplyTransform(.attribute(.bold))
        XCTAssertEqual(entities(editor.interactions.presentation), key([MessageTextEntity(range: 0 ..< 7, type: .Italic)]))

        editor.inputApplyTransform(.attribute(.code))
        editor.inputApplyTransform(.attribute(.spoiler))
        editor.inputApplyTransform(.attribute(.strikethrough))
        editor.inputApplyTransform(.attribute(.underline))
        XCTAssertEqual(entities(editor.interactions.presentation), key([
            MessageTextEntity(range: 0 ..< 7, type: .Italic), MessageTextEntity(range: two, type: .Code),
            MessageTextEntity(range: two, type: .Spoiler), MessageTextEntity(range: two, type: .Strikethrough),
            MessageTextEntity(range: two, type: .Underline)
        ]))

        editor.inputApplyTransform(.clear)
        XCTAssertEqual(entities(editor.interactions.presentation), key([
            MessageTextEntity(range: 0 ..< 4, type: .Italic)
        ]))
        XCTAssertEqual(editor.string(), text)
    }

    func testQuoteCommandInsertsLineBreaksAndToggles() {
        let text = "one two three"
        let editor = self.editor(text, [], selection: utf16(text, "two"))
        editor.inputApplyTransform(.attribute(.quote))
        let quoted = editor.interactions.presentation
        XCTAssertEqual(quoted.string, "one \ntwo\n three")
        XCTAssertEqual(quoted.selectionRange, 5 ..< 8)
        XCTAssertEqual(entities(quoted), key([MessageTextEntity(range: 5 ..< 8, type: .BlockQuote(isCollapsed: false))]))

        editor.inputApplyTransform(.toggleQuote(TextInputTextQuoteAttribute(collapsed: false), NSMakeRange(5, 3)))
        XCTAssertEqual(entities(editor.interactions.presentation), key([MessageTextEntity(range: 5 ..< 8, type: .BlockQuote(isCollapsed: true))]))
        XCTAssertEqual(editor.interactions.presentation.selectionRange, 5 ..< 8)

        editor.inputApplyTransform(.attribute(.quote))
        XCTAssertEqual(entities(editor.interactions.presentation), [])
        XCTAssertEqual(editor.string(), "one \ntwo\n three")
    }

    func testReplacingTheSelectionKeepsOuterEntitiesAndExclusions() {
        let text = "keep this text"
        let editor = self.editor(text, [
            MessageTextEntity(range: 0 ..< (text as NSString).length, type: .Bold),
            MessageTextEntity(range: utf16(text, "text"), type: .Italic)
        ], selection: utf16(text, "this"))
        editor.insertText(Updated_ChatTextInputState(string: "that one"))
        let state = editor.interactions.presentation
        XCTAssertEqual(state.string, "keep that one text")
        XCTAssertEqual(state.selectionRange, 13 ..< 13)
        XCTAssertEqual(entities(state), key([
            MessageTextEntity(range: 0 ..< 5, type: .Bold), MessageTextEntity(range: 13 ..< 18, type: .Bold),
            MessageTextEntity(range: 14 ..< 18, type: .Italic)
        ]))

        let excluded = ChatTextInputState(inputText: "secret word", selectionRange: 0 ..< 0, attributes: [.analyticsExcluded(0 ..< 6)])
        let replaced = chatTextInputReplaceSelectedText(excluded.textInputState(), selectionRange: 0 ..< 6, text: Updated_ChatTextInputState(string: "public"))
        XCTAssertEqual(replaced.string, "public word")
        XCTAssertTrue(replaced.textInputState().hasExcludedAnalytics)
    }

    func testLinkAndDateCommandsReplaceTheirRanges() {
        let text = "see docs now"
        let docs = utf16(text, "docs")
        let state = ChatTextInputState(inputText: text, selectionRange: docs, attributes: [.underline(0 ..< 12)]).textInputState()
        let linked = chatTextInputAddLinkAttribute(state, selectionRange: docs, url: "https://core.telegram.org", text: "the docs")
        XCTAssertEqual(linked.string, "see the docs now")
        XCTAssertEqual(linked.selectionRange, 4 ..< 12)
        XCTAssertEqual(entities(linked), key([
            MessageTextEntity(range: 0 ..< 4, type: .Underline), MessageTextEntity(range: 12 ..< 16, type: .Underline),
            MessageTextEntity(range: 4 ..< 12, type: .TextUrl(url: "https://core.telegram.org"))
        ]))
        let editor = TextView_Interactions(presentation: linked)
        let label = linked.fragment(in: linked.selectionRange)
        editor.applyLink(nil, text: label.string, in: linked.selectionRange, original: label)
        XCTAssertEqual(entities(editor.presentation), key([
            MessageTextEntity(range: 0 ..< 4, type: .Underline), MessageTextEntity(range: 12 ..< 16, type: .Underline)
        ]))

        for draft in [editor.presentation, linked.adding(.bold(4 ..< 7))] {
            let field = TextView_Interactions(presentation: draft)
            field.applyLink(nil, text: "the guide", in: linked.selectionRange, original: draft.fragment(in: linked.selectionRange))
            XCTAssertEqual(field.presentation.string, "see the guide now")
            XCTAssertTrue(field.presentation.fragment(in: 4 ..< 13).attributes.isEmpty)
        }

        let dated = chatTextInputAddDateAttribute(state, selectionRange: docs, date: 1_700_000_000)
        let redated = chatTextInputAddDateAttribute(dated, selectionRange: docs, date: 1_700_000_000)
        XCTAssertEqual(entities(redated), key([
            MessageTextEntity(range: 0 ..< 12, type: .Underline), MessageTextEntity(range: docs, type: Self.date)
        ]))
    }
}
