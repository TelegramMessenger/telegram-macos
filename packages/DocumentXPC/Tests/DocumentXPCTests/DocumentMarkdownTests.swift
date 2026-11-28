import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

@available(macOS 12.0, *)
final class DocumentMarkdownTests: XCTestCase {
    private func signature(_ value: NSAttributedString) -> [String] {
        var result = [value.string]
        value.enumerateAttributes(in: NSRange(location: 0, length: value.length)) { attributes, range, _ in
            let intent = attributes[NSAttributedString.Key("NSPresentationIntent")] as? PresentationIntent
            let inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? InlinePresentationIntent)?.rawValue ?? (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue
            result.append("\(range):\(intent?.debugDescription ?? ""):\(inline ?? 0):\(attributes[.link].map { String(describing: $0) } ?? ""):\(attributes[NSAttributedString.Key("NSImageURL")].map { String(describing: $0) } ?? ""):\(attributes[NSAttributedString.Key("NSAlternateDescription")].map { String(describing: $0) } ?? "")")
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
            let actual = try XCTUnwrap(decoded.makeAttributedString(baseURL: base))
            XCTAssertEqual(signature(actual), signature(expected), source)
        }
    }

    func testMarkdownRejectsMalformedRangesAndUnboundedIntents() throws {
        let valid = try XCTUnwrap(DocumentParser.importMarkdown(data: Data("# title".utf8)))
        let data = try JSONEncoder().encode(valid)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["isValid"])
        var runs = try XCTUnwrap(object["runs"] as? [[String: Any]])
        runs[0]["location"] = Int.max
        object["runs"] = runs
        object["isValid"] = true
        let malformed = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(DocumentMarkdownText.self, from: malformed)
        XCTAssertFalse(decoded.isValid)
        XCTAssertNil(decoded.makeAttributedString(baseURL: nil))
        XCTAssertNil(DocumentParser.importMarkdown(data: Data(repeating: 65, count: 2_097_153)))
    }
    func testInvalidIntentGraphsFlagsAndSurrogateRangesCannotReconstruct() {
        func run(_ components: [DocumentMarkdownText.Component], inline: UInt = 0, location: Int = 0, length: Int = 1) -> DocumentMarkdownText.Run {
            .init(location: location, length: length, components: components, inline: inline, link: nil, image: nil, alternate: nil)
        }
        let root = DocumentMarkdownText.Component(identity: 1, kind: 0)
        let values = [
            DocumentMarkdownText(text: "x", runs: [run([root, root])]),
            DocumentMarkdownText(text: "x", runs: [run([.init(identity: 1, kind: 99)])]),
            DocumentMarkdownText(text: "x", runs: [run([.init(identity: 1, kind: 8, columns: Array(repeating: 0, count: 33))])]),
            DocumentMarkdownText(text: "x", runs: [run([root], inline: UInt.max)]),
            DocumentMarkdownText(text: "🦆", runs: [run([root]), run([root], location: 1)]),
            DocumentMarkdownText(text: "xy", runs: [run([root]), run([.init(identity: 1, kind: 1, value: 1)], location: 1)])
        ]
        for value in values {
            XCTAssertFalse(value.isValid)
            XCTAssertNil(value.makeAttributedString(baseURL: nil))
        }
    }

}
