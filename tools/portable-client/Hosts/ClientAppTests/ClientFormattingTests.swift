@testable import ClientApp
import Foundation
import Postbox
import TelegramCore
import XCTest

final class ClientFormattingTests: XCTestCase {
    func testParsesInlineAndFencedMarkdownAndLeavesPlainSyntaxAlone() {
        let parsed = Updated_ChatTextInputState(string: "**Sunday** at __eight__ ~~never~~ ||secret|| `code`").formatted
        XCTAssertEqual(parsed.text, "Sunday at eight never secret code")
        XCTAssertEqual(parsed.entities, [
            MessageTextEntity(range: 0 ..< 6, type: .Bold),
            MessageTextEntity(range: 10 ..< 15, type: .Italic),
            MessageTextEntity(range: 16 ..< 21, type: .Strikethrough),
            MessageTextEntity(range: 22 ..< 28, type: .Spoiler),
            MessageTextEntity(range: 29 ..< 33, type: .Code),
        ])

        let fenced = Updated_ChatTextInputState(string: "```swift\nlet x = 1\n```").formatted
        XCTAssertEqual(fenced.text, "let x = 1")
        XCTAssertEqual(fenced.entities, [MessageTextEntity(range: 0 ..< 9, type: .Pre(language: "swift"))])

        let untouched = Updated_ChatTextInputState(string: "snake__case__name and 2 ** 3").formatted
        XCTAssertEqual(untouched.text, "snake__case__name and 2 ** 3")
        XCTAssertEqual(untouched.entities, [])
    }

    func testACodeBlockMayStartWithAnEmoji() {
        for (text, code) in [("```🚀 deploy```", "🚀 deploy"), ("```\n🚀 deploy\n```", "🚀 deploy"), ("```🚀```", "🚀")] {
            let block = Updated_ChatTextInputState(string: text).formatted
            XCTAssertEqual(block.text, code)
            XCTAssertEqual(block.entities, [MessageTextEntity(range: 0 ..< code.utf16.count, type: .Pre(language: ""))])
        }
    }

    func testMarkdownKeepsTheFormattingAroundIt() {
        let input = Updated_ChatTextInputState(string: "**Hello** world!", attributes: [.underline(10 ..< 15)])
        XCTAssertEqual(input.formatted, ClientFormattedText(text: "Hello world!", entities: [
            MessageTextEntity(range: 0 ..< 5, type: .Bold),
            MessageTextEntity(range: 6 ..< 11, type: .Underline),
        ]))
    }

    func testSpacesAroundTheMessageMoveItsFormatting() {
        let input = Updated_ChatTextInputState(string: " \n bold\n", attributes: [.bold(3 ..< 7)])
        XCTAssertEqual(input.formatted, ClientFormattedText(text: "bold", entities: [MessageTextEntity(range: 0 ..< 4, type: .Bold)]))
    }

    private func dates(_ input: Updated_ChatTextInputState, on: Bool = true) -> [String] {
        let before = ClientComposer.findsDates
        ClientComposer.findsDates = on
        defer { ClientComposer.findsDates = before }
        let formatted = input.formatted(dates: true)
        return formatted.entities.compactMap { if case .FormattedDate = $0.type { (formatted.text as NSString).substring(with: NSRange($0.range)) } else { nil } }
    }

    func testDatesWithATimeAreFoundOnlyWhenTheSettingIsOn() {
        let input = Updated_ChatTextInputState(string: "See you tomorrow at 18:30, Ada")
        XCTAssertEqual(dates(input), ["tomorrow at 18:30"])
        XCTAssertEqual(dates(input, on: false), [])
        XCTAssertEqual(input.formatted.entities, [])
    }

    func testDatesKeepTheFormattingAroundThem() {
        let text = "tomorrow at 18:30"
        XCTAssertEqual(dates(Updated_ChatTextInputState(string: text, attributes: [.bold(0 ..< 17)])), [text])
        XCTAssertEqual(dates(Updated_ChatTextInputState(string: "`\(text)`")), [])
        let link = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 17, type: .TextUrl(url: "https://telegram.org"))]))
        XCTAssertEqual(dates(Updated_ChatTextInputState(string: text, attributes: link)), [])
    }

    func testADateThatIsAlreadyInTheMessageStaysAsItIs() {
        let entity = MessageTextEntity(range: 0 ..< 17, type: .FormattedDate(format: .full(timeFormat: .short, dateFormat: .short, dayOfWeek: false), date: 1_700_000_000))
        let input = Updated_ChatTextInputState(string: "tomorrow at 18:30", attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: [entity])))
        let before = ClientComposer.findsDates
        ClientComposer.findsDates = true
        defer { ClientComposer.findsDates = before }
        XCTAssertEqual(input.formatted(dates: true).entities, input.formatted.entities)
        XCTAssertEqual(input.formatted.entities.count, 1)
    }

    func testDatesFollowTheLanguage() {
        for (language, text) in [("fr-FR", "demain à 18h30"), ("de", "morgen um 18:30"), ("uk", "завтра о 18:30"), ("ru", "завтра в 18:30"), ("fr", "tomorrow at 18:30")] {
            XCTAssertEqual(ClientDateWords(language: language).dates(in: text).map(\.range), [0 ..< text.utf16.count], text)
        }
    }

    func testSplitsLongMessageAtParagraphLineSpaceAndNeverInsideEmoji() {
        let para = String(repeating: "a", count: 3000) + "\n\n" + String(repeating: "b", count: 2000)
        let paraParts = ClientFormatting.split(ClientFormattedText(text: para, entities: [
            MessageTextEntity(range: 0 ..< 10, type: .Bold),
            MessageTextEntity(range: 3002 ..< 3012, type: .Italic),
        ]), limit: 4096)
        XCTAssertEqual(paraParts.count, 2)
        XCTAssertEqual(paraParts[0].text.utf16.count, 3000)
        XCTAssertEqual(paraParts[0].entities, [MessageTextEntity(range: 0 ..< 10, type: .Bold)])
        XCTAssertEqual(paraParts[1].text.utf16.count, 2000)
        XCTAssertEqual(paraParts[1].entities, [MessageTextEntity(range: 0 ..< 10, type: .Italic)])

        let emoji = "👨‍👩‍👧‍👦"
        let emojiStream = String(repeating: emoji, count: 500)
        let emojiParts = ClientFormatting.split(ClientFormattedText(text: emojiStream, entities: []), limit: 4096)
        XCTAssertGreaterThan(emojiParts.count, 1)
        for part in emojiParts {
            XCTAssertLessThanOrEqual(part.text.utf16.count, 4096)
            XCTAssertTrue(part.text.allSatisfy { String($0) == emoji })
        }
        XCTAssertEqual(emojiParts.map(\.text).joined(), emojiStream)
    }

    func testSplitsEntitySpanningBoundaryCleanlyAcrossChunks() {
        let text = String(repeating: "x", count: 30) + " " + String(repeating: "y", count: 30)
        let spanning = MessageTextEntity(range: 20 ..< 40, type: .Bold)
        let parts = ClientFormatting.split(ClientFormattedText(text: text, entities: [spanning]), limit: 40)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0].text, String(repeating: "x", count: 30))
        XCTAssertEqual(parts[0].entities, [MessageTextEntity(range: 20 ..< 30, type: .Bold)])
        XCTAssertEqual(parts[1].text, String(repeating: "y", count: 30))
        XCTAssertEqual(parts[1].entities, [MessageTextEntity(range: 0 ..< 9, type: .Bold)])
    }
}
