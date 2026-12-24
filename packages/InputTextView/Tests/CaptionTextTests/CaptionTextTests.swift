import CaptionText
import Foundation
import LoomCore
import LoomUI
import XCTest

private final class Mark: NSObject {}

private final class Emoji: Hashable {
    let id: Int
    init(_ id: Int) { self.id = id }
    static func == (lhs: Emoji, rhs: Emoji) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

final class CaptionTextTests: XCTestCase {
    private typealias Span = LoomCoreTextBackend.Label.Span
    private typealias Format = LoomCaptionSpans.Format

    private let font = LoomFont.systemFont(ofSize: 15)
    private let ink = LoomColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)
    private let blue = LoomColor(red: 0.2, green: 0.5, blue: 1, alpha: 1)

    private func caption(_ text: String, _ marks: [(String, Format)] = []) -> LoomCaptionSpans {
        LoomCaptionSpans(spans: [Span(text, font: font, color: ink)], formats: marks.map { ((text as NSString).range(of: $0.0), $0.1) })
    }

    private func quote(_ id: Int, isCode: Bool = false, header: Bool = false) -> TextViewBlockQuoteData {
        let title = header ? LoomCoreTextBackend.LabelLayout(.init("copy", font: font, color: ink)) : nil
        return TextViewBlockQuoteData(id: id, colors: .init(main: blue), isCode: isCode, space: 4, header: title)
    }

    func testRunsCutAtEveryFormatEdge() {
        let content = LoomCaptionContent(caption("one two three", [("two", .underline), ("three", .strikethrough)]))
        XCTAssertEqual(content.runs.map(\.range), [NSRange(location: 0, length: 4), NSRange(location: 4, length: 3), NSRange(location: 7, length: 1), NSRange(location: 8, length: 5)])
        XCTAssertEqual(content.runs.map(\.underline), [false, true, false, false])
        XCTAssertEqual(content.runs.map(\.strikethrough), [false, false, false, true])
    }

    func testEqualNeighboursJoinIntoOneRun() {
        let spans = LoomCaptionSpans(spans: [Span("ab", font: font, color: ink), Span("cd", font: font, color: ink), Span("ef", font: font, color: blue)], formats: [])
        XCTAssertEqual(LoomCaptionContent(spans).runs.map(\.range), [NSRange(location: 0, length: 4), NSRange(location: 4, length: 2)])
    }

    func testLinkAcrossRunsIsOneTarget() {
        let content = LoomCaptionContent(caption("open telegram.org now", [("telegram.org", .link("https://telegram.org")), ("org", .underline)]))
        XCTAssertEqual(content.links.map { $0.value as? String }, ["https://telegram.org"])
        XCTAssertEqual(content.links.map(\.range), [NSRange(location: 5, length: 12)])
        XCTAssertEqual(content.hitLinks.map(\.target), ["0", "0"])
    }

    func testFormatsOutsideTheTextAreIgnored() {
        let spans = LoomCaptionSpans(spans: [Span("abc", font: font, color: ink)], formats: [
            (NSRange(location: 1, length: 9), .spoiler), (NSRange(location: -1, length: 2), .underline), (NSRange(location: 1, length: 0), .underline),
        ])
        let content = LoomCaptionContent(spans)
        XCTAssertEqual(content.runs.count, 1)
        XCTAssertTrue(content.spoilers.isEmpty)
    }

    func testMarksKeepTheirObjectAndLeaveTheSpokenText() {
        let mark = Mark()
        let content = LoomCaptionContent(caption("hello  🤡  there", [("🤡", .embedded(mark)), ("🤡", .customEmoji(Emoji(1)))]))
        XCTAssertTrue(content.marks.first?.value as AnyObject === mark)
        XCTAssertEqual(content.marks.map(\.range), [NSRange(location: 7, length: 2)])
        XCTAssertEqual(content.spokenText, "hello there")
        XCTAssertTrue(content.runs.contains { $0.embedded && $0.customEmoji })
    }

