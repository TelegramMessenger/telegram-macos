import AppKit
import CoreText
import InlineStickerLayer
import XCTest
import TGUIKit
@testable import StoriesUI

final class StoryStreamCaptionTests: XCTestCase {
    func testAuthorAndRankCaptionsMatchNativeGeometry() {
        let samples: [(String, NSFont)] = [
            ("     Alex", .medium(.text)),
            ("الرحلة والمستقبل", .medium(.text)),
            ("👩🏽‍🚀日本語 Мира", .medium(.text)),
            ("Liu  ", .medium(.text)),
            ("Admin", .normal(.small)),
            ("12", .normal(10)),
            ("", .medium(.text)),
        ]
        for (title, font) in samples {
            let source = NSAttributedString.initialize(string: title, color: .white, font: font)
            let native = TextViewLayout(source)
            native.measure(width: .greatestFiniteMagnitude)
            XCTAssertEqual(StoryStreamCaption(source).size, native.layoutSize, title)
        }
    }

    func testStarsChipsMatchEmbeddedTextGeometry() throws {
        let amount: Int64 = 1250
        for style in [StoryStreamStarsText.Style.amount, .badge] {
            let marker = "🤡"
            let source = NSMutableAttributedString(string: marker)
            source.addAttribute(.font, value: NSFont.normal(.text), range: source.range)
            source.addAttribute(TextInputAttributes.embedded, value: 1, range: source.range)
            let value = style == .amount ? String(amount) : amount.prettyNumber
            source.append(.initialize(string: value, color: style.color, font: .normal(style == .amount ? .text : .small)))
            let native = TextViewLayout(source, alignment: style == .amount ? .center : .left)
            native.measure(width: .greatestFiniteMagnitude)

            let hosted = try XCTUnwrap(StoryStreamStarsText(amount: amount, style: style))
            XCTAssertEqual(hosted.layout.size, native.layoutSize)
            let embedded = try XCTUnwrap(native.embeddedItems.first)
            XCTAssertEqual(hosted.iconFrame, embedded.rect.offsetBy(dx: style.iconOffset.x, dy: style.iconOffset.y))
            let nativeLine = try XCTUnwrap(native.lines.first)
            let penOffset = style == .amount ? CTLineGetPenOffsetForFlush(nativeLine.line, 0.5, Double(native.layoutSize.width)) : 0
            XCTAssertEqual(hosted.layout.origins.first?.x, nativeLine.frame.minX + penOffset)
        }
    }

    func testAmountChipKeepsBetaInsetsAndBadgeHasNone() throws {
        let amount = try XCTUnwrap(StoryStreamStarsText(amount: 9, style: .amount))
        XCTAssertEqual(StoryStreamStarsText.Style.amount.inset, CGSize(width: 3, height: 2))
        XCTAssertEqual(amount.style.color, .white)
        let badge = try XCTUnwrap(StoryStreamStarsText(amount: 1250, style: .badge))
        XCTAssertEqual(StoryStreamStarsText.Style.badge.inset, .zero)
        XCTAssertEqual(badge.style.color, NSColor.white.withAlphaComponent(0.6))
    }

    func testLiveBodyKeepsCopyMetadataWithoutExposingTextActions() throws {
        let source = NSMutableAttributedString(attributedString: .initialize(string: "Next stream starts soon", color: .white, font: .normal(.text)))
        let link = NSObject()
        let date = TextViewFormattedDateData(text: "soon", date: 100)
        let linkRange = NSRange(location: 0, length: 11)
        let dateRange = NSRange(location: 19, length: 4)
        source.addAttribute(.link, value: link, range: linkRange)
        source.addAttribute(TextInputAttributes.formattedDate, value: date, range: dateRange)
        source.addAttribute(.underlineStyle, value: 1, range: linkRange)

        let body = try XCTUnwrap(StoryStreamBodyText(text: source, width: 200, cutout: nil))
        XCTAssertEqual(body.text, source)
        XCTAssertTrue(body.text.attribute(.link, at: linkRange.location, effectiveRange: nil) as? NSObject === link)
        XCTAssertTrue(body.text.attribute(TextInputAttributes.formattedDate, at: dateRange.location, effectiveRange: nil) as? TextViewFormattedDateData === date)
        XCTAssertTrue(body.layout.links.isEmpty)
        XCTAssertFalse(body.layout.lineFills.flatMap { $0 }.isEmpty)
    }

