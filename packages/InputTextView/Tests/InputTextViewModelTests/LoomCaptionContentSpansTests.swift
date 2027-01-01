import Foundation
import InlineText
import InputView
import Colors
import LoomCore
import LoomUI
import TelegramTheme
import XCTest
@testable import InputTextView

final class LoomCaptionContentSpansTests: XCTestCase {
    private typealias Span = LoomCoreTextBackend.Label.Span

    private func caption() -> LoomCaptionSpans {
        let text = PlatformColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)
        let link = PlatformColor(red: 0.2, green: 0.5, blue: 1, alpha: 1)
        let code = PlatformColor(red: 0.9, green: 0.3, blue: 0.5, alpha: 1)
        let pieces: [Span] = [
            Span("Bold ", font: .boldSystemFont(ofSize: 15), color: text.cgColor),
            Span("both ", font: LoomFont.named("Helvetica-BoldOblique", size: 15), color: text.cgColor),
            Span("code", font: .monospacedSystemFont(ofSize: 15, weight: .regular), color: code.cgColor),
            Span(" ", font: .systemFont(ofSize: 15), color: text.cgColor),
            Span("li", font: .systemFont(ofSize: 15), color: link.cgColor),
            Span("nk", font: .boldSystemFont(ofSize: 15), color: link.cgColor),
            Span(" spoiler ", font: .systemFont(ofSize: 15), color: text.cgColor),
            Span("🤡", font: .systemFont(ofSize: 15), color: text.cgColor),
            Span(" quote line\nsecond strike under ", font: .systemFont(ofSize: 15), color: text.cgColor),
            Span("https://telegram.org", font: .systemFont(ofSize: 15), color: link.cgColor),
            Span(" end\nplain code\nblock", font: .monospacedSystemFont(ofSize: 15, weight: .regular), color: text.cgColor),
            Span(" tail tail tail tail tail tail tail tail tail tail", font: .systemFont(ofSize: 15), color: text.cgColor),
        ]
        let string = pieces.map(\.text).joined() as NSString
        func range(_ part: String) -> NSRange { string.range(of: part) }
        let emoji = TextInputTextCustomEmojiAttribute(fileId: 42, file: nil, emoji: "🙂")
        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: link.cgColor), space: 4, collapsable: true)
        let header = LoomCoreTextBackend.LabelLayout(LoomCoreTextBackend.Label("copy", font: .systemFont(ofSize: 12), color: text.cgColor))
        let block = TextViewBlockQuoteData(id: 2, colors: .init(main: code.cgColor), isCode: true, space: 4, header: header)
        let formats: [(range: NSRange, format: LoomCaptionSpans.Format)] = [
            (range("Bold both"), .bold),
            (range("both"), .italic),
            (range("code"), .monospace),
            (range("li"), .link("https://example.com")),
            (range("nk"), .link("https://example.com")),
            (range("link"), .textUrl("https://example.com")),
            (range("link"), .linkUnderline),
            (range("spoiler"), .spoiler),
            (range("🤡"), .customEmoji(emoji)),
            (range("🤡"), .embedded(InlineStickerItem(source: .attribute(emoji)))),
            (range("quote line\nsecond"), .quote(quote)),
            (range("strike"), .strikethrough),
            (range("under"), .underline),
            (range("https://telegram.org"), .link("https://telegram.org")),
            (range("https://telegram.org"), .linkUnderline),
            (range("plain code\nblock"), .quote(block)),
            (range("plain code\nblock"), .codeLanguage("")),
            (range("plain code\nblock"), .monospace),
        ]
        return LoomCaptionSpans(spans: pieces, formats: formats)
    }

    func testSpanContentBuildsRunsLinksBlocksAndSurface() {
        let spans = caption()
        let native = LoomCaptionContent(spans)
        XCTAssertEqual([native.marks.count, native.links.count, native.blocks.count, native.spoilers.count], [1, 2, 2, 1])
        XCTAssertTrue(native.runs.contains { $0.strikethrough } && native.runs.contains { $0.underline })
        XCTAssertEqual(native.links.map { $0.value as? String }, ["https://example.com", "https://telegram.org"])
        for width: CGFloat in [70, 160, 240, 1000] {
            for limit in [nil, 2] as [Int?] {
                for reserve: CGFloat in [0, 60] {
                    let label = "\(width) \(String(describing: limit)) \(reserve)"
                    let shape = native.measure(width: width, lineLimit: limit, reserve: reserve)
                    let presentation = LoomCaptionSurface.Presentation()
                    let surface = LoomCaptionSurface(content: native, shape: shape, presentation: presentation)
                    XCTAssertNotNil(surface.hosted, label)
                    if limit == nil { XCTAssertFalse(surface.hosted?.fills.isEmpty ?? true, label) }
                }
            }
        }
    }

    func testQuoteSectionsMatchTheAttributedSplit() {
        let spans = caption()
        let attributed = spans.attributed
        XCTAssertEqual(spans.quoteSplitRanges, attributed.quoteSplitRanges)
        XCTAssertGreaterThan(spans.quoteSplitRanges.count, 2)
        let native = spans.sections
        XCTAssertEqual(native.count, attributed.quoteSplitRanges.count)
        for (section, range) in zip(native, attributed.quoteSplitRanges) {
            XCTAssertEqual(section.text, attributed.attributedSubstring(from: range).string)
        }

        let quotes = spans.formats.filter { if case .quote = $0.format { return true }; return false }
        XCTAssertEqual(quotes.count, 2)
        guard quotes.count == 2 else { return }
        let cases: [(String, [Range<Int>], [Range<Int>])] = [("\nA\nBC\nD", [1 ..< 3, 3 ..< 5], [1 ..< 5, 6 ..< 7]), ("\n\na\nb", [3 ..< 5], [1 ..< 3, 4 ..< 5]), ("\n🙂", [0 ..< 3], [1 ..< 3]), ("\n\nx", [], [1 ..< 3])]
        for (text, blocks, expected) in cases {
            let edge = LoomCaptionSpans(spans: [Span(text, font: .systemFont(ofSize: 15), color: .white)], formats: blocks.enumerated().map { (NSRange($0.element), quotes[$0.offset].format) })
            XCTAssertEqual(edge.quoteSplitRanges, expected.map { NSRange($0) }, text.debugDescription)
            XCTAssertEqual(edge.attributed.quoteSplitRanges, expected.map { NSRange($0) }, text.debugDescription)
        }
    }

    func testTouchingLinksStayApartInTheAttributedText() {
        let addresses = ["https://telegram.org/faq", "https://core.telegram.org/api"]
        let ranges = [NSRange(location: 0, length: 3), NSRange(location: 3, length: 3)]
        let spans = [Span("onetwo", font: .systemFont(ofSize: 15), color: .white)]
        let text = LoomCaptionSpans(spans: spans, formats: zip(ranges, addresses).map { ($0, .textUrl($1)) }).attributed
        let links = LoomCaptionSpans(spans: spans, formats: zip(ranges, addresses).map { ($0, .link($1)) }).attributed
        let value = ChatAttributedTextValue(text)
        XCTAssertEqual((0 ..< 6).map(value.textUrl(at:)), [0, 0, 0, 1, 1, 1].map { addresses[$0] })
        XCTAssertNil(value.textUrl(at: 6))
        let expected: [ChatTextInputAttribute] = [.url(0 ..< 3, addresses[0]), .url(3 ..< 6, addresses[1])]
        for copied in [text, links] {
            let (copy, rtf) = ChatAttributedTextValue.legacy(copied) { $0 as? String }
            XCTAssertEqual(copy.attributes, expected)
            XCTAssertEqual(ChatAttributedTextValue(rtf).textUrl(at: 3), addresses[1])
        }
    }

    func testAnEmbeddedMarkIsNotReadAloud() {
        let spans = LoomCaptionSpans(spans: [Span("hello  🤡  there", font: .boldSystemFont(ofSize: 13), color: .white)], formats: [(NSRange(location: 7, length: 2), .embedded(NSNull())), (NSRange(location: 7, length: 2), .customEmoji(NSNull()))])
        XCTAssertEqual(LoomCaptionContent(spans).spokenText, "hello there")
    }

    func testPlainSpanContentKeepsOneRunAndNoMarks() {
        let content = LoomCaptionContent(LoomCaptionSpans(spans: [Span("Show more", font: .boldSystemFont(ofSize: 13), color: .white)], formats: []))
        XCTAssertEqual(content.runs.count, 1)
        XCTAssertTrue(content.marks.isEmpty && content.links.isEmpty && content.blocks.isEmpty)
        XCTAssertGreaterThan(content.measure(width: 1000, lineLimit: nil).size.width, 0)
        XCTAssertTrue(content.isEqual(to: LoomCaptionContent(LoomCaptionSpans(spans: [Span("Show more", font: .boldSystemFont(ofSize: 13), color: .white)], formats: []))))
        XCTAssertFalse(content.isEqual(to: LoomCaptionContent(LoomCaptionSpans(spans: [Span("Show less", font: .boldSystemFont(ofSize: 13), color: .white)], formats: []))))
    }
}
