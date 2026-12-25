import BubbleText
import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest

private final class Sticker {}

final class BubbleTextTests: XCTestCase {
    private typealias Shape = TextSystem.AttributedParagraphShape

    private let font = LoomFont.systemFont(ofSize: 15)
    private let ink = LoomColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)
    private let blue = LoomColor(red: 0.2, green: 0.5, blue: 1, alpha: 1)

    private func shape(_ text: String, width: CGFloat = 1000, quote: NSRange? = nil, underline: [NSRange] = [], strike: Bool = false, embedded: [NSRange] = []) -> Shape {
        let cut = underline.first?.location ?? 0, source = text as NSString
        let spans = [source.substring(to: cut), source.substring(from: cut)].map { part in
            var span = LoomCoreTextBackend.Label.Span(part, font: font, color: cut > 0 && part == source.substring(from: cut) ? blue : ink)
            span.strikethrough = strike
            return span
        }
        let blocks = quote.map { [TextSystem.AttributedParagraphBlock(range: $0, padding: 4, trailingInset: 20)] } ?? []
        var options = TextSystem.AttributedParagraphOptions()
        options.rules = .textView
        options.defaultFont = font
        return TextSystem.AttributedParagraph(.init(spans: spans), blocks: blocks, embeddedRanges: embedded, underlineRanges: underline).shape(width: width, options: options)
    }

    private func layout(_ text: BubblePreparedText, _ shape: Shape, fold: ChatLoomDrawnTextFold? = nil, drawingSize: CGSize? = nil, origins: [CGPoint]? = nil,
                        drawsEmoji: Bool = true, emojiId: (Int) -> String? = { "e\($0)" }) -> LoomHostTextLayout? {
        text.hostLayout(fold: fold, drawingSize: drawingSize, drawsEmoji: drawsEmoji, borderSize: 1, ink: ink, spoilerColor: blue,
                        origins: { origins ?? shape.glyphOrigins(drawingSize: drawingSize) }, emojiId: emojiId, linkStrokes: { [] }, decoration: { nil })
    }

    private func paragraph(_ text: String, index: Int = 0, width: CGFloat = 1000, collapsable: Bool? = nil, revealed: Bool = false,
                           spoiler: Bool = false, stickers: [Sticker] = [], emojis: [BubbleTextEmoji] = []) -> BubbleTextParagraph {
        let whole = NSRange(location: 0, length: (text as NSString).length)
        let shape = shape(text, width: width, quote: collapsable == nil ? nil : whole)
        let marks = BubbleTextMarks(hasSpoiler: spoiler, emojis: stickers, quotes: collapsable == nil ? [] : [(whole, false)])
        return BubbleTextParagraph(shape: shape, string: text, marks: marks, emojis: emojis, quotes: shape.blocks.map(\.frame), index: index, collapsable: collapsable, revealed: revealed)
    }

    private func folded(_ paragraphs: [BubbleTextParagraph], ranges: [NSRange]? = nil, features: ChatLoomHostTextFeatures = .all,
                        identifies: Bool = true) -> BubbleFoldedText<Int> {
        BubbleFoldedText(paragraphs: paragraphs, ranges: ranges ?? paragraphs.map { NSRange(location: 0, length: ($0.string as NSString).length) },
                         features: features, identifiesBlocks: identifies) { index, _ in index }
    }

    func testEmptyAndUnplaceableTextIsRefused() {
        let empty = shape(""), plain = shape("hello")
        XCTAssertNil(layout(.init(shape: empty, string: "", features: .all), empty))
        let text = BubblePreparedText(shape: plain, string: "hello", features: .all)
        XCTAssertEqual(layout(text, plain)?.origins, plain.glyphOrigins())
        XCTAssertNil(layout(text, plain, drawingSize: .zero))
        XCTAssertNil(layout(text, plain, origins: [CGPoint(x: CGFloat.nan, y: 0)]))
    }

    func testEveryFeatureCanRefuseItsText() {
        let shape = shape("hello"), whole = NSRange(location: 0, length: 5), frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        func isDrawn(_ features: ChatLoomHostTextFeatures, quotes: [(frame: CGRect, isCode: Bool)] = [], emojis: [BubbleTextEmoji] = [],
                     spoilers: [NSRange] = [], cutout: Bool = false, fold: ChatLoomDrawnTextFold? = nil) -> Bool {
            layout(.init(shape: shape, string: "hello", quotes: quotes, emojis: emojis, spoilers: spoilers, hasCutout: cutout, features: features), shape, fold: fold) != nil
        }
        let fold = ChatLoomDrawnTextFold(index: 0, size: shape.size, isRevealed: false, canReveal: true, wrapped: true, fadeOrigin: 4)
        let emoji = BubbleTextEmoji(range: whole, rect: frame, kind: .other)
        for features in [ChatLoomHostTextFeatures.all, []] {
            let expected = features == .all
            XCTAssertTrue(isDrawn(features))
            XCTAssertEqual(isDrawn(features, quotes: [(frame, false)]), expected)
            XCTAssertEqual(isDrawn(features, quotes: [(frame, true)]), expected)
            XCTAssertEqual(isDrawn(features, emojis: [emoji]), expected)
            XCTAssertEqual(isDrawn(features, spoilers: [whole]), expected)
            XCTAssertEqual(isDrawn(features, cutout: true), expected)
            XCTAssertEqual(isDrawn(features, fold: fold), expected)
        }
        XCTAssertFalse(isDrawn(.all, quotes: [(CGRect(x: CGFloat.infinity, y: 0, width: 1, height: 1), false)]))
    }

    func testRulesSitUnderAndThroughTheirWords() throws {
        let under = shape("plain under", underline: [NSRange(location: 6, length: 5)]), struck = shape("struck", strike: true)
        let line = try XCTUnwrap(BubblePreparedText.decorationFills(under, origins: [CGPoint(x: 7, y: 0)], thickness: 3, ink: ink).first)
        XCTAssertGreaterThan(line.rect.minX, 7)
        XCTAssertEqual(line.rect.minY, under.lines[0].frame.minY + 1)
        XCTAssertEqual(line.rect.height, 3)
        XCTAssertEqual(line.color, blue)
        let through = try XCTUnwrap(BubblePreparedText.decorationFills(struck, origins: [.zero], thickness: 1, ink: ink).first)
        XCTAssertLessThan(through.rect.minY, struck.lines[0].frame.minY)
    }

    func testLinkStrokesFollowEveryLineAndTheRightEdge() {
        let text = "one two three four five six", shape = shape(text, width: 60)
        XCTAssertGreaterThan(shape.lines.count, 2)
        let whole = NSRange(location: 0, length: (text as NSString).length)
        let fills = BubblePreparedText.linkStrokeFills([(whole, blue)], in: shape) { _, index in CGFloat(index) + 0.5 }
        XCTAssertEqual(fills.map(\.rect.minX), shape.lines.map(\.frame.minX))
        XCTAssertEqual(fills.map(\.rect.width), shape.lines.map { CGFloat(NSMaxRange($0.range)) + 1 })
        XCTAssertEqual(fills.map(\.rect.minY), shape.lines.map { $0.frame.minY + 1 })

        let hebrew = self.shape("שלום עולם גדול\nשלום")
        XCTAssertEqual(hebrew.lines.map(\.isRightToLeft), [true, true])
        let last = hebrew.lines[1]
        let stroke = BubblePreparedText.linkStrokeFills([(NSRange(location: last.range.location + 1, length: 2), blue)], in: hebrew) { _, _ in 2.5 }
        XCTAssertEqual(stroke.map(\.rect), [CGRect(x: last.frame.minX + 2 + hebrew.size.width - last.frame.width, y: last.frame.minY + 1, width: 1, height: 1)])
        XCTAssertTrue(BubblePreparedText.linkStrokeFills([(NSRange(location: 900, length: 4), blue)], in: hebrew) { _, _ in 0 }.isEmpty)
    }

    func testSpoilersAreSortedAndCutAtTheFold() {
        let shape = shape("first\nsecond\nthird"), first = NSRange(location: 0, length: 5), third = NSRange(location: 13, length: 5)
        XCTAssertEqual(BubblePreparedText.spoilerRects([third, first], in: shape).map(\.range), [first, third])
        let size = CGSize(width: shape.size.width, height: shape.lines[0].frame.maxY)
        func rects(wrapped: Bool) -> [(range: NSRange, rect: CGRect)] {
            let fold = ChatLoomDrawnTextFold(index: 0, size: size, isRevealed: true, canReveal: false, wrapped: wrapped, fadeOrigin: nil)
            return BubblePreparedText.spoilerRects([first, third], in: shape, fold: fold)
        }
        XCTAssertEqual(rects(wrapped: true).map(\.range), [first])
        XCTAssertEqual(rects(wrapped: false).map(\.range), [first, third])
        XCTAssertTrue(BubblePreparedText.spoilerRects([], in: shape).isEmpty)
    }

    func testEmojiKeepTheirPlaceAndSkipWhatIsHidden() {
        func emoji(_ location: Int, _ rect: CGRect, _ kind: BubbleTextEmoji.Kind = .custom) -> BubbleTextEmoji {
            BubbleTextEmoji(range: NSRange(location: location, length: 2), rect: rect, kind: kind)
        }
        let emojis = [emoji(0, CGRect(x: 0, y: 0, width: 20, height: 18)), emoji(2, CGRect(x: 20, y: 0, width: 20, height: 18), .avatar),
                      emoji(4, CGRect(x: 40, y: 0, width: 20, height: 18), .other), emoji(6, CGRect(x: 60, y: 0, width: 10, height: 18)),
                      emoji(8, CGRect(x: 0, y: 40, width: 20, height: 18)), emoji(10, CGRect(x: 80, y: 0, width: 20, height: 18))]
        let all = BubbleTextEmoji.placed(emojis, minWidth: 10) { $0 == 5 ? nil : "\($0)" }
        XCTAssertEqual(all.map(\.id), ["0", "1", "4"])
        XCTAssertEqual(all[1].rect, CGRect(x: 20, y: 3, width: 17, height: 17))
        func fold(_ fade: CGFloat?) -> ChatLoomDrawnTextFold {
            ChatLoomDrawnTextFold(index: 0, size: CGSize(width: 100, height: 45), isRevealed: false, canReveal: true, wrapped: true, fadeOrigin: fade)
        }
        XCTAssertEqual(BubbleTextEmoji.placed(emojis, fold: fold(10), minWidth: 10) { "\($0)" }.map(\.id), ["0", "1", "5"])
        XCTAssertTrue(BubbleTextEmoji.placed(emojis, fold: fold(nil), minWidth: 10) { "\($0)" }.isEmpty)
        let shape = shape("a🤡b"), text = BubblePreparedText(shape: shape, string: "a🤡b", emojis: [emojis[0]], features: .all)
        XCTAssertEqual(layout(text, shape)?.emojis.map(\.id), ["e0"])
        XCTAssertEqual(layout(text, shape, drawsEmoji: false)?.emojis.isEmpty, true)
    }

    func testOnlyLongCollapsableQuotesFold() {
        let long = "one\ntwo\nthree\nfour", closed = paragraph(long, collapsable: true)
        XCTAssertTrue(closed.canReveal && !closed.revealed)
        XCTAssertEqual(closed.visibleHeight, closed.shape.lines[1].frame.maxY + 8)
        let open = paragraph(long, collapsable: true, revealed: true)
        XCTAssertTrue(open.canReveal && open.revealed)
        XCTAssertEqual(open.visibleHeight, open.shape.size.height)
        for other in [paragraph("one\ntwo\nthree", collapsable: true), paragraph(long, collapsable: false), paragraph(long)] {
            XCTAssertTrue(!other.canReveal && other.revealed)
        }
        XCTAssertEqual(folded([closed]).blocks.first?.fold.fadeOrigin, closed.shape.lines[0].frame.maxY + 2)
        XCTAssertNil(folded([open]).blocks.first?.fold.fadeOrigin)
    }

    func testNarrowQuotesKeepRoomForOneLetter() {
        XCTAssertEqual(BubbleTextParagraph.measurementWidth(5, wrapsQuote: true), 29)
        XCTAssertEqual(BubbleTextParagraph.measurementWidth(5, wrapsQuote: false), 5)
        XCTAssertEqual(BubbleTextParagraph.measurementWidth(200, wrapsQuote: true), 200)
        let narrow = paragraph("narrow", width: BubbleTextParagraph.measurementWidth(5, wrapsQuote: true), collapsable: true)
        XCTAssertGreaterThan(narrow.shape.lines.count, 3)
        XCTAssertTrue(narrow.canReveal)
    }

    func testBlocksStackAndRepeatedTextGetsItsOwnName() {
        let paragraphs = [paragraph("before", index: 0), paragraph("quote", index: 1, collapsable: false), paragraph("quote", index: 2, collapsable: false)]
        let text = folded(paragraphs)
        XCTAssertEqual(text.blocks.map(\.text), [0, 1, 2])
        XCTAssertEqual(text.blocks.map(\.y), [0, paragraphs[0].visibleHeight, paragraphs[0].visibleHeight + paragraphs[1].visibleHeight])
        XCTAssertEqual(text.size.height, paragraphs.reduce(0) { $0 + $1.visibleHeight })
        XCTAssertEqual(text.lineCount, 3)
        XCTAssertTrue(text.lastLineIsBlock)
        let names = text.blocks.compactMap(\.fold.blockID)
        XCTAssertEqual(Set(names).count, 3)
        XCTAssertEqual(names[1].dropLast(), names[2].dropLast())
        XCTAssertTrue(folded(paragraphs, identifies: false).blocks.allSatisfy { $0.fold.blockID == nil })
        XCTAssertTrue(folded(paragraphs, features: [.emoji]).blocks.isEmpty)
        XCTAssertFalse(folded([paragraph("plain")]).lastLineIsBlock)
        XCTAssertNil(folded([]).lastLine)
    }

    func testOnlySpacingMayHaveNoWidth() {
        let blank = paragraph("\n", index: 0), quote = paragraph("quote", index: 1, collapsable: false)
        XCTAssertEqual(blank.shape.size.width, 0)
        let text = folded([blank, quote])
        XCTAssertEqual(text.blocks.map(\.text), [1])
        XCTAssertEqual(text.blocks.first?.y, blank.visibleHeight)
        let hidden = BubbleTextParagraph(shape: shape(""), string: "hidden", marks: blank.marks, quotes: [], index: 0, collapsable: nil, revealed: true)
        XCTAssertTrue(folded([hidden, quote]).blocks.isEmpty)
    }

    func testLayersNeedPlainBlocksOrKnownEmoji() {
        func layered(_ paragraphs: BubbleTextParagraph...) -> Bool? { folded(paragraphs).blocks.first?.fold.layered }
        func emoji(_ sticker: Sticker, loops: Bool = true, height: CGFloat = 20) -> BubbleTextEmoji {
            BubbleTextEmoji(range: NSRange(location: 0, length: 2), rect: CGRect(x: 0, y: 0, width: 20, height: height), kind: .custom, loops: loops, identity: sticker)
        }
        let known = Sticker(), long = "one\ntwo\nthree\nfour"
        XCTAssertEqual(layered(paragraph("plain")), true)
        XCTAssertEqual(layered(paragraph("plain", spoiler: true)), false)
        XCTAssertEqual(layered(paragraph("🤡", stickers: [known], emojis: [emoji(known)])), true)
        XCTAssertEqual(layered(paragraph("🤡", stickers: [Sticker()], emojis: [emoji(known)])), false)
        XCTAssertEqual(layered(paragraph("🤡", stickers: [known], emojis: [emoji(known, loops: false)])), false)
        XCTAssertEqual(layered(paragraph("🤡", stickers: [known], emojis: [emoji(known, height: 0)])), false)
        XCTAssertEqual(layered(paragraph(long, collapsable: true)), true)
        XCTAssertEqual(layered(paragraph("🤡", emojis: [emoji(known)]), paragraph(long, index: 1, collapsable: true)), false)
    }

    func testSelectionJoinsBlocks() {
        let paragraphs = [paragraph("before", index: 0), paragraph("quote", index: 1, collapsable: false), paragraph("after", index: 2)]
        let text = folded(paragraphs, ranges: [NSRange(location: 0, length: 6), NSRange(location: 7, length: 5), NSRange(location: 13, length: 5)])
        let missing = NSRange(location: NSNotFound, length: 0)
        XCTAssertNil(text.selectedRange { _ in nil })
        XCTAssertNil(text.selectedRange { _ in missing })
        XCTAssertEqual(text.selectedRange { $0 == 1 ? NSRange(location: 1, length: 90) : missing }, NSRange(location: 8, length: 4))
        XCTAssertEqual(text.selectedRange { [NSRange(location: 4, length: 2), nil, NSRange(location: 0, length: 3)][$0] }, NSRange(location: 4, length: 12))
    }
}
