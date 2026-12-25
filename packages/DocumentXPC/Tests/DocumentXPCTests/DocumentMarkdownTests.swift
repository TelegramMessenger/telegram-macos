import Foundation
import XCTest
@testable import DocumentXPC
@testable import DocumentServer

@available(macOS 12.0, *)
final class DocumentMarkdownTests: XCTestCase {
    private func signature(_ value: NSAttributedString) -> [String] {
        var result = [value.string]
        value.enumerateAttributes(in: NSRange(location: 0, length: value.length)) { attributes, range, _ in
            let intent = attributes[NSAttributedString.Key("NSPresentationIntent")] as? PresentationIntent
            let inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? InlinePresentationIntent)?.rawValue ?? (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue
            result.append("\(range):\(intent?.debugDescription ?? ""):\(inline ?? 0):\(attributes[NSAttributedString.Key("NSLink")].map { String(describing: $0) } ?? ""):\(attributes[NSAttributedString.Key("NSImageURL")].map { String(describing: $0) } ?? ""):\(attributes[NSAttributedString.Key("NSAlternateDescription")].map { String(describing: $0) } ?? "")")
        }
        return result
    }

    func testNativeMarkdownParityThroughPlainWireAndReconstruction() throws {
        let base = URL(fileURLWithPath: "/tmp/received/")
        let cases = ["# Title 🦆\n\n**bold** *italic* ~~gone~~ `code`  \nnext\n", "> Quote\n>\n> 3. first\n> 4. second\n\n---\n", "| Left | Right |\n|:--|--:|\n| a | b |\n", "```swift\nlet x = 1\n```\n", "[relative](sibling.md#anchor) [remote](https://example.org/a) ![caption](image.png)\n", "<b>html</b> and [fragment](#hello)", "![bytes](data:image/png;base64,aGVsbG8=)"]
        for source in cases {
            let data = Data(source.utf8)
            let expected = try NSAttributedString(markdown: data, options: .init(), baseURL: base)
            let parsed = try XCTUnwrap(DocumentParser.importMarkdown(data: data))
            let decoded = try XCTUnwrap(DocumentWire.decode(DocumentMarkdownText.self, data: DocumentWire.encode(parsed)))
            XCTAssertEqual(signature(try XCTUnwrap(decoded.makeAttributedString(baseURL: base))), signature(expected), source)
        }
    }

    func testInlineStylesAndAlignmentsMatchFoundation() {
        for (style, native) in [(DocumentMarkdownText.InlineStyle.emphasized, InlinePresentationIntent.emphasized), (.stronglyEmphasized, .stronglyEmphasized), (.code, .code), (.strikethrough, .strikethrough),
                                (.softBreak, .softBreak), (.lineBreak, .lineBreak), (.inlineHTML, .inlineHTML)] {
            XCTAssertEqual(style.rawValue, native.rawValue)
        }
        for (alignment, native) in [(DocumentMarkdownText.Alignment.left, PresentationIntent.TableColumn.Alignment.left), (.center, .center), (.right, .right)] {
            XCTAssertEqual(alignment.rawValue, native.rawValue)
        }
    }

    func testMarkdownRejectsMalformedRangesAndUnboundedIntents() throws {
        let valid = try XCTUnwrap(DocumentParser.importMarkdown(data: Data("# title".utf8)))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(valid)) as? [String: Any])
        XCTAssertNil(object["isValid"])
        var runs = try XCTUnwrap(object["runs"] as? [[String: Any]])
        runs[0]["location"] = Int.max
        object["runs"] = runs
        object["isValid"] = true
        let decoded = try JSONDecoder().decode(DocumentMarkdownText.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(decoded.isValid)
        XCTAssertNil(decoded.makeAttributedString(baseURL: nil))
        XCTAssertNil(DocumentParser.importMarkdown(data: Data(repeating: 65, count: 2_097_153)))
    }
    func testInvalidIntentGraphsFlagsAndSurrogateRangesCannotReconstruct() {
        func run(_ components: [DocumentMarkdownText.Component], inline: UInt = 0, location: Int = 0, length: Int = 1) -> DocumentMarkdownText.Run {
            .init(location: location, length: length, components: components, inline: inline, link: nil, image: nil, alternate: nil)
        }
        let root = DocumentMarkdownText.Component(identity: 1, kind: 0)
        let quote = DocumentMarkdownText.Component(identity: 2, kind: 6)
        XCTAssertTrue(DocumentMarkdownText(text: "xy", runs: [run([root, quote]), run([root, quote], location: 1)]).isValid)
        for value in [
            DocumentMarkdownText(text: "x", runs: [run([root, quote, root])]),
            DocumentMarkdownText(text: "xy", runs: [run([root, quote]), run([root], location: 1)]),
            DocumentMarkdownText(text: "x", runs: [run([root, root])]),
            DocumentMarkdownText(text: "x", runs: [run([.init(identity: 1, kind: 99)])]),
            DocumentMarkdownText(text: "x", runs: [run([.init(identity: 1, kind: 8, columns: Array(repeating: 0, count: 33))])]),
            DocumentMarkdownText(text: "x", runs: [run([root], inline: UInt.max)]),
            DocumentMarkdownText(text: "🦆", runs: [run([root]), run([root], location: 1)]),
            DocumentMarkdownText(text: "xy", runs: [run([root]), run([.init(identity: 1, kind: 1, value: 1)], location: 1)])
        ] {
            XCTAssertFalse(value.isValid)
            XCTAssertNil(value.makeAttributedString(baseURL: nil))
        }
    }

    func testMarkdownWireBoundsTruncationSlicesAndCorruptionFailClosed() throws {
        let small = try XCTUnwrap(DocumentParser.importMarkdown(data: Data("# Title\n\n**bold** [link](a.md)\n".utf8)))
        let smallWire = try XCTUnwrap(DocumentWire.encode(small))
        XCTAssertLessThan(smallWire.count, 512)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(small), try encoder.encode(try XCTUnwrap(DocumentWire.decode(DocumentMarkdownText.self, data: smallWire))))

        let emoji = try XCTUnwrap(DocumentParser.importMarkdown(data: Data("> **🦆** [link](other.md)\n".utf8)))
        let emojiWire = try XCTUnwrap(DocumentWire.encode(emoji))
        for count in 0 ..< emojiWire.count { XCTAssertNil(DocumentWire.decode(DocumentMarkdownText.self, data: Data(emojiWire.prefix(count)))) }
        XCTAssertNil(DocumentWire.decode(DocumentMarkdownText.self, data: emojiWire + Data([0])))
        XCTAssertEqual(DocumentWire.decode(DocumentMarkdownText.self, data: (Data([9, 8, 7]) + emojiWire).dropFirst(3))?.text, emoji.text)

        let tiny = try XCTUnwrap(DocumentParser.importMarkdown(data: Data("# x".utf8)))
        let wire = try XCTUnwrap(DocumentWire.encode(tiny))
        for offset in stride(from: 8, through: 49, by: 4) {
            var changed = wire
            changed.replaceSubrange(offset ..< offset + 4, with: [255, 255, 255, 255])
            XCTAssertNil(DocumentWire.decode(DocumentMarkdownText.self, data: changed), "offset \(offset)")
        }
        var invalidUTF8 = wire
        invalidUTF8[12] = 255
        XCTAssertNil(DocumentWire.decode(DocumentMarkdownText.self, data: invalidUTF8))
    }
}
