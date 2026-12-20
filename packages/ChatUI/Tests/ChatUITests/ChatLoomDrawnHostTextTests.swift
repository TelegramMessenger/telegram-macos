import AppKit
import ChatHistoryModel
import CoreText
import XCTest
import ColorPalette
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func expandableQuoteMessage(peer: Peer, media: [Media], id: Int32 = 1, group: MessageGroupInfo? = nil, quoteOnly: Bool = false) -> Message {
        let quote = "First line\nSecond line\nThird line\nFourth line\nFifth line"
        let text = quoteOnly ? quote : "Before the quote\n\(quote)\nAfter the quote"
        let range = (text as NSString).range(of: quote)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id),
                       globallyUniqueId: nil, groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, threadId: nil, timestamp: 1_800_000_000,
                       flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer,
                       text: text, attributes: [TextEntitiesMessageAttribute(entities: [
                        MessageTextEntity(range: range.location ..< NSMaxRange(range), type: .BlockQuote(isCollapsed: true))
                       ])], media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func expandableQuoteEntry(_ message: Message, revealed: Set<Int>) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil,
                      .init(nil, .init(quoteRevealed: revealed)))
    }

    private func expandableQuoteFile(id: Int64, music: Bool = false) -> TelegramMediaFile {
        var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: music ? "example.mp3" : "example.zip")]
        if music {
            attributes.append(.Audio(isVoice: false, duration: 12, title: "Track", performer: "Artist", waveform: nil))
        }
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil,
                                 resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                                 immediateThumbnailData: nil, mimeType: music ? "audio/mpeg" : "application/zip", size: 4096,
                                 attributes: attributes, alternativeRepresentations: [])
    }

    func testExpandableQuoteInDrawnMessageBody() throws {
        try assertExpandableQuoteInDrawnMessageBody(quoteOnly: false)
    }

    func testExpandableQuoteOnlyInDrawnMessageBody() throws {
        try assertExpandableQuoteInDrawnMessageBody(quoteOnly: true)
    }

    func testQuoteWithTrailingZeroWidthNoBreakSpaceStillDraws() throws {
        ChatHistoryModelHooks.install(.placeholder)
        try cardContext { _, peer, interaction in
            let quote = "Quoted text"
            let text = quote + "\n\u{FEFF}"
            let entity = MessageTextEntity(range: 0 ..< quote.utf16.count, type: .BlockQuote(isCollapsed: false))
            let message = plainTextMessage(chat: peer, text: text).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [entity])])
            let size = CGSize(width: 460, height: 0)
            let item = try XCTUnwrap(ChatCompactTextItem(size, entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = item.makeSize(size.width, oldWidth: 0)
            let bubble = try XCTUnwrap(ChatLoomTextBubble.make(item, width: size.width, textOffset: 0))
            XCTAssertEqual(bubble.body.layout.attributedString.string, quote)
            XCTAssertEqual(item.text.string, text)
        }
    }

    private func assertExpandableQuoteInDrawnMessageBody(quoteOnly: Bool) throws {
        try cardContext { _, peer, interaction in
            let message = expandableQuoteMessage(peer: peer, media: [], quoteOnly: quoteOnly)
            let block = quoteOnly ? 0 : 1
            let size = CGSize(width: 460, height: 0)
            var revealed: Set<Int> = []
            interaction.toggleQuote = { index in
                XCTAssertEqual(index, QuoteMessageIndex(messageId: message.id, index: block))
                revealed.insert(index.index)
            }
            func row() throws -> (ChatCompactTextItem, ChatLoomDrawnTextRun, Double) {
                let item = try XCTUnwrap(ChatCompactTextItem(size, entry: expandableQuoteEntry(message, revealed: revealed),
                                                            interaction: interaction, presentation: theme, channelCommentButton: nil))
                _ = item.makeSize(size.width, oldWidth: 0)
                let bubble = try XCTUnwrap(ChatLoomTextBubble.make(item, width: size.width, textOffset: 0))
                let owner = ChatLoomDrawnRows(textOffset: 0)
                owner.begin(item, key: 1, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(bubble))
                defer { owner.end(item) }
                let layout = try XCTUnwrap(owner.registration(for: 1))
                let run = try XCTUnwrap(layout.textRuns.first { $0.kind == .quoteExpand(block: block) })
                XCTAssertEqual(run.part, quoteOnly ? "t" : "t1")
                XCTAssertTrue(layout.regions.contains { $0.region == .quoteExpand && $0.frame == run.frame })
                let height = try XCTUnwrap(registeredQuoteHeight(layout.value, block: block, quoteIsBody: quoteOnly))
                return (item, run, height)
            }
            let (collapsed, run, collapsedHeight) = try row()
            XCTAssertEqual(run.layout.lines.count, 5)
            XCTAssertEqual(collapsedHeight, Double(run.frame.height))
            XCTAssertLessThan(collapsedHeight, Double(run.layout.layoutSize.height))
            XCTAssertTrue(run.perform(item: collapsed, window: nil))
            let (expanded, expandedRun, expandedHeight) = try row()
            XCTAssertEqual(expandedHeight, Double(expandedRun.layout.layoutSize.height))
            XCTAssertGreaterThan(expandedHeight, collapsedHeight)
            XCTAssertGreaterThan(expanded.height, collapsed.height)
        }
    }

    func registeredQuoteHeight(_ value: Value, block: Int, quoteIsBody: Bool = false) -> Double? {
        guard case let .record(row) = value, let blocks = row["blocks"]?.asList else { return nil }
        let key = "q\(block)"
        for value in blocks {
            guard case let .record(part) = value,
                  case let .record(fold)? = part["f"],
                  fold["k"]?.asString == key else { continue }
            if quoteIsBody {
                XCTAssertEqual(row["tf"], part["f"])
            }
            return fold["h"]?.asDouble
        }
        return nil
    }

    func testExpandableQuoteInDrawnPhotoCaption() throws {
        try cardContext { _, peer, interaction in
            let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 1), representations: [
                TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: LocalFileMediaResource(fileId: 1),
                                                 progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let message = expandableQuoteMessage(peer: peer, media: [photo])
            let size = CGSize(width: 460, height: 0)
            let store = ChatLoomVisualStore(owner: nil)
            var revealed: Set<Int> = []
            interaction.toggleQuote = { index in
                XCTAssertEqual(index, QuoteMessageIndex(messageId: message.id, index: 1))
                revealed.insert(index.index)
            }
            func row() throws -> (ChatCompactMediaItem, ChatLoomTextBubble.Registered) {
                let item = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: expandableQuoteEntry(message, revealed: revealed),
                                                                  interaction: interaction, presentation: theme))
                let visual = try XCTUnwrap(ChatLoomVisualBubble.makeCompact(item, key: 1, store: store, textOffset: 0))
                let admission = visual.admit(key: 1, prefix: "caption", palette: LoomTheme.light.identity, registry: LoomHostText(),
                                             images: ChatLoomBubbleImages(limit: 64), shape: .masked, store: store,
                                             remainingEntries: 64, remainingCost: Int.max, observeAdmission: nil)
                let layout: ChatLoomTextBubble.Registered?
                if case let .registered(registered) = admission {
                    layout = registered
                } else {
                    layout = nil
                }
                return (item, try XCTUnwrap(layout, "Caption failed admission: \(admission)"))
            }
            let (collapsed, layout) = try row()
            let run = try XCTUnwrap(layout.textRuns.first { $0.kind == .quoteExpand(block: 1) })
            XCTAssertEqual(run.layout.lines.count, 5)
            XCTAssertLessThan(run.frame.height, run.layout.layoutSize.height)
            XCTAssertTrue(layout.regions.contains { $0.region == .quoteExpand && $0.frame == run.frame })
            guard case let .record(record) = layout.value,
                  let parts = record["parts"]?.asList,
                  let part = parts.compactMap({ value -> LoomRecord? in
                      if case let .record(record) = value, record["k"]?.asString == run.part { return record }
                      return nil
                  }).first,
                  case let .record(fold)? = part["f"] else {
                return XCTFail("The caption's expand region must have a matching Loom fold")
            }
            XCTAssertEqual(fold["h"]?.asDouble, Double(run.frame.height))
            XCTAssertTrue(run.perform(item: collapsed, window: nil))
            let (expanded, expandedLayout) = try row()
            let expandedRun = try XCTUnwrap(expandedLayout.textRuns.first { $0.kind == .quoteExpand(block: 1) })
            XCTAssertEqual(expandedRun.frame.height, expandedRun.layout.layoutSize.height)
            XCTAssertGreaterThan(expanded.height, collapsed.height)
        }
    }

    func testExpandableQuoteInDrawnAudioAndFileCaptions() throws {
        try cardContext { _, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            for music in [false, true] {
                let file = expandableQuoteFile(id: music ? 2 : 1, music: music)
                let message = expandableQuoteMessage(peer: peer, media: [file])
                var revealed: Set<Int> = []
                interaction.toggleQuote = { index in
                    XCTAssertEqual(index, QuoteMessageIndex(messageId: message.id, index: 1))
                    revealed.insert(index.index)
                }
                func row() throws -> (ChatHistoryMessageRow, ChatLoomDrawnAudio) {
                    let entry = expandableQuoteEntry(message, revealed: revealed)
                    let item: ChatHistoryMessageRow
                    if music {
                        item = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry, interaction: interaction, presentation: theme))
                    } else {
                        item = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry, interaction: interaction, presentation: theme))
                    }
                    return (item, try XCTUnwrap(item.audioRow(width: size.width, live: nil)))
                }
                let (collapsed, layout) = try row()
                let run = try XCTUnwrap(layout.textRuns.first { $0.kind == .quoteExpand(block: 1) })
                XCTAssertLessThan(run.frame.height, run.layout.layoutSize.height)
                XCTAssertTrue(run.perform(item: collapsed, window: nil))
                let (expanded, expandedLayout) = try row()
                let expandedRun = try XCTUnwrap(expandedLayout.textRuns.first { $0.kind == .quoteExpand(block: 1) })
                XCTAssertEqual(expandedRun.frame.height, expandedRun.layout.layoutSize.height)
                XCTAssertGreaterThan(expanded.height, collapsed.height)
            }
        }
    }

    func testExpandableQuoteInTheSecondFileOfAnAlbum() throws {
        try cardContext { _, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let group = MessageGroupInfo(stableId: 31)
            let first = expandableQuoteMessage(peer: peer, media: [expandableQuoteFile(id: 1)], id: 1, group: group)
            let second = expandableQuoteMessage(peer: peer, media: [expandableQuoteFile(id: 2)], id: 2, group: group)
            var revealed: Set<Int> = []
            interaction.toggleQuote = { index in
                XCTAssertEqual(index, QuoteMessageIndex(messageId: second.id, index: 1))
                revealed.insert(index.index)
            }
            func row() throws -> (ChatCompactGroupedAudioItem, ChatLoomDrawnAudio) {
                let entry = ChatHistoryEntry.groupedPhotos([expandableQuoteEntry(first, revealed: []),
                                                            expandableQuoteEntry(second, revealed: revealed)], groupInfo: group)
                let item = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: entry, interaction: interaction, presentation: theme))
                return (item, try XCTUnwrap(item.audioRow(width: size.width, live: nil)))
            }
            let (collapsed, layout) = try row()
            let quotes = layout.textRuns.filter { $0.kind == .quoteExpand(block: 1) }
            XCTAssertEqual(quotes.count, 2)
            let run = try XCTUnwrap(quotes.last)
            XCTAssertLessThan(run.frame.height, run.layout.layoutSize.height)
            XCTAssertTrue(run.perform(item: collapsed, window: nil))
            let (expanded, expandedLayout) = try row()
            let expandedQuotes = expandedLayout.textRuns.filter { $0.kind == .quoteExpand(block: 1) }
            let firstQuote = try XCTUnwrap(expandedQuotes.first)
            XCTAssertLessThan(firstQuote.frame.height, firstQuote.layout.layoutSize.height)
            let expandedRun = try XCTUnwrap(expandedQuotes.last)
            XCTAssertEqual(expandedRun.frame.height, expandedRun.layout.layoutSize.height)
            XCTAssertGreaterThan(expanded.height, collapsed.height)
        }
    }
}

final class ChatLoomDrawnHostTextTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.black]

    private func measured(_ string: NSAttributedString, width: CGFloat = 260, spoilerColor: NSColor = .red,
                          revealed: Bool = false, bigEmoji: Bool = false) -> TextViewLayout {
        let layout = TextViewLayout(string, spoilerColor: spoilerColor, isSpoilerRevealed: revealed)
        layout.measure(width: width, isBigEmoji: bigEmoji)
        return layout
    }

    private func string(_ text: String, _ ranges: [(NSRange, [NSAttributedString.Key: Any])]) -> NSAttributedString {
        let mutable = NSMutableAttributedString(string: text, attributes: base)
        for (range, attributes) in ranges { mutable.addAttributes(attributes, range: range) }
        return mutable
    }

    private func host(_ layout: TextViewLayout, families: ChatLoomBubbleFamilies = .richText,
                      fold: ChatLoomDrawnTextFold? = nil) -> LoomHostTextLayout? {
        ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 11, families: families, fold: fold)
    }

    private func canvas(_ size: CGSize) throws -> CGContext {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        return ctx
    }

    private func alpha(_ ctx: CGContext, _ x: Int, _ y: Int) -> UInt8 {
        let bytes = ctx.data!.assumingMemoryBound(to: UInt8.self)
        return bytes[y * ctx.bytesPerRow + x * 4 + 3]
    }

    private func image(_ size: CGSize, alpha: CGFloat = 1) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: alpha))
        ctx.fill(CGRect(origin: .zero, size: size))
        return try XCTUnwrap(ctx.makeImage())
    }

    func testFeatureAndFamilyListsRoundTripWithRichText() {
        XCTAssertEqual(ChatLoomHostTextFeatures(list: "spoilers, emoji"), [.spoilers, .emoji])
        XCTAssertEqual(ChatLoomHostTextFeatures(list: ChatLoomHostTextFeatures.all.list), .all)
        XCTAssertEqual(ChatLoomHostTextFeatures(list: "nope"), [])
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "richtext"), .richText)
        XCTAssertTrue(ChatLoomBubbleFamilies.all.contains(.richText))
        XCTAssertTrue(ChatLoomBubbleFamilies.all.list.contains("richtext"))
    }

    func testRichKeysAreVouchedOnlyWithTheRichTextFamily() {
        XCTAssertTrue(ChatLoomTextBubble.AttributeKeys.vouched(.richText).isSuperset(of: ChatLoomDrawnHostText.keys))
        XCTAssertTrue(ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]).isDisjoint(with: ChatLoomDrawnHostText.keys))
        for key in [TextInputAttributes.spoiler, TextInputAttributes.quote, TextInputAttributes.code, TextInputAttributes.customEmoji,
                    TextInputAttributes.embedded, NSAttributedString.Key.hexColorMark, NSAttributedString.Key.hexColorMarkDimensions] {
            XCTAssertTrue(ChatLoomDrawnHostText.keys.contains(key.rawValue), key.rawValue)
        }
    }

    func testSpoilersCarryTheLegacyFramesTintAndRevealState() throws {
        let source = string("Hidden words stay under dust", [(NSRange(location: 0, length: 12), [TextInputAttributes.spoiler: true as NSNumber])])
        let layout = measured(source)
        XCTAssertEqual(ChatLoomTextBubble.textFamilies(layout), .richText)
        XCTAssertNil(host(layout, families: [.links, .entities]))
        let drawn = try XCTUnwrap(host(layout))
        XCTAssertFalse(drawn.spoilers.isEmpty)
        XCTAssertEqual(drawn.spoilers.map { $0.rect }, layout.hiddenSpoilerFrames.map { $0.frame })
        XCTAssertEqual(drawn.spoilers.map { $0.range }, layout.hiddenSpoilerFrames.map { $0.range })
        XCTAssertEqual(drawn.spoilerColor, NSColor.red.withAlphaComponent(1).cgColor)
        XCTAssertNil(drawn.decoration)

        let revealed = try XCTUnwrap(host(measured(source, revealed: true)))
        XCTAssertTrue(revealed.spoilers.isEmpty)
        XCTAssertFalse(ChatLoomDrawnHostText.admissible(layout, features: [.quotes, .code]))
        XCTAssertTrue(ChatLoomDrawnHostText.admissible(layout, features: [.spoilers]))

        let runs = ChatLoomDrawnHostText.runs(part: "t", layout: layout, origin: CGPoint(x: 7, y: 9), fold: nil, messageId: nil)
        XCTAssertEqual(runs.map { $0.kind }, Array(repeating: .spoiler, count: layout.hiddenSpoilerFrames.count))
        XCTAssertEqual(runs.map { $0.frame }, layout.hiddenSpoilerFrames.map { $0.frame.offsetBy(dx: 7, dy: 9) })
        XCTAssertTrue(runs.allSatisfy { $0.region == .spoiler && $0.part == "t" })
    }

    func testHexMarksDrawAfterLinkStrokesAsBackgroundFills() throws {
        let source = string("Colour #ff0000 mark", [(NSRange(location: 7, length: 7), [
            NSAttributedString.Key.hexColorMark: NSColor.red, NSAttributedString.Key.hexColorMarkDimensions: NSSize(width: 20, height: 20)
        ])])
        let layout = measured(source)
        XCTAssertTrue(layout.hasHexColorMarks)
        XCTAssertEqual(ChatLoomTextBubble.textFamilies(layout), .richText)
        let drawn = try XCTUnwrap(host(layout))
        XCTAssertEqual(drawn.backgroundFills.map { $0.rect }, layout.linkStrokeFills.map { $0.frame } + layout.hexColorFills.map { $0.frame })
        XCTAssertFalse(ChatLoomDrawnHostText.admissible(layout, features: [.spoilers]))
    }

    private func quoteLayout() -> TextViewLayout {
        let header = TextNode.layoutText(.initialize(string: "swift", color: .red, font: .medium(.text)), nil, 1, .end,
                                         NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
        let quote = TextViewBlockQuoteData(id: 1, colors: PeerNameColors.Colors(main: .blue, secondary: nil, tertiary: nil), space: 4)
        let code = TextViewBlockQuoteData(id: 2, colors: PeerNameColors.Colors(main: .red, secondary: nil, tertiary: .black), isCode: true, space: 4, header: header)
        let text = "A quoted line of text\nlet value = 42"
        let quoted = (text as NSString).range(of: "A quoted line of text")
        let coded = (text as NSString).range(of: "let value = 42")
        return measured(string(text, [
            (quoted, [TextInputAttributes.quote: quote]),
            (coded, [TextInputAttributes.quote: code, TextInputAttributes.code: "swift", TextInputAttributes.monospace: true as NSNumber])
        ]))
    }

    func testQuotesAndCodeBlocksPaintTheLegacyChromeUnderTheGlyphs() throws {
        let layout = quoteLayout()
        XCTAssertEqual(layout.blockQuotes.count, 2)
        XCTAssertEqual(ChatLoomTextBubble.textFamilies(layout), [.richText, .entities])
        XCTAssertNil(host(layout))
        let drawn = try XCTUnwrap(host(layout, families: [.richText, .entities]))
        let decoration = try XCTUnwrap(drawn.decoration)
        let frames = layout.blockQuotes.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        XCTAssertEqual(decoration.bounds, frames)

        let painter = try XCTUnwrap(ChatLoomDrawnTextPainter.make(layout, fold: nil))
        XCTAssertFalse(painter.folding)
        XCTAssertNil(painter.clip)
        XCTAssertNotNil(painter.quotes.first?.icon)
        XCTAssertNil(painter.quotes.last?.icon)
        XCTAssertNotNil(painter.quotes.last?.header)

        let size = CGSize(width: ceil(layout.layoutSize.width) + 4, height: ceil(layout.layoutSize.height) + 4)
        let full = try canvas(size)
        var glyphCalls = 0
        painter.draw(full, pass: .full) { glyphCalls += 1 }
        XCTAssertEqual(glyphCalls, 1)
        let inside = layout.blockQuotes[0].frame
        XCTAssertGreaterThan(alpha(full, Int(inside.midX), Int(inside.maxY - 2)), 0)

        let only = try canvas(size)
        painter.draw(only, pass: .glyphsOnly) { glyphCalls += 1 }
        XCTAssertEqual(glyphCalls, 2)
        XCTAssertEqual(alpha(only, Int(inside.midX), Int(inside.maxY - 2)), 0)

        let runs = ChatLoomDrawnHostText.runs(part: "t1", layout: layout, origin: CGPoint(x: 3, y: 5), fold: nil, messageId: nil)
        let code = layout.blockQuotes[1]
        XCTAssertEqual(runs.map { $0.kind }, [.codeCopy(quote: 1)])
        XCTAssertEqual(runs.first?.frame, CGRect(x: code.frame.minX + 3, y: code.frame.minY + 5, width: code.frame.width, height: code.headerInset + 2))
        XCTAssertEqual(runs.first?.region, .codeCopy)
    }

    func testFeatureSwitchesRejectQuotesAndCodeIndependently() {
        let layout = quoteLayout()
        XCTAssertFalse(ChatLoomDrawnHostText.admissible(layout, features: [.quotes]))
        XCTAssertFalse(ChatLoomDrawnHostText.admissible(layout, features: [.code]))
        XCTAssertTrue(ChatLoomDrawnHostText.admissible(layout, features: [.quotes, .code]))
    }

    func testFoldedBodyPreservesBlankLineSpacingAndQuoteIndices() throws {
        let blank = measured(string("\n", []))
        let paragraph = measured(string("Release notes", []))
        let quote = quoteLayout()
        let layouts = [blank, paragraph, blank, quote, blank]
        XCTAssertEqual(blank.layoutSize.width, 0)
        XCTAssertGreaterThan(blank.layoutSize.height, 0)

        let blocks = try XCTUnwrap(ChatLoomDrawnHostText.placeBodyBlocks(count: layouts.count, features: .all) { index in
            let text = layouts[index]
            return (text, ChatLoomDrawnTextFold(index: index, size: text.layoutSize, isRevealed: true, canReveal: false,
                                               wrapped: text.hasBlockQuotes, mask: nil, arrow: nil))
        })
        XCTAssertEqual(blocks.map { $0.fold.index }, [1, 3])
        XCTAssertEqual(blocks.map { $0.y }, [blank.layoutSize.height, 2 * blank.layoutSize.height + paragraph.layoutSize.height])
        let families = try XCTUnwrap(ChatLoomDrawnHostText.bodyFamilies(blocks, ChatLoomTextBubble.textFamilies))
        for block in blocks {
            XCTAssertNotNil(host(block.text, families: families, fold: block.fold))
        }
    }

    func testFoldedBodyRejectsZeroWidthVisibleContent() {
        let text = measured(string("Release notes", []))
        let size = CGSize(width: 0, height: text.layoutSize.height)
        let blocks = ChatLoomDrawnHostText.placeBodyBlocks(count: 1, features: .all) { index in
            (text, ChatLoomDrawnTextFold(index: index, size: size, isRevealed: true, canReveal: false, wrapped: false, mask: nil, arrow: nil))
        }
        XCTAssertNil(blocks)
    }

    func testCollapsedFoldClipsFadesPaintsQuotesOverGlyphsAndOffersExpand() throws {
        let quote = TextViewBlockQuoteData(id: 3, colors: PeerNameColors.Colors(main: .blue, secondary: nil, tertiary: nil), space: 4, collapsable: true)
        let text = (0 ..< 6).map { "Collapsed quote line \($0)" }.joined(separator: "\n")
        let layout = measured(string(text, [(NSRange(location: 0, length: (text as NSString).length), [TextInputAttributes.quote: quote])]))
        XCTAssertGreaterThan(layout.lines.count, 3)
        let size = CGSize(width: layout.layoutSize.width, height: layout.lines[1].frame.maxY + 8)
        let fold = ChatLoomDrawnTextFold(index: 2, size: size, isRevealed: false, canReveal: true, wrapped: true,
                                         mask: try image(CGSize(width: size.width, height: size.height - 5)),
                                         arrow: try image(CGSize(width: 10, height: 7)))
        XCTAssertEqual(fold.arrowFrame, CGRect(x: size.width - 15, y: size.height - 13, width: 10, height: 7))
        XCTAssertEqual(fold.fadeFrame, CGRect(x: 0, y: 0, width: size.width, height: size.height - 5))
        XCTAssertNotNil(fold.clip)

        let drawn = try XCTUnwrap(host(layout, fold: fold))
        XCTAssertEqual(drawn.size, CGSize(width: ceil(size.width), height: ceil(size.height)))
        let painter = try XCTUnwrap(ChatLoomDrawnTextPainter.make(layout, fold: fold))
        XCTAssertTrue(painter.folding)
        XCTAssertTrue(painter.quotesOverGlyphs, "FoldingTextView stacks its quote layer above the text view")
        XCTAssertNotNil(painter.fade)
        XCTAssertNotNil(painter.arrow)
        let layeredFold = ChatLoomDrawnTextFold(index: 2, size: size, isRevealed: false, canReveal: true, wrapped: true,
                                                mask: fold.mask, arrow: fold.arrow, layered: true)
        XCTAssertFalse(try XCTUnwrap(ChatLoomDrawnTextPainter.make(layout, fold: layeredFold)).quotesOverGlyphs,
                       "ChatLayerTextNode inserts the folding background below its drawing layer")

        let canvasSize = CGSize(width: ceil(layout.layoutSize.width) + 4, height: ceil(layout.layoutSize.height) + 4)
        let ctx = try canvas(canvasSize)
        painter.draw(ctx, pass: .full) {
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(origin: .zero, size: canvasSize))
        }
        XCTAssertLessThan(alpha(ctx, Int(size.width / 2), Int(size.height - 2)), 64, "glyphs below the fade frame are masked, only the quote tint remains")
        XCTAssertEqual(alpha(ctx, Int(size.width / 2), Int(size.height + 4)), 0, "nothing draws below the fold")
        XCTAssertEqual(alpha(ctx, 20, 6), 255, "the visible top keeps full glyph ink")

        let runs = ChatLoomDrawnHostText.runs(part: "t2", layout: layout, origin: CGPoint(x: 1, y: 2), fold: fold, messageId: nil)
        XCTAssertEqual(runs.map { $0.kind }, [.quoteExpand(block: 2)])
        XCTAssertEqual(runs.first?.frame, CGRect(origin: CGPoint(x: 1, y: 2), size: size))
    }

    func testOriginsApplyTheLegacyBigEmojiLiftAndRtlQuoteShift() throws {
        let emoji = measured(string("😀😀", []), bigEmoji: true)
        XCTAssertTrue(emoji.isBigEmoji)
        let line = try XCTUnwrap(emoji.lines.first)
        XCTAssertEqual(ChatLoomDrawnHostText.origins(emoji, drawingSize: emoji.layoutSize).first?.y, line.frame.minY - 4)

        let quote = TextViewBlockQuoteData(id: 4, colors: PeerNameColors.Colors(main: .blue, secondary: nil, tertiary: nil), space: 4)
        let text = "שלום עולם וכל יושביו"
        let rtl = measured(string(text, [(NSRange(location: 0, length: (text as NSString).length), [TextInputAttributes.quote: quote])]))
        let first = try XCTUnwrap(rtl.lines.first)
        try XCTSkipUnless(first.isRTL && rtl.blockQuotes.contains { $0.frame.contains(first.frame.origin) })
        let pen = CGFloat(CTLineGetPenOffsetForFlush(first.line, first.penFlush, Double(rtl.layoutSize.width)))
        XCTAssertEqual(ChatLoomDrawnHostText.origins(rtl, drawingSize: rtl.layoutSize).first?.x, pen + first.frame.minX - 28)
    }

    func testInlineEmojiRegisterLegacyRectsAndStableIDs() throws {
        let attribute = TextInputTextCustomEmojiAttribute(fileId: 77, file: nil, emoji: "😀")
        let sticker = InlineStickerItem(source: .attribute(attribute))
        let source = string("Hi 🤡 there", [(NSRange(location: 3, length: 2), [TextInputAttributes.embedded: sticker])])
        let layout = measured(source)
        let items = layout.embeddedItems.filter { $0.rect.width > 10 }
        XCTAssertFalse(items.isEmpty)
        XCTAssertEqual(ChatLoomTextBubble.textFamilies(layout), .richText)
        let drawn = try XCTUnwrap(host(layout))
        XCTAssertEqual(drawn.emojis.map { $0.rect }, items.map(\.rect))
        XCTAssertTrue(drawn.emojis.allSatisfy { $0.id.hasPrefix("chathost:e:77:") })
        XCTAssertTrue(drawn.emojis.allSatisfy { ChatLoomDrawnInlineEmoji.isRegistered($0.id) })
        XCTAssertEqual(ChatLoomDrawnInlineEmoji.register(sticker, textColor: .black), ChatLoomDrawnInlineEmoji.register(sticker, textColor: .black))
        XCTAssertNotEqual(ChatLoomDrawnInlineEmoji.register(sticker, textColor: .black), ChatLoomDrawnInlineEmoji.register(sticker, textColor: .white))
        XCTAssertNil(ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .rendered(try image(CGSize(width: 4, height: 4)))), textColor: .black))
        XCTAssertFalse(ChatLoomDrawnHostText.admissible(layout, features: [.spoilers]))

        let source2 = ChatLoomDrawnInlineEmoji()
        XCTAssertNil(source2.inlineMedia("lottie:none", size: CGSize(width: 20, height: 20), tint: CGColor(gray: 0, alpha: 1)))
        XCTAssertFalse(source2.handles("emoji:77"))
    }

    func testSearchHighlightsPaintTheLegacyRectsUnderTheGlyphs() throws {
        let layout = measured(string("Find the needle in this haystack text", []))
        layout.additionalSelections = [TextSelectedRange(range: NSRange(location: 9, length: 6), color: .green, def: false)]
        XCTAssertEqual(ChatLoomTextBubble.textFamilies(layout), .richText)
        XCTAssertFalse(ChatLoomDrawnHostText.admissible(layout, features: [.spoilers]))
        let rects = ChatLoomDrawnHostText.highlights(layout, drawingSize: layout.layoutSize)
        let line = try XCTUnwrap(layout.lines.first)
        let start = CTLineGetOffsetForStringIndex(line.line, 9, nil)
        let end = CTLineGetOffsetForStringIndex(line.line, 15, nil)
        XCTAssertEqual(rects.count, 1)
        XCTAssertEqual(rects.first?.rect.minX, start)
        XCTAssertEqual(rects.first?.rect.width, end - start)
        XCTAssertEqual(rects.first?.rect.minY, line.frame.minY - line.frame.height + line.frame.height * 0.12)
        XCTAssertEqual(rects.first?.color, NSColor.green.cgColor)
        let painter = try XCTUnwrap(ChatLoomDrawnTextPainter.make(layout, fold: nil))
        XCTAssertEqual(painter.highlights.count, 1)
        XCTAssertNotNil(try XCTUnwrap(host(layout)).decoration)
    }

    func testBlurredLayoutsSkipTheBlockFillAndExposeTheMask() throws {
        let layout = measured(string("Service text with a block", []))
        layout.generateAutoBlock(backgroundColor: .gray)
        XCTAssertTrue(layout.hasBlock)
        XCTAssertNotNil(try XCTUnwrap(ChatLoomDrawnTextPainter.make(layout, fold: nil)).fill)
        XCTAssertNil(ChatLoomDrawnHostText.blurMask(layout))
        ChatLoomDrawnHostText.setLegacy(.init(blurBackground: true), for: layout)
        XCTAssertNil(ChatLoomDrawnTextPainter.make(layout, fold: nil)?.fill)
        XCTAssertNotNil(ChatLoomDrawnHostText.blurMask(layout))
        ChatLoomDrawnHostText.setLegacy(nil, for: layout)
        XCTAssertNotNil(try XCTUnwrap(ChatLoomDrawnTextPainter.make(layout, fold: nil)).fill)
    }

    func testLegacyOptionsBelongToOneLayoutInstance() {
        let first = measured(string("Same text", []))
        let second = measured(string("Same text", []))
        XCTAssertTrue(first == second)
        ChatLoomDrawnHostText.setLegacy(.init(blurBackground: true), for: first)
        XCTAssertTrue(ChatLoomDrawnHostText.legacy(for: first).blurBackground)
        XCTAssertFalse(ChatLoomDrawnHostText.legacy(for: second).blurBackground)
        ChatLoomDrawnHostText.setLegacy(nil, for: first)
    }

    func testCollapsedFoldWithoutAMaskHidesGlyphsAndFoldRecordsCarryTheClip() throws {
        let quote = TextViewBlockQuoteData(id: 5, colors: PeerNameColors.Colors(main: .blue, secondary: nil, tertiary: nil), space: 4, collapsable: true)
        let text = (0 ..< 6).map { "Hidden quote line \($0)" }.joined(separator: "\n")
        let layout = measured(string(text, [(NSRange(location: 0, length: (text as NSString).length), [TextInputAttributes.quote: quote])]))
        let size = CGSize(width: layout.layoutSize.width, height: layout.lines[1].frame.maxY + 8)
        let fold = ChatLoomDrawnTextFold(index: 0, size: size, isRevealed: false, canReveal: true, wrapped: true, mask: nil, arrow: try image(CGSize(width: 10, height: 7)))
        XCTAssertTrue(fold.hidesGlyphs)
        let painter = try XCTUnwrap(ChatLoomDrawnTextPainter.make(layout, fold: fold))
        var glyphCalls = 0
        painter.draw(try canvas(CGSize(width: 400, height: 200)), pass: .full) { glyphCalls += 1 }
        XCTAssertEqual(glyphCalls, 0)
        guard case let .record(record) = fold.record else { return XCTFail("a foldable block publishes its clip record") }
        XCTAssertEqual(record["h"]?.asDouble, Double(size.height))
        XCTAssertEqual(record["w"]?.asDouble, Double(size.width))
        XCTAssertEqual(record["r"]?.asDouble, 4)
        XCTAssertEqual(record["k"]?.asString, "q0")
        let plain = ChatLoomDrawnTextFold(index: 1, size: size, isRevealed: true, canReveal: false, wrapped: true, mask: nil, arrow: nil)
        XCTAssertEqual(plain.record, .null)
    }

    func testRevealOffsetsMapGlyphCountsToUtf16Offsets() {
        let layout = measured(string("Ab 😀 cd", []))
        XCTAssertEqual(ChatLoomDrawnTextReveal.offset(layout, glyphs: 0), 0)
        XCTAssertEqual(ChatLoomDrawnTextReveal.offset(layout, glyphs: 2), 2)
        XCTAssertEqual(ChatLoomDrawnTextReveal.offset(layout, glyphs: ChatLoomDrawnTextReveal.glyphs(layout)), layout.attributedString.length)
        XCTAssertTrue(ChatLoomDrawnHostText.engineReveal)
    }

    func testEmbeddedValuesOtherThanStickersAreAdmittedAndDrawNothing() throws {
        let source = string("Hi 🤡 there", [(NSRange(location: 3, length: 2), [TextInputAttributes.embedded: AnyHashable("custom")])])
        let layout = measured(source)
        XCTAssertTrue(ChatLoomDrawnHostText.admissible(layout))
        XCTAssertTrue(try XCTUnwrap(host(layout)).emojis.isEmpty)
    }

    func testPlainLayoutsStayInertUnderTheRichTextFamily() throws {
        let layout = measured(string("Plain words only", []))
        let drawn = try XCTUnwrap(host(layout))
        XCTAssertTrue(drawn.spoilers.isEmpty)
        XCTAssertTrue(drawn.emojis.isEmpty)
        XCTAssertNil(drawn.decoration)
        XCTAssertNil(drawn.spoilerColor)
        XCTAssertTrue(ChatLoomDrawnHostText.runs(part: "t", layout: layout, origin: .zero, fold: nil, messageId: nil).isEmpty)
    }
}
