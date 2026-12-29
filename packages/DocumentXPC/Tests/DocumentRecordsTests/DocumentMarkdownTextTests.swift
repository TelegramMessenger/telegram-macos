import DocumentRecords
import Foundation
import XCTest

final class DocumentMarkdownTextTests: XCTestCase {
    private typealias Component = DocumentMarkdownText.Component

    private let paragraph = Component(identity: 1, kind: 0)
    private let quote = Component(identity: 2, kind: 6)

    private func run(_ components: [Component], inline: UInt = 0, location: Int = 0, length: Int = 1, link: String? = nil, image: String? = nil) -> DocumentMarkdownText.Run {
        .init(location: location, length: length, components: components, inline: inline, link: link, image: image, alternate: nil)
    }

    func testTheStoredFormatKeepsItsKeysAndChecksItselfAgain() throws {
        let value = DocumentMarkdownText(text: "\u{1f986}x", runs: [run([paragraph, quote], inline: 1, length: 2, link: "https://example.com"), run([paragraph, quote], location: 2)])
        XCTAssertTrue(value.isValid)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"runs":[{"components":[{"columns":[],"identity":1,"kind":0,"value":0},{"columns":[],"identity":2,"kind":6,"value":0}],"inline":1,"length":2,"link":"https://example.com","location":0},{"components":[{"columns":[],"identity":1,"kind":0,"value":0},{"columns":[],"identity":2,"kind":6,"value":0}],"inline":0,"length":1,"location":2}],"text":"\#u{1f986}x"}"#)
        let decoded = try JSONDecoder().decode(DocumentMarkdownText.self, from: data)
        XCTAssertTrue(decoded.isValid)
        XCTAssertEqual(try encoder.encode(decoded), data)
        let longer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""length":1"#, with: #""length":9"#)
        XCTAssertFalse(try JSONDecoder().decode(DocumentMarkdownText.self, from: Data(longer.utf8)).isValid)
    }

    func testBrokenRangesAndTreesAreNotValid() {
        XCTAssertTrue(DocumentMarkdownText(text: "", runs: []).isValid)
        XCTAssertTrue(DocumentMarkdownText(text: "xy", runs: [run([paragraph, quote]), run([paragraph, quote], location: 1)]).isValid)
        for (text, runs) in [
            ("xy", [run([paragraph])]),
            ("xy", [run([paragraph]), run([paragraph])]),
            ("xy", [run([paragraph], location: 1), run([paragraph], location: 1)]),
            ("x", [run([paragraph], length: Int.max)]),
            ("x", [run([paragraph], length: 0)]),
            ("\u{1f986}", [run([paragraph]), run([paragraph], location: 1)]),
            ("xy", [run([paragraph, quote]), run([paragraph], location: 1)]),
            ("x", [run([paragraph, paragraph])]),
            ("x", [run([Component(identity: 0, kind: 0)])]),
            ("x", [run([Component(identity: 1, kind: 12)])]),
            ("x", [run([Component(identity: 1, kind: 8, columns: Array(repeating: 0, count: 33))])]),
            ("x", [run([paragraph], inline: 0x200)]),
        ] {
            XCTAssertFalse(DocumentMarkdownText(text: text, runs: runs).isValid)
        }
    }

    func testAllTextRecordsUseUTF16ScalarBoundaries() {
        let text = "a😀e\u{301}", count = text.utf16.count
        for offset in 1 ..< count {
            let valid = offset != 2
            XCTAssertEqual(DocumentMarkdownText(text: text, runs: [run([paragraph], length: offset), run([paragraph], location: offset, length: count - offset)]).isValid, valid)
            XCTAssertEqual(DocumentAttributedText(text: text, runs: [.init(location: offset, length: count - offset)]).isValid, valid)
            XCTAssertEqual(DocumentInlineMarkdown(text: text, entities: [.init(range: offset ..< count, type: .Bold)], wantsPage: false).isValid, valid)
        }
    }

    func testAttachmentAfterASurrogatePairAcrossBlocks() {
        let text = String(repeating: "a", count: 27) + "😀\u{fffc}"
        let file = DocumentTextAttachment(data: Data([1]), filename: "a.png", preview: nil)
        XCTAssertTrue(DocumentAttributedText(text: text, runs: [.init(location: 29, length: 1, attachment: file)]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: text, runs: [.init(location: 26, length: 1, attachment: file)]).isValid)
        XCTAssertFalse(DocumentInlineMarkdown(text: text, entities: [], wantsPage: false).isValid)
    }

    func testSanitizedTextHasNoImagesAndOnlySafeLinks() {
        XCTAssertTrue(DocumentMarkdownText(text: "x", runs: [run([paragraph], link: "https://example.com")]).isSanitized)
        XCTAssertFalse(DocumentMarkdownText(text: "x", runs: [run([paragraph], link: "file:///etc/hosts")]).isSanitized)
        XCTAssertFalse(DocumentMarkdownText(text: "x", runs: [run([paragraph], image: "https://example.com/a.png")]).isSanitized)
    }
}
