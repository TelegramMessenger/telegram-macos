@testable import ClientApp
import Foundation
import Postbox
import TelegramCore
import XCTest

final class ClientFormattingTests: XCTestCase {
    func testParsesInlineAndFencedMarkdownAndLeavesPlainSyntaxAlone() {
        let parsed = ClientFormatting.parse("**Sunday** at __eight__ ~~never~~ ||secret|| `code`")
        XCTAssertEqual(parsed.text, "Sunday at eight never secret code")
        XCTAssertEqual(parsed.entities, [
            MessageTextEntity(range: 0 ..< 6, type: .Bold),
            MessageTextEntity(range: 10 ..< 15, type: .Italic),
            MessageTextEntity(range: 16 ..< 21, type: .Strikethrough),
            MessageTextEntity(range: 22 ..< 28, type: .Spoiler),
            MessageTextEntity(range: 29 ..< 33, type: .Code),
        ])

        let fenced = ClientFormatting.parse("```swift\nlet x = 1\n```")
        XCTAssertEqual(fenced.text, "let x = 1\n")
        XCTAssertEqual(fenced.entities, [MessageTextEntity(range: 0 ..< 10, type: .Pre(language: "swift"))])

        let untouched = ClientFormatting.parse("snake__case__name and 2 ** 3")
        XCTAssertEqual(untouched.text, "snake__case__name and 2 ** 3")
        XCTAssertEqual(untouched.entities, [])
    }

    func testCodeFencesAcceptWindowsLineEndings() {
        let cases: [(String, String?)] = [("swift", "swift"), ("", nil)]
        for ending in ["\n", "\r\n"] {
            for (marker, language) in cases {
                let code = "let x = 1" + ending
                let first = code.utf16.count
                let formatted = ClientFormatting.parse("```" + marker + ending + code + "``` **next**")
                XCTAssertEqual(formatted.text, code + " next")
                XCTAssertEqual(formatted.entities, [
                    MessageTextEntity(range: 0 ..< first, type: .Pre(language: language)),
                    MessageTextEntity(range: first + 1 ..< first + 5, type: .Bold),
                ])
            }
        }
    }

    func testPreservesAndShiftsCarriedEntitiesWhenEditingWithMarkdown() {
        let original = "Hello world!"
        let existing = [MessageTextEntity(range: 6 ..< 11, type: .Underline)]
        let edited = "**Hello** world!"
        let carried = ClientMain.carried(existing, from: original, to: edited)
        let formatted = ClientFormatting.parse(edited, existing: carried)
        XCTAssertEqual(formatted.text, "Hello world!")
        XCTAssertEqual(formatted.entities, [
            MessageTextEntity(range: 0 ..< 5, type: .Bold),
            MessageTextEntity(range: 6 ..< 11, type: .Underline),
        ])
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