    func testLiveBodyUsesBetaCutoutGeometry() throws {
        let source = NSAttributedString.initialize(string: "A longer message that wraps below the author name", color: .white, font: .normal(.text))
        for cutout: CGSize? in [nil, CGSize(width: 103, height: 20)] {
            let native = TextViewLayout(source, cutout: cutout.map { .init(topLeft: $0) })
            native.measure(width: 200)
            let body = try XCTUnwrap(StoryStreamBodyText(text: source, width: 200, cutout: cutout))
            XCTAssertEqual(body.layout.size, native.layoutSize)
            XCTAssertEqual(body.layout.origins.map(\.x), native.lines.map { $0.frame.minX })
            XCTAssertEqual(body.layout.origins.map(\.y), native.lines.map { $0.frame.minY })
        }
    }

    func testLiveBodyPreservesConcealedCustomEmojiPlacementAndPolicy() throws {
        let source = NSMutableAttributedString(attributedString: .initialize(string: "A hidden 🤡 returns", color: .white, font: .normal(.text)))
        let range = (source.string as NSString).range(of: "🤡")
        let spoiler = (source.string as NSString).range(of: "hidden 🤡")
        let item = InlineStickerItem(source: .attribute(.init(fileId: 42, file: nil, emoji: "👋🏽")), playPolicy: .onceEnd)
        source.addAttribute(TextInputAttributes.embedded, value: item, range: range)
        source.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: spoiler)
        let cutout = CGSize(width: 53, height: 20)
        let native = TextViewLayout(source, cutout: .init(topLeft: cutout))
        native.measure(width: 200)

        var identified: [InlineStickerItem] = []
        let body = try XCTUnwrap(StoryStreamBodyText(text: source, width: 200, cutout: cutout, emojiIdentifier: { index, item, _ in
            identified.append(item)
            return "emoji:\(index)"
        }))
        let emoji = try XCTUnwrap(body.layout.emojis.first)
        XCTAssertTrue(identified.first === item)
        XCTAssertEqual(identified.first?.playPolicy, .onceEnd)
        XCTAssertEqual(emoji.id, "emoji:0")
        XCTAssertEqual(emoji.rect, native.embeddedItems.first?.rect)
        XCTAssertTrue(body.layout.spoilers.contains { $0.rect.contains(CGPoint(x: emoji.rect.midX, y: emoji.rect.midY)) })
    }

    func testRightToLeftQuoteKeepsNativeEmbeddedPlacement() throws {
        let source = NSMutableAttributedString(attributedString: .initialize(string: "بث مباشر اليوم شاهد 🤡 والقادم في القناة صباح الأحد مع المزيد من الأخبار", color: .white, font: .normal(.text)))
        let range = (source.string as NSString).range(of: "🤡")
        let item = InlineStickerItem(source: .attribute(.init(fileId: 42, file: nil, emoji: "👋🏽")), playPolicy: .onceEnd)
        source.addAttribute(TextInputAttributes.embedded, value: item, range: range)
        source.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 1, colors: .init(main: .white)), range: source.range)
        let cutout = CGSize(width: 34, height: 20)
        let native = TextViewLayout(source, cutout: .init(topLeft: cutout))
        native.measure(width: 200)

        let body = try XCTUnwrap(StoryStreamBodyText(text: source, width: 200, cutout: cutout, emojiIdentifier: { index, _, _ in "emoji:\(index)" }))
        XCTAssertEqual(body.layout.size, native.layoutSize)
        XCTAssertEqual(body.layout.emojis.first?.rect, native.embeddedItems.first?.rect)
    }
}
