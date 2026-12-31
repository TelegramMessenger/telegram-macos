import CaptionText
import Foundation
import LoomCore
import LoomUI
import XCTest

private final class Mark {}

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

    func testEqualObjectOccurrencesKeepFirstValueAcrossSpanAndFormatEdges() {
        final class EqualMarker: NSObject {
            override func isEqual(_ object: Any?) -> Bool { object is EqualMarker }
            override var hash: Int { 7 }
        }
        let first = EqualMarker(), next = EqualMarker()
        let spans = LoomCaptionSpans(spans: [Span("ab", font: font, color: ink), Span("cd", font: font, color: blue)], formats: [
            (NSRange(location: 0, length: 2), .embedded(first)), (NSRange(location: 2, length: 2), .embedded(next)),
            (NSRange(location: 1, length: 2), .underline),
        ])
        let content = LoomCaptionContent(spans)
        XCTAssertEqual(content.marks.map(\.range), [NSRange(location: 0, length: 4)])
        XCTAssertTrue(content.marks[0].value as AnyObject === first)
        XCTAssertEqual(content.runs.map(\.underline), [false, true, true, false])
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
        for (text, expected) in [("\nA photo", ["A photo"]), ("\n\nA photo", ["\nA photo"]), ("A\nphoto", ["A\nphoto"]), ("\n", []), ("", [])] {
            XCTAssertEqual(caption(text, []).sections.map(\.text), expected)
        }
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

    func testEmphasisCrossesSpanEdgesAndRetainsFormatting() {
        let bold = LoomFont.boldSystemFont(ofSize: 15)
        let spans = ["a*", "*b*", "*c**"].map { Span($0, font: font, color: ink) }
        let value = LoomCaptionSpans(spans: spans, formats: [
            (NSRange(location: 3, length: 1), .underline),
            (NSRange(location: 1, length: 2), .strikethrough),
            (NSRange(location: 6, length: 1), .underline),
        ])
        let result = LoomCaptionSpans.emphasized(value, font: bold)
        XCTAssertEqual(result.spans.map(\.text), ["a", "b", "c"])
        XCTAssertEqual(result.spans.map { $0.font == bold }, [false, true, false])
        XCTAssertEqual(result.formats.map(\.range), [NSRange(location: 1, length: 1), NSRange(location: 2, length: 1)])
    }

    func testLongQuoteFoldsAndOpens() {
        let text = Array(repeating: "folded", count: 60).joined(separator: " ")
        let data = TextViewBlockQuoteData(id: 1, colors: .init(main: blue), space: 4, collapsable: true)
        let section = LoomCaptionSection(LoomCaptionContent(caption(text, [(text, .quote(data))])), font: font)
        section.measure(width: 200)
        let folded = section.size.height
        XCTAssertTrue(section.canDisclose && section.collapsed)
        XCTAssertEqual(folded, section.shape.lines[1].frame.maxY + 8)
        section.toggle(width: 200)
        XCTAssertFalse(section.collapsed)
        XCTAssertEqual(section.size, section.shape.size)
        XCTAssertGreaterThan(section.size.height, folded)
        section.measure(width: 100_000)
        XCTAssertFalse(section.canDisclose)
    }

    func testMenuSelectsTheLinkOrTheQuoteAndKeepsIt() {
        let text = "link in quote"
        let content = LoomCaptionContent(caption(text, [(text, .quote(quote(1))), ("link", .link("a"))]))
        let onLink = LoomCaptionSection(content, font: font), onQuote = LoomCaptionSection(content, font: font), next = LoomCaptionSection(content, font: font)
        XCTAssertEqual(onLink.selectForMenu(NSRange(location: 0, length: 4)), NSRange(location: 0, length: 4))
        XCTAssertEqual(onQuote.selectForMenu(NSRange(location: 6, length: 2)), NSRange(location: 0, length: 13))
        XCTAssertNil(next.selectForMenu(NSRange(location: 40, length: 2)))
        next.inheritMenuSelection(from: onLink)
        XCTAssertEqual(next.selectForMenu(nil), NSRange(location: 0, length: 4))
    }

    #if !canImport(CoreGraphics)
    private func surface(_ content: LoomCaptionContent, width: CGFloat = 1000, limit: Int? = nil, links: Bool = true) -> LoomCaptionSurface {
        LoomCaptionSurface(content: content, shape: content.measure(width: width, lineLimit: limit), includesLinks: links, ruler: clusterRuler,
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
        XCTAssertEqual(hidden.spoilers.count, 1)
        XCTAssertNotNil(surface(LoomCaptionContent(caption("quote", [("quote", .quote(quote(1)))]))).hosted?.decoration)
    }

    private func comment(_ content: LoomCaptionContent, width: CGFloat = 1000, cutout: CGSize? = nil, emojis: [LoomCaptionBody.Emoji] = []) -> LoomHostTextLayout? {
        LoomCaptionBody(content: content, width: width, cutout: cutout, style: .init(font: font, color: ink, spoilerColor: blue),
                        ruler: clusterRuler, emojis: emojis) { _, _ in nil }?.layout
    }

    func testHiddenWordsAreCoveredWhereTheyAreDrawn() throws {
        for (text, word) in [("Happy birthday\nThe code is 48213, come in and go up", "The code is 48213, come in and go up"), ("הקוד הוא 48213 תודה", "48213"), ("رمز sunflower شكرا", "sunflower"), ("I met דניאל today", "דניאל"), ("הקוד הוא סוד גדול", "סוד")] {
            for marks in [[(word, .spoiler)], [(word, .spoiler), (text, .quote(quote(1)))]] as [[(String, Format)]] {
                let content = LoomCaptionContent(caption(text, marks))
                for layout in [surface(content, width: 200, limit: 2).value(content) { _ in nil }.layout, comment(content, width: 200)] {
                    let layout = try XCTUnwrap(layout), rects = layout.spoilers.map(\.rect)
                    for (line, origin) in zip(layout.lines, layout.origins) {
                        guard let ink = line.glyphExtent(of: content.spoilers[0]) else { continue }
                        XCTAssertTrue(rects.contains { abs($0.minX - origin.x - ink.minX) < 1 && abs($0.maxX - origin.x - ink.maxX) < 1 && $0.minY < origin.y && $0.maxY > origin.y - 4 }, text)
                    }
                }
            }
        }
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

    func testSectionNamesItsLinksDatesAndEmoji() throws {
        let mark = Mark(), date = TextViewFormattedDateData(text: "", date: 0)
        let content = LoomCaptionContent(caption("link today 🤡 secret", [("link", .link("a")), ("today", .formattedDate(date)), ("🤡", .embedded(mark)), ("secret", .spoiler)]))
        let section = LoomCaptionSection(content, font: font)
        section.measure(width: 1000)
        func layout(_ known: Bool) -> LoomCaptionSectionLayout {
            LoomCaptionSectionLayout(section, surface: surface(content), serial: 7, tint: ink, spoilerColor: blue, ruler: clusterRuler,
                                     snap: { $0 }, isEmoji: { _ in known }, onReveal: {})
        }
        let first = layout(true), text = try XCTUnwrap(first.text)
        XCTAssertEqual(text.links.map(\.target), ["s7.0", "d7.0"])
        XCTAssertEqual(first.links["s7.0"]?.value as? String, "a")
        XCTAssertTrue(first.dates["d7.0"] === date)
        XCTAssertEqual(first.emojis.map(\.id), ["galleryCaption.emoji.7.0"])
        XCTAssertTrue(first.emojis.first?.value as AnyObject === mark)
        XCTAssertEqual(text.spoilers.count, 1)
        XCTAssertTrue(layout(false).emojis.isEmpty)
        section.presentation.spoilersVisible = true
        XCTAssertEqual(layout(true).text?.spoilers.isEmpty, true)
    }

    func testValueKeepsCodeSpoilersAndEmoji() throws {
        let text = "code\n🤡 secret"
        let content = LoomCaptionContent(caption(text, [("code", .quote(quote(1, isCode: true, header: true))), ("🤡", .embedded(Mark())), ("secret", .spoiler)]))
        let value = surface(content).value(content) { _ in "7" }, layout = try XCTUnwrap(value.layout)
        XCTAssertEqual(value.codeHeaders.map(\.text), ["code\n"])
        XCTAssertEqual(layout.emojis.map(\.id), ["7"])
        XCTAssertEqual(layout.spoilers.map(\.range), [(text as NSString).range(of: "secret")])
        XCTAssertEqual(layout.spoilerMaskBounds?.size, CGSize(width: layout.size.width + 4, height: layout.size.height + 6))
    }

    func testLinksCanBeLeftOut() {
        let content = LoomCaptionContent(caption("open telegram.org now", [("telegram.org", .link("https://telegram.org"))]))
        XCTAssertEqual(surface(content).hosted?.links.isEmpty, false)
        XCTAssertEqual(surface(content, links: false).hosted?.links.isEmpty, true)
    }
    #endif
}