    func testEqualityComparesValues() {
        func content(_ link: String, _ emoji: Emoji) -> LoomCaptionContent {
            LoomCaptionContent(caption("link x", [("link", .link(link)), ("x", .embedded(emoji))]))
        }
        XCTAssertTrue(content("a", Emoji(1)).isEqual(to: content("a", Emoji(1))))
        XCTAssertFalse(content("a", Emoji(1)).isEqual(to: content("b", Emoji(1))))
        XCTAssertFalse(content("a", Emoji(1)).isEqual(to: content("a", Emoji(2))))
        XCTAssertFalse(LoomCaptionContent(caption("a")).isEqual(to: LoomCaptionContent(caption("b"))))
    }

    func testSectionsSplitAtQuotesAndDropOneNewline() {
        let sections = caption("before\nquoted text\nafter", [("quoted text", .quote(quote(1))), ("text", .spoiler)]).sections
        XCTAssertEqual(sections.map(\.text), ["before\n", "quoted text", "after"])
        XCTAssertEqual(sections.map(\.blocks.count), [0, 1, 0])
        XCTAssertEqual(sections[1].spoilers, [NSRange(location: 7, length: 4)])
    }

    func testSliceClipsFormatsAndKeepsSurrogatePairsWhole() {
        let sliced = caption("a🤡bcd", [("🤡bc", .underline)]).slice(NSRange(location: 1, length: 3))
        XCTAssertEqual(sliced.spans.map(\.text).joined(), "🤡b")
        XCTAssertEqual(sliced.formats.map(\.range), [NSRange(location: 0, length: 3)])
    }

    func testLayoutWrapsAndHonoursTheLineLimit() {
        let content = LoomCaptionContent(caption(Array(repeating: "caption", count: 30).joined(separator: " ")))
        let one = content.measure(width: 100_000, lineLimit: nil), many = content.measure(width: 160, lineLimit: nil), two = content.measure(width: 160, lineLimit: 2)
        XCTAssertEqual(one.lines.count, 1)
        XCTAssertGreaterThan(many.lines.count, 2)
        XCTAssertEqual(two.lines.count, 2)
        XCTAssertLessThanOrEqual(many.size.width, 160)
        XCTAssertLessThan(two.size.height, many.size.height)
    }

    func testEmphasisRemovesMarkersAndMovesFormats() {
        let bold = LoomFont.boldSystemFont(ofSize: 15)
        let result = LoomCaptionSpans.emphasized(caption("see **this** link", [("link", .underline)]), font: bold)
        XCTAssertEqual(result.spans.map(\.text), ["see ", "this", " link"])
        XCTAssertEqual(result.spans.map { $0.font == bold }, [false, true, false])
        XCTAssertEqual(result.formats.map(\.range), [NSRange(location: 9, length: 4)])
    }

    #if !canImport(CoreGraphics)
    private func surface(_ content: LoomCaptionContent, width: CGFloat = 1000, limit: Int? = nil, links: Bool = true) -> LoomCaptionSurface {
        LoomCaptionSurface(content: content, shape: content.measure(width: width, lineLimit: limit), includesLinks: links, ruler: .clusters,
                           plain: { (self.font, self.ink) }) { _, _ in { _, _, glyphs in glyphs() } }
    }

    func testCodeTextRunsToTheEndOfTheBlock() {
        let content = LoomCaptionContent(caption("let a = 1\nlet b = 2", [("let a = 1\nlet b = 2", .quote(quote(1, isCode: true, header: true)))]))
        let surface = surface(content)
        XCTAssertEqual(surface.codeHeaders.count, 1)
        XCTAssertEqual(surface.codeHeaders.first?.rect.height, 22)
        XCTAssertEqual(surface.codeHeaders.first.map { content.codeText(from: $0.firstLine) }, "let a = 1\nlet b = 2")
    }

