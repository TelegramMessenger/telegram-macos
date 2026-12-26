import Foundation
import ChatCompactRows
import ChatHistoryModel
import InlineStickerLayer
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomCore; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func textItem(_ message: Message, interaction: ChatInteraction, renderType: ChatItemRenderType = .bubble, width: CGFloat) throws -> ChatCompactTextItem {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: width, height: 0), entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil), message.text)
        _ = item.makeSize(width, oldWidth: 0)
        return item
    }

    private func drawnText(_ item: ChatCompactTextItem, width: CGFloat, _ name: String) throws -> String {
        let row = try XCTUnwrap(item.textRowLayout(width: width, textOffset: 0), name)
        XCTAssertFalse(row.hidesBody, name)
        return try ([row.body] + row.extras.parts.map(\.text).filter { $0.fold != nil }).map { text in
            let host = try XCTUnwrap(ChatLoomTextBubble.hostLayout(text.layout, drawingSize: text.drawingSize, paletteIdentity: 0, fold: text.fold), name)
            XCTAssertFalse(host.lines.isEmpty, name)
            return host.string as String
        }.joined()
    }

    private func visible(_ string: String) -> String { string.components(separatedBy: .whitespacesAndNewlines).joined() }

    func testEveryMessageTextAndStreamedDraftsAreDrawnCompletely() throws {
        let texts = ["a", "  leading and trailing  ", "\nfirst\n\n\nlast\n", "\u{200B}zero width start", "😀", "e\u{301}\u{302} combined", "مرحبا بالعالم 123 hello", "שלום\nhello\nעולם\nworld\nשלום", (1 ... 9).map { "Line \($0)" }.joined(separator: "\n"), String(repeating: "unbreakable", count: 60), String(repeating: "Several words to wrap. ", count: 30)]
        let types: [MessageTextEntityType?] = [nil, .Bold, .Spoiler, .Code, .Pre(language: nil), .Pre(language: "swift"), .BlockQuote(isCollapsed: false), .BlockQuote(isCollapsed: true), .CustomEmoji(stickerPack: nil, fileId: 77)]
        var rows = 0
        try cardContext { _, peer, interaction in
            for text in texts {
                let length = text.utf16.count
                for type in types {
                    for range in length > 12 ? [0 ..< length, 4 ..< length - 4] : [0 ..< length] {
                        rows += 1
                        let attrs = type.map { [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: range, type: $0)])] } ?? []
                        let msg = cardMessage(id: Int32(1000 + rows), chat: peer, media: []).withUpdatedText(text).withUpdatedAttributes(attrs)
                        for width: CGFloat in [260, 700] {
                            for render: ChatItemRenderType in [.bubble, .list] {
                                let item = try textItem(msg, interaction: interaction, renderType: render, width: width)
                                XCTAssertEqual(visible(try drawnText(item, width: width, "\(render) \(width)")), visible(item.text.string))
                            }
                        }
                    }
                }
            }
            let draft = TypingDraftMessageAttribute(randomId: 1, canStop: false, keepOnStop: false, isStopped: false)
            let steps = ["Ten", "Ten words", "Ten words arrive\nand wrap", "Ten words arrive\nand wrap " + String(repeating: "over several lines ", count: 12)]
            var heights: [CGFloat] = []
            for (index, text) in steps.enumerated() {
                let item = try textItem(cardMessage(id: 4242, chat: peer, media: []).withUpdatedText(text).withUpdatedAttributes([draft]).withUpdatedFlags([.Incoming]), interaction: interaction, width: 460)
                XCTAssertNotNil(item.foldedBody)
                if index == steps.count - 1 { XCTAssertNotNil(try XCTUnwrap(item.textRowLayout(width: 460, textOffset: 0)).body.fold?.reveal) }
                XCTAssertEqual(visible(try drawnText(item, width: 460, text)), visible(text))
                heights.append(item.height)
            }
            XCTAssertTrue(heights == heights.sorted() && heights.last! > heights.first!)
        }
        XCTAssertGreaterThan(rows, texts.count * types.count)
    }

    func testShowMoreShimmerNewsMeasurementAndAppUpdateSelection() throws {
        defer { ChatLoomDrawnRichTextShowMore.loading.removeAll() }
        try cardContext { _, peer, interaction in
            func richMsg(_ id: Int32, complete: Bool) -> Message {
                cardMessage(id: id, chat: peer, media: []).withUpdatedText("").withUpdatedAttributes([RichTextMessageAttribute(instantPage: InstantPage(blocks: [.paragraph(.plain("The first part of a long document"))], media: [:], isComplete: complete, rtl: false, url: "", views: nil), fullInstantPage: nil)])
            }
            let cut = richMsg(501, complete: false)
            for width: CGFloat in [300, 700] {
                for render: ChatItemRenderType in [.bubble, .list] {
                    let item = try textItem(cut, interaction: interaction, renderType: render, width: width)
                    func extras() throws -> ChatLoomTextBubble.Extras { try XCTUnwrap(item.textRowLayout(width: width, textOffset: 0)).extras }
                    let idle = try extras()
                    let text = try XCTUnwrap(idle.parts.first { $0.suffix == "rtmore" }).text
                    let anchor = try XCTUnwrap(idle.anchors.first { $0.id == "richtext:showMore" }).frame
                    let doc = try XCTUnwrap(idle.anchors.first { $0.id == "richtext" }).frame
                    XCTAssertTrue(text.layout.attributedString.string == L.chat.richTextShowMore && text.layout.lineCount == 1 && anchor == CGRect(origin: text.origin, size: text.layout.layoutSize) && anchor.origin == CGPoint(x: doc.minX, y: doc.maxY + ChatLoomDrawnRichText.showMoreTopInset) && !idle.rich.contains { $0.id == "rtmoreShimmer" })

                    ChatLoomDrawnRichTextShowMore.loading[cut.id] = MetaDisposable()
                    let loading = try extras()
                    let shimmer = try XCTUnwrap(loading.rich.first { $0.id == "rtmoreShimmer" })
                    let mask = try XCTUnwrap(TelegramTextLayout(text.layout.attributedString, width: .greatestFiniteMagnitude, lineLimit: 1).blockMask(color: .black))
                    let cachedShimmerName = try extras().rich.first { $0.id == "rtmoreShimmer" }?.name
                    XCTAssertTrue(shimmer.custom == ChatLoomDrawnPoll.shimmerKind && shimmer.frame == CGRect(origin: CGPoint(x: anchor.minX - 5, y: anchor.minY - 1), size: mask.backingSize) && shimmer.frame.maxX >= anchor.maxX && cachedShimmerName == shimmer.name && loading.parts.first { $0.suffix == "rtmore" }?.text.origin == text.origin)
                    ChatLoomDrawnRichTextShowMore.loading[cut.id] = nil
                    XCTAssertFalse(try extras().rich.contains { $0.id == "rtmoreShimmer" })
                }
            }
            let wholeExtras = try XCTUnwrap(try textItem(richMsg(502, complete: true), interaction: interaction, width: 460).textRowLayout(width: 460, textOffset: 0)).extras
            XCTAssertFalse(wholeExtras.parts.contains { $0.suffix == "rtmore" } || wholeExtras.anchors.contains { $0.id == "richtext:showMore" })

            let newsMsg = cardMessage(id: 601, chat: peer, media: []).withUpdatedText("A news post with a secret that is long enough to wrap in a narrow column").withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 19 ..< 25, type: .Spoiler)])])
            func previewItem(_ kind: ChatCompactTextItem.Preview?) throws -> ChatCompactTextItem {
                let m = kind == .message ? newsMsg.withUpdatedAttributes([]) : newsMsg
                return try XCTUnwrap(ChatCompactTextItem(CGSize(width: 500, height: 0), entry: .MessageEntry(m, m.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init()), interaction: interaction, presentation: theme, channelCommentButton: nil, preview: kind))
            }
            XCTAssertTrue(try previewItem(nil).newsInteractions == nil && previewItem(.message).newsInteractions == nil && previewItem(nil).newsText(width: 200) == nil)
            let news = try previewItem(.news)
            XCTAssertTrue(news.newsInteractions?.mayItems == true && news.previewText == nil)
            let narrow = try XCTUnwrap(news.newsText(width: 160))
            XCTAssertTrue(narrow.interactions === news.newsInteractions?.interactions && narrow === news.newsText(width: 160))
            narrow.selectedRange.range = NSRange(location: 2, length: 4)
            let wide = try XCTUnwrap(news.newsText(width: 900))
            XCTAssertTrue(wide !== narrow && wide.lineCount == 1 && narrow.lineCount > 1 && wide.selectedRange.range == NSRange(location: 2, length: 4))
            _ = news.makeSize(500, oldWidth: 0)
            let measured = try XCTUnwrap(news.previewText)
            let geo = try XCTUnwrap(news.geometry)
            XCTAssertTrue(measured === news.newsText(width: geo.blockWidth) && geo.contentSize.height >= measured.layoutSize.height)
        }

        let header = "Telegram 12.5 (123456)", text = header + "\n\u{2022} First change\n\u{2022} Second change"
        let servicePeer = user(servicePeerId, name: "Telegram")
        let interaction = ChatInteraction(chatLocation: .peer(servicePeer.id), context: try sharedCardAccount(), mode: .history)
        let msg = cardMessage(id: 701, chat: servicePeer, media: [], namespace: Namespaces.Message.Local).withUpdatedText(text).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [.init(range: 0 ..< header.utf16.count, type: .Bold), .init(range: 0 ..< header.utf16.count, type: .Custom(type: AppUpdateMessage.entityType))])]).withUpdatedAuthor(servicePeer).withUpdatedFlags([.Incoming])
        let item = try textItem(msg, interaction: interaction, width: 700)
        XCTAssertTrue(item.appUpdateLayout != nil && item.appUpdateCombinedSelection() == nil)
        let blocks = try XCTUnwrap(item.textRowLayout(width: 700, textOffset: 0)).extras.texts.filter { $0.role == .body }.map(\.layout)
        XCTAssertGreaterThan(blocks.count, 1)
        blocks[0].selectedRange.range = NSRange(location: 1, length: blocks[0].attributedString.length - 1)
        XCTAssertNil(item.appUpdateCombinedSelection())
        blocks[1].selectedRange.range = NSRange(location: 0, length: 1)
        let combined = try XCTUnwrap(item.appUpdateCombinedSelection())
        let expected = String(blocks[0].attributedString.string.dropFirst()) + "\n" + blocks[1].attributedString.string.prefix(1)
        XCTAssertTrue(combined.attributedString.string == expected && combined.selectedRange.range == NSRange(location: 0, length: expected.utf16.count) && combined.mayItems)
    }
}