    func testRulesSitUnderAndThroughTheirWords() throws {
        let content = LoomCaptionContent(caption("plain under strike", [("under", .underline), ("strike", .strikethrough)]))
        let hosted = try XCTUnwrap(surface(content).hosted)
        XCTAssertEqual(hosted.fills.count, 2)
        guard hosted.fills.count == 2 else { return }
        XCTAssertEqual(hosted.fills.map(\.rect.height), [1, 1])
        XCTAssertGreaterThan(hosted.fills[0].rect.minX, 0)
        XCTAssertGreaterThan(hosted.fills[1].rect.minX, hosted.fills[0].rect.maxX)
        XCTAssertLessThan(hosted.fills[1].rect.minY, hosted.fills[0].rect.minY)
        XCTAssertEqual(hosted.fills.map(\.color), [ink, ink])
    }

    func testOnlyBlocksAndSpoilersAskForDrawing() {
        XCTAssertNil(surface(LoomCaptionContent(caption("plain"))).hosted?.decoration)
        let hidden = surface(LoomCaptionContent(caption("a secret here", [("secret", .spoiler)])))
        XCTAssertNotNil(hidden.hosted?.decoration)
        XCTAssertEqual(hidden.spoilerRects.count, 1)
        XCTAssertNotNil(surface(LoomCaptionContent(caption("quote", [("quote", .quote(quote(1)))]))).hosted?.decoration)
    }

    private func comment(_ content: LoomCaptionContent, width: CGFloat = 1000, cutout: CGSize? = nil, emojis: [LoomCaptionBody.Emoji] = []) -> LoomHostTextLayout? {
        LoomCaptionBody(content: content, width: width, cutout: cutout, style: .init(font: font, color: ink, spoilerColor: blue),
                        ruler: .clusters, emojis: emojis) { _, _ in nil }?.layout
    }

    func testCommentStartsAfterTheName() throws {
        let content = LoomCaptionContent(caption("a comment"))
        let plain = try XCTUnwrap(comment(content)), after = try XCTUnwrap(comment(content, cutout: CGSize(width: 60, height: 15)))
        XCTAssertEqual(try XCTUnwrap(plain.origins.first).x, 0)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(after.origins.first).x, 60)
    }

    func testCommentKeepsRulesByLineAndColorsItsSpoilers() throws {
        let content = LoomCaptionContent(caption("one\ntwo secret", [("one", .strikethrough), ("two", .underline), ("secret", .spoiler)]))
        let layout = try XCTUnwrap(comment(content))
        XCTAssertEqual(layout.lineFills.map(\.count), [1, 1])
        XCTAssertEqual(layout.spoilers.map(\.range), [NSRange(location: 8, length: 6)])
        XCTAssertNotNil(layout.decoration)
        XCTAssertNil(try XCTUnwrap(comment(LoomCaptionContent(caption("plain")))).decoration)
    }

    func testCommentCountsOnlyVisibleEmoji() throws {
        let text = "🤡 and 🤡", source = text as NSString
        let first = source.range(of: "🤡"), last = source.range(of: "🤡", options: .backwards)
        let formats = [first, last].map { (range: $0, format: Format.embedded(Mark())) }
        let content = LoomCaptionContent(LoomCaptionSpans(spans: [Span(text, font: LoomFont.systemFont(ofSize: 20), color: ink)], formats: formats))
        var asked: [Int] = []
        let emojis = [first, NSRange(location: 400, length: 2), last].map { range in
            LoomCaptionBody.Emoji(range: range) { index, _ in
                asked.append(index)
                return index == 0 ? nil : "emoji.\(index)"
            }
        }
        let layout = try XCTUnwrap(comment(content, emojis: emojis))
        XCTAssertEqual(asked, [0, 1])
        XCTAssertEqual(layout.emojis.map(\.id), ["emoji.1"])
        XCTAssertEqual(layout.emojis.map(\.range), [last])
    }

    func testLinksCanBeLeftOut() {
        let content = LoomCaptionContent(caption("open telegram.org now", [("telegram.org", .link("https://telegram.org"))]))
        XCTAssertEqual(surface(content).hosted?.links.isEmpty, false)
        XCTAssertEqual(surface(content, links: false).hosted?.links.isEmpty, true)
    }
    #endif
}
