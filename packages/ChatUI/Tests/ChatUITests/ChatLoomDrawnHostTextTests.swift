import AppKit
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import CoreText
import InputTextView
import XCTest
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatDrawnRows
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func expandableQuoteMessage(peer: Peer, media: [Media], id: Int32 = 1, group: MessageGroupInfo? = nil, quoteOnly: Bool = false) -> Message {
        let quote = "First line\nSecond line\nThird line\nFourth line\nFifth line"
        let text = quoteOnly ? quote : "Before the quote\n\(quote)\nAfter the quote"
        let range = (text as NSString).range(of: quote)
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: range.location ..< NSMaxRange(range), type: .BlockQuote(isCollapsed: true))])], media: media, peers: SimpleDictionary([peer.id: peer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func expandableQuoteEntry(_ message: Message, revealed: Set<Int>) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(quoteRevealed: revealed)))
    }

    private func expandableQuoteFile(id: Int64, music: Bool = false) -> TelegramMediaFile {
        var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: music ? "example.mp3" : "example.zip")]
        if music { attributes.append(.Audio(isVoice: false, duration: 12, title: "Track", performer: "Artist", waveform: nil)) }
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: music ? "audio/mpeg" : "application/zip", size: 4096, attributes: attributes, alternativeRepresentations: [])
    }

    func registeredQuoteHeight(_ value: Value, block: Int, quoteIsBody: Bool = false) -> Double? {
        guard case let .record(row) = value, let blocks = row["blocks"]?.asList else { return nil }
        let key = "q\(block)"
        for value in blocks {
            guard case let .record(part) = value, case let .record(fold)? = part["f"], fold["k"]?.asString == key else { continue }
            if quoteIsBody { XCTAssertEqual(row["tf"], part["f"]) }
            return fold["h"]?.asDouble
        }
        return nil
    }

    func testQuoteFollowedByAZeroWidthNoBreakSpaceStillDraws() throws {
        try cardContext { _, peer, interaction in
            let quote = "Quoted text", size = CGSize(width: 460, height: 0)
            let entity = MessageTextEntity(range: 0 ..< quote.utf16.count, type: .BlockQuote(isCollapsed: false))
            let message = plainTextMessage(chat: peer, text: quote + "\n\u{FEFF}").withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [entity])])
            let item = try XCTUnwrap(ChatCompactTextItem(size, entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = item.makeSize(size.width, oldWidth: 0)
            XCTAssertNotNil(item.textRowLayout(width: size.width, textOffset: 0))
            XCTAssertEqual(item.foldedBody?.blocks.map { $0.text.attributedString.string.trimmingCharacters(in: .newlines) }, [quote])
        }
    }

    func testExpandableQuotesInBodiesCaptionsAndAlbums() throws {
        try cardContext { _, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            for quoteOnly in [false, true] {
                let message = expandableQuoteMessage(peer: peer, media: [], quoteOnly: quoteOnly), block = quoteOnly ? 0 : 1
                var revealed: Set<Int> = []
                interaction.toggleQuote = { XCTAssertEqual($0, QuoteMessageIndex(messageId: message.id, index: block)); revealed.insert($0.index) }
                func row() throws -> (ChatCompactTextItem, ChatLoomDrawnTextRun, Double) {
                    let item = try XCTUnwrap(ChatCompactTextItem(size, entry: expandableQuoteEntry(message, revealed: revealed), interaction: interaction, presentation: theme, channelCommentButton: nil))
                    _ = item.makeSize(size.width, oldWidth: 0)
                    let owner = ChatLoomDrawnRows(textOffset: 0)
                    let bubbleLayout = try XCTUnwrap(item.textRowLayout(width: size.width, textOffset: 0))
                    owner.begin(item, key: 1, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(bubbleLayout))
                    defer { owner.end(item) }
                    let layout = try XCTUnwrap(owner.registration(for: 1))
                    let run = try XCTUnwrap(layout.textRuns.first { $0.kind == .quoteExpand(block: block) })
                    XCTAssertTrue(run.part == (quoteOnly ? "t" : "t1") && layout.regions.contains { $0.region == .quoteExpand && $0.frame == run.frame })
                    return (item, run, try XCTUnwrap(registeredQuoteHeight(layout.value, block: block, quoteIsBody: quoteOnly)))
                }
                let (collapsed, run, collapsedH) = try row()
                XCTAssertTrue(run.lineCount == 5 && run.layout is ChatHostSelectableText && collapsedH == Double(run.frame.height) && collapsedH < Double(run.layout.layoutSize.height))
                let selected = NSRange(location: try XCTUnwrap(collapsed.foldedBody).blockRanges[block].location, length: 5)
                run.layout.selectedRange.range = NSRange(location: 0, length: selected.length)
                _ = collapsed.makeSize(size.width - 30, oldWidth: size.width)
                XCTAssertEqual(collapsed.foldedBody?.selectedRange, selected)
                XCTAssertTrue(run.perform(item: collapsed, window: nil))
                let (expanded, expRun, expH) = try row()
                XCTAssertTrue(expH == Double(expRun.layout.layoutSize.height) && expH > collapsedH && expanded.height > collapsed.height)
            }

            let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 1), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let photoMessage = expandableQuoteMessage(peer: peer, media: [photo]), store = ChatLoomVisualStore(owner: nil)
            var photoRevealed: Set<Int> = []
            interaction.toggleQuote = { photoRevealed.insert($0.index) }
            func photoRow() throws -> (ChatCompactMediaItem, ChatLoomTextBubble.Registered) {
                let item = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: expandableQuoteEntry(photoMessage, revealed: photoRevealed), interaction: interaction, presentation: theme))
                let admission = try XCTUnwrap(ChatLoomVisualBubble.makeCompact(item, key: 1, store: store, textOffset: 0)).admit(key: 1, prefix: "caption", palette: LoomTheme.light.identity, registry: LoomHostText(), images: ChatLoomBubbleImages(limit: 64), shape: .masked, store: store, remainingEntries: 64, remainingCost: Int.max, observeAdmission: nil)
                let layout: ChatLoomTextBubble.Registered?
                if case let .registered(registered) = admission { layout = registered } else { layout = nil }
                return (item, try XCTUnwrap(layout, "Caption failed admission: \(admission)"))
            }
            let (cPhoto, pLayout) = try photoRow()
            let pRun = try XCTUnwrap(pLayout.textRuns.first { $0.kind == .quoteExpand(block: 1) })
            XCTAssertTrue(pRun.layout is ChatHostSelectableText && pRun.frame.height < pRun.layout.layoutSize.height && pLayout.regions.contains { $0.region == .quoteExpand && $0.frame == pRun.frame })
            guard case let .record(rec) = pLayout.value,
                  let part = rec["parts"]?.asList?.compactMap({ if case let .record(r) = $0, r["k"]?.asString == pRun.part { return r }; return nil }).first,
                  case let .record(fold)? = part["f"] else { return XCTFail("Missing caption fold") }
            XCTAssertEqual(fold["h"]?.asDouble, Double(pRun.frame.height))
            XCTAssertTrue(pRun.perform(item: cPhoto, window: nil))
            let (ePhoto, eLayout) = try photoRow()
            let eRun = try XCTUnwrap(eLayout.textRuns.first { $0.kind == .quoteExpand(block: 1) })
            XCTAssertTrue(eRun.frame.height == eRun.layout.layoutSize.height && ePhoto.height > cPhoto.height)

            for music in [false, true] {
                let msg = expandableQuoteMessage(peer: peer, media: [expandableQuoteFile(id: music ? 2 : 1, music: music)])
                var rev: Set<Int> = []
                interaction.toggleQuote = { rev.insert($0.index) }
                func audioRow() throws -> (ChatHistoryMessageRow, ChatLoomDrawnAudio) {
                    let entry = expandableQuoteEntry(msg, revealed: rev)
                    let item: ChatDrawnAudioRow = music ? try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry, interaction: interaction, presentation: theme)) : try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry, interaction: interaction, presentation: theme))
                    return (item, try XCTUnwrap(item.audioRow(width: size.width, live: nil)))
                }
                let (c, cLayout) = try audioRow(), run = try XCTUnwrap(cLayout.textRuns.first { $0.kind == .quoteExpand(block: 1) })
                XCTAssertTrue(run.frame.height < run.layout.layoutSize.height && run.perform(item: c, window: nil))
                let (e, eAudio) = try audioRow(), eAudioRun = try XCTUnwrap(eAudio.textRuns.first { $0.kind == .quoteExpand(block: 1) })
                XCTAssertTrue(eAudioRun.frame.height == eAudioRun.layout.layoutSize.height && e.height > c.height)
            }

            let group = MessageGroupInfo(stableId: 31)
            let first = expandableQuoteMessage(peer: peer, media: [expandableQuoteFile(id: 1)], id: 1, group: group)
            let second = expandableQuoteMessage(peer: peer, media: [expandableQuoteFile(id: 2)], id: 2, group: group)
            var albumRev: Set<Int> = []
            interaction.toggleQuote = { XCTAssertEqual($0, QuoteMessageIndex(messageId: second.id, index: 1)); albumRev.insert($0.index) }
            func albumRow() throws -> (ChatCompactGroupedAudioItem, ChatLoomDrawnAudio) {
                let entry = ChatHistoryEntry.groupedPhotos([expandableQuoteEntry(first, revealed: []), expandableQuoteEntry(second, revealed: albumRev)], groupInfo: group)
                let item = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: entry, interaction: interaction, presentation: theme))
                return (item, try XCTUnwrap(item.audioRow(width: size.width, live: nil)))
            }
            let (cAlbum, cLayout) = try albumRow(), quotes = cLayout.textRuns.filter { $0.kind == .quoteExpand(block: 1) }, run = try XCTUnwrap(quotes.last)
            XCTAssertTrue(quotes.count == 2 && run.messageId == second.id && cAlbum.message(at: CGPoint(x: run.frame.midX, y: run.frame.midY))?.id == second.id)
            let expectedRange = (second.text as NSString).range(of: "Second line")
            XCTAssertFalse(try XCTUnwrap(cAlbum.captionQuoteLayout(for: first.id)?.selections(text: "Second line", offset: (first.text as NSString).range(of: "Second line").location).first).layout === run.layout)
            XCTAssertTrue(try XCTUnwrap(cAlbum.captionQuoteLayout(for: second.id)?.selections(text: "Second line", offset: expectedRange.location).first).layout === run.layout)
            run.layout.selectedRange.range = (run.layout.value.string as NSString).range(of: "Second line")
            XCTAssertTrue(cAlbum.makeSize(size.width - 64, oldWidth: size.width))
            let menu = try XCTUnwrap(cAlbum.menuCaption(for: second))
            let firstMenu = try XCTUnwrap(cAlbum.menuCaption(for: first))
            XCTAssertTrue(menu.selectedRange.range == expectedRange && messageTextRange(of: menu.selectedRange.range, in: menu.value, message: second) == expectedRange && !firstMenu.hasSelectText)
            XCTAssertTrue(run.perform(item: cAlbum, window: nil))
            let (eAlbum, eAlbumLayout) = try albumRow(), eq = eAlbumLayout.textRuns.filter { $0.kind == .quoteExpand(block: 1) }
            let eqFirst = try XCTUnwrap(eq.first), eqLast = try XCTUnwrap(eq.last)
            XCTAssertTrue(eqFirst.frame.height < eqFirst.layout.layoutSize.height && eqLast.frame.height == eqLast.layout.layoutSize.height && eAlbum.height > cAlbum.height)
        }
    }

    func testSimpleTextLayeringFollowsEveryMarkRule() throws {
        func layered(_ string: String, _ extra: [NSAttributedString.Key: Any] = [:], at range: NSRange? = nil) throws -> Bool {
            let result = NSMutableAttributedString(string: string, attributes: [.font: LoomFont.normal(.text)])
            result.addAttributes(extra, range: range ?? NSRange(location: 0, length: result.length))
            return try XCTUnwrap(ChatLoomFoldedText(string: result, revealed: [0], interactions: TextViewInteractions(), strokeLinks: false, spoilerColor: .black, mayItems: true, selectText: PlatformColor(0x0000ff), width: 240).blocks.first).fold.layered
        }
        let emoji = TextInputTextCustomEmojiAttribute(fileId: 42, file: nil, emoji: "🔥"), other = TextInputTextCustomEmojiAttribute(fileId: 99, file: nil, emoji: "🔥")
        let loop = InlineStickerItem(source: .attribute(emoji), playPolicy: .loop), once = InlineStickerItem(source: .attribute(emoji), playPolicy: .once)
        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: NSColor.systemBlue.cgColor), space: 4, collapsable: false)
        XCTAssertTrue(try layered("Hello world") && layered("Quoted text", [TextInputAttributes.quote: quote]) && layered("Good date", [TextInputAttributes.formattedDate: TextViewFormattedDateData(text: "Dec 13", date: 1_800_000_000)]))
        XCTAssertTrue(try layered("Fire 🤡 now", [TextInputAttributes.customEmoji: emoji, TextInputAttributes.embedded: loop], at: NSRange(location: 5, length: 2)))
        XCTAssertFalse(try layered("Secret text", [TextInputAttributes.spoiler: NSNumber(value: true)], at: NSRange(location: 0, length: 6)))
        XCTAssertFalse(try layered("Bad 🤡 now", [TextInputAttributes.customEmoji: other, TextInputAttributes.embedded: loop], at: NSRange(location: 4, length: 2)))
        XCTAssertFalse(try layered("NoEmbed 🤡", [TextInputAttributes.customEmoji: emoji], at: NSRange(location: 8, length: 2)))
        XCTAssertFalse(try layered("Once 🤡", [TextInputAttributes.customEmoji: emoji, TextInputAttributes.embedded: once], at: NSRange(location: 5, length: 2)))
        let quoted = NSMutableAttributedString(string: "Quote 🤡", attributes: [.font: LoomFont.normal(.text), TextInputAttributes.quote: quote])
        quoted.addAttributes([TextInputAttributes.customEmoji: emoji, TextInputAttributes.embedded: loop], range: NSRange(location: 6, length: 2))
        XCTAssertFalse(try XCTUnwrap(ChatLoomFoldedText(string: quoted, revealed: [0], interactions: TextViewInteractions(), strokeLinks: false, spoilerColor: .black, mayItems: true, selectText: PlatformColor(0x0000ff), width: 240).blocks.first).fold.layered)
    }
}

final class ChatLoomDrawnHostTextTests: XCTestCase {
    private let base: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: 15), .foregroundColor: NSColor.black]
    override func setUp() { super.setUp(); UITestBootstrap.install() }

    private func measured(_ string: NSAttributedString, width: CGFloat = 260, revealed: Bool = false, bigEmoji: Bool = false) -> TelegramTextLayout {
        TelegramTextLayout(string, width: width, isBigEmoji: bigEmoji).selectable(spoilerColor: revealed ? nil : PlatformColor(0xff0000))
    }
    private func string(_ text: String, _ ranges: [(NSRange, [NSAttributedString.Key: Any])] = []) -> NSAttributedString {
        let m = NSMutableAttributedString(string: text, attributes: base)
        for (r, a) in ranges { m.addAttributes(a, range: r) }
        return m
    }
    private func host(_ label: TelegramTextLayout, fold: ChatLoomDrawnTextFold? = nil) -> LoomHostTextLayout? { ChatLoomPreparedText(label).hostLayout(fold: fold) }
    private func painter(_ label: TelegramTextLayout, fold: ChatLoomDrawnTextFold? = nil) -> LoomHostTextDecoration? { ChatLoomDrawnTextPainter.decoration(quotes: label.quotes, fold: fold) }
    private func canvas(_ size: CGSize) throws -> CGContext {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
        return ctx
    }
    private func alpha(_ ctx: CGContext, _ x: Int, _ y: Int) -> UInt8 { (ctx.makeImage()?.dataProvider?.data as Data?)![y * ctx.bytesPerRow + x * 4 + 3] }

    func testCaptionSpansRichKeysSpoilersQuotesAndFoldedBody() throws {
        let spans = try XCTUnwrap(ChatTextSpans(message: "quote\nbody\ncode", entities: [.init(range: 0 ..< 5, type: .BlockQuote(isCollapsed: true)), .init(range: 11 ..< 15, type: .Pre(language: "swift"))], fontSize: 14, color: .black, blocks: .init(quote: .init(main: PlatformColor(0x0000ff)), code: PlatformColor(0xff0000), pre: .black, isDark: true)))
        let formats = spans.captionSpans().formats
        let blocks = formats.compactMap { if case let .quote(data) = $0.format { return data }; return nil }
        XCTAssertTrue(blocks.map(\.collapsable) == [true, false] && blocks.last?.header?.label.string == "swift" && formats.contains { if case .codeLanguage("swift") = $0.format { return $0.range == spans.blocks.last?.range }; return false })
        XCTAssertTrue(ChatLoomTextBubble.AttributeKeys.vouched(.richText).isSuperset(of: ChatLoomDrawnHostText.keys) && ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]).isDisjoint(with: ChatLoomDrawnHostText.keys))

        let spoilerSource = string("Hidden words stay under dust", [(NSRange(location: 0, length: 12), [TextInputAttributes.spoiler: true as NSNumber])])
        let spoilerLayout = measured(spoilerSource), hidden = spoilerLayout.shape.coverRects(for: NSRange(location: 0, length: 12)).map(\.rect)
        let drawnSpoiler = try XCTUnwrap(host(spoilerLayout)), revealedSpoiler = try XCTUnwrap(host(measured(spoilerSource, revealed: true)))
        XCTAssertTrue(!hidden.isEmpty && drawnSpoiler.spoilers.map(\.rect) == hidden && revealedSpoiler.spoilers.isEmpty)
        XCTAssertEqual(ChatLoomDrawnHostText.runs(part: "t", layout: spoilerLayout, origin: CGPoint(x: 7, y: 9), fold: nil, messageId: nil).map(\.frame), hidden.map { $0.offsetBy(dx: 7, dy: 9) })

        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: NSColor.blue.cgColor), space: 4)
        let code = TextViewBlockQuoteData(id: 2, colors: .init(main: NSColor.red.cgColor, secondary: nil, tertiary: NSColor.black.cgColor), isCode: true, space: 4, header: LoomCoreTextBackend.LabelLayout(.init("swift", font: .medium(.text), color: NSColor.red.cgColor)))
        let qt = "A quoted line of text\nlet value = 42"
        let qLayout = measured(string(qt, [((qt as NSString).range(of: "A quoted line of text"), [TextInputAttributes.quote: quote]), ((qt as NSString).range(of: "let value = 42"), [TextInputAttributes.quote: code, TextInputAttributes.code: "swift", TextInputAttributes.monospace: true as NSNumber])]))
        XCTAssertEqual(try XCTUnwrap(host(qLayout)?.decoration).bounds, qLayout.quotes.map(\.frame).reduce(CGRect.null) { $0.union($1) })
        let qPainter = try XCTUnwrap(painter(qLayout)), size = CGSize(width: ceil(qLayout.layoutSize.width) + 4, height: ceil(qLayout.layoutSize.height) + 4), inside = qLayout.quotes[0].frame
        let full = try canvas(size), only = try canvas(size)
        var calls = 0
        qPainter.draw(full, .full) { calls += 1 }
        qPainter.draw(only, .glyphsOnly) { calls += 1 }
        XCTAssertTrue(calls == 2 && alpha(full, Int(inside.midX), Int(inside.maxY - 2)) > 0 && alpha(only, Int(inside.midX), Int(inside.maxY - 2)) == 0)
        XCTAssertEqual(ChatLoomDrawnHostText.runs(part: "t1", layout: qLayout, origin: CGPoint(x: 3, y: 5), fold: nil, messageId: nil).map(\.kind), [.codeCopy(quote: 1)])

        let body = NSMutableAttributedString(attributedString: string("First\n\nRelease notes\n\nQuoted\nEnd"))
        for part in ["First", "Quoted"] { body.addAttribute(TextInputAttributes.quote, value: quote, range: (body.string as NSString).range(of: part)) }
        let folded = ChatLoomFoldedText(string: body, revealed: [], interactions: TextViewInteractions(), strokeLinks: false, spoilerColor: nil, mayItems: true, selectText: PlatformColor(0x0000ff), width: 260)
        XCTAssertTrue(folded.blocks.map(\.fold.wrapped) == [true, false, true, false] && folded.size.height == folded.blocks.reduce(0) { $0 + $1.fold.size.height })
        let dirText = "\u{200F}\nFirst 😀\nSecond\nThird\nFourth"
        let dirLayout = ChatLoomFoldedText(string: string(dirText, [(NSRange(location: 2, length: dirText.utf16.count - 2), [TextInputAttributes.quote: TextViewBlockQuoteData(id: 7, colors: .init(main: NSColor.blue.cgColor), collapsable: true)])]), revealed: [], interactions: TextViewInteractions(), strokeLinks: false, spoilerColor: nil, mayItems: true, selectText: PlatformColor(0x0000ff), width: 230)
        let dirBlock = try XCTUnwrap(dirLayout.blocks.last)
        dirBlock.text.selectedRange.range = NSRange(location: 0, length: "First 😀".utf16.count)
        XCTAssertEqual(dirLayout.selectedRange, (dirText as NSString).range(of: "First 😀"))
    }

    func testCollapsedFoldFadeExpandArrowHiddenGlyphsAndInlineEmoji() throws {
        let narrowQuote = TextViewBlockQuoteData(id: 7, colors: .init(main: NSColor.blue.cgColor), collapsable: true), narrowText = "A\nB\nC\nD\nE"
        let narrowSource = string(narrowText, [(NSRange(location: 0, length: narrowText.utf16.count), [TextInputAttributes.quote: narrowQuote])])
        for expanded in [false, true] {
            let layout = ChatLoomFoldedText(string: narrowSource, revealed: expanded ? [0] : [], interactions: TextViewInteractions(), strokeLinks: false, spoilerColor: nil, mayItems: true, selectText: PlatformColor(0x0000ff), width: narrowQuote.space * 2 + 20)
            guard case let .record(fold)? = layout.blocks.first?.fold.record else { return XCTFail("Missing fold") }
            XCTAssertTrue(fold["ink"] == .string(ChatLoomTextBubble.color(PlatformColor(0x0000ff))) && fold["shown"] == .bool(expanded))
            let view = try ChatDecorationProbe.view("QuoteFoldArrow(color: \"#ff0000\", expanded: \(expanded))")
            for scale: CGFloat in [1, 2] {
                let ink = try ChatDecorationProbe.pixels(view, scale: scale)
                func tip(_ y: CGFloat) -> UInt8 { ink.bytes[(Int((y + 0.5) * scale) * ink.width + Int(5 * scale)) * 4 + 3] }
                XCTAssertTrue(expanded ? tip(2) > 120 && tip(6) < 80 : tip(4) > 120 && tip(0) < 80)
            }
        }

        let text = (0 ..< 6).map { "Collapsed quote line \($0)" }.joined(separator: "\n")
        let layout = measured(string(text, [(NSRange(location: 0, length: (text as NSString).length), [TextInputAttributes.quote: TextViewBlockQuoteData(id: 3, colors: .init(main: NSColor.blue.cgColor), space: 4, collapsable: true)])]))
        let size = CGSize(width: layout.layoutSize.width, height: layout.lines[1].frame.maxY + 8), fadeOrigin = layout.lines[0].frame.maxY + 2
        let fold = ChatLoomDrawnTextFold(index: 2, size: size, isRevealed: false, canReveal: true, wrapped: true, fadeOrigin: fadeOrigin)
        let painter = try XCTUnwrap(self.painter(layout, fold: fold))
        let layeredPainter = try XCTUnwrap(self.painter(layout, fold: ChatLoomDrawnTextFold(index: 2, size: size, isRevealed: false, canReveal: true, wrapped: true, fadeOrigin: fadeOrigin, layered: true)))
        let canvasSize = CGSize(width: ceil(layout.layoutSize.width) + 4, height: ceil(layout.layoutSize.height) + 4), ctx = try canvas(canvasSize), layered = try canvas(canvasSize)
        for (painter, ctx) in [(painter, ctx), (layeredPainter, layered)] { painter.draw(ctx, .full) { ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: canvasSize)) } }
        func blue(_ ctx: CGContext) -> UInt8 { (ctx.makeImage()?.dataProvider?.data as Data?)![6 * ctx.bytesPerRow + 20 * 4 + 2] }
        XCTAssertTrue(blue(ctx) > 0 && blue(layered) == 0)
        let fadeY = Int(fadeOrigin + 3)
        XCTAssertTrue(alpha(ctx, Int(size.width / 2), Int(size.height - 2)) < 64 && alpha(ctx, Int(size.width / 2), Int(size.height + 4)) == 0 && alpha(ctx, 20, 6) == 255)
        XCTAssertTrue(alpha(ctx, Int(size.width * 0.5), fadeY) == 255 && alpha(ctx, Int(size.width * 0.97), fadeY) < 64 && (64 ..< 230).contains(alpha(ctx, Int(size.width * 0.84), fadeY)))

        let hiddenFold = ChatLoomDrawnTextFold(index: 0, size: size, isRevealed: false, canReveal: true, wrapped: true, fadeOrigin: nil)
        var glyphCalls = 0
        try XCTUnwrap(self.painter(layout, fold: hiddenFold)).draw(try canvas(CGSize(width: 400, height: 200)), .full) { glyphCalls += 1 }
        XCTAssertTrue(hiddenFold.hidesGlyphs && glyphCalls == 0)
        guard case let .record(foldRec) = hiddenFold.record else { return XCTFail("Missing fold") }
        XCTAssertTrue(foldRec["k"] == .string("q0") && ChatLoomDrawnTextFold(index: 1, size: size, isRevealed: true, canReveal: false, wrapped: true, fadeOrigin: nil).record == .null)

        let emoji = measured(string("😀😀"), bigEmoji: true)
        XCTAssertEqual(emoji.glyphOrigins().first?.y, try XCTUnwrap(emoji.lines.first).frame.minY - 4)
        let rtlText = "שלום עולם וכל יושביו", rtl = measured(string(rtlText, [(NSRange(location: 0, length: (rtlText as NSString).length), [TextInputAttributes.quote: TextViewBlockQuoteData(id: 4, colors: .init(main: NSColor.blue.cgColor), space: 4)])]))
        let firstRtl = try XCTUnwrap(rtl.lines.first)
        XCTAssertTrue(firstRtl.isRightToLeft && rtl.quotes.contains { $0.frame.contains(firstRtl.frame.origin) })
        let pen = CGFloat(CTLineGetPenOffsetForFlush(firstRtl.line, firstRtl.flush, Double(rtl.layoutSize.width)))
        XCTAssertEqual(rtl.glyphOrigins().first?.x, pen + firstRtl.frame.minX - 28)

        let sticker = InlineStickerItem(source: .attribute(TextInputTextCustomEmojiAttribute(fileId: 77, file: nil, emoji: "😀")))
        let emojiDrawn = try XCTUnwrap(host(measured(string("Hi 🤡 there", [(NSRange(location: 3, length: 2), [TextInputAttributes.embedded: sticker])]))))
        XCTAssertTrue(!emojiDrawn.emojis.isEmpty && emojiDrawn.emojis.allSatisfy { $0.id.hasPrefix("chathost:e:77:") && ChatLoomDrawnInlineEmoji.isRegistered($0.id) })
        XCTAssertNotEqual(ChatLoomDrawnInlineEmoji.register(sticker, textColor: .black), ChatLoomDrawnInlineEmoji.register(sticker, textColor: .white))
        XCTAssertNil(ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .rendered(try makeChatTestImage(CGSize(width: 4, height: 4)))), textColor: .black))
        XCTAssertTrue(try XCTUnwrap(host(measured(string("Hi 🤡 there", [(NSRange(location: 3, length: 2), [TextInputAttributes.embedded: AnyHashable("custom")])])))).emojis.isEmpty)
        let plain = try XCTUnwrap(host(measured(string("Plain words only"))))
        XCTAssertTrue(plain.spoilers.isEmpty && plain.emojis.isEmpty && plain.decoration == nil)
    }

    func testQuoteHighlightSpansFoldClippingAndTiming() throws {
        let first = "Dear {name}, connected device removed.\n\nDevice: {device}", second = "You previously reported login issues affecting another user."
        let text = "1.\n" + first + "\n[OK] [Telegram made a mistake]\n2.\n" + second as NSString
        let attributed = NSMutableAttributedString(string: text as String, attributes: [.font: LoomFont.systemFont(ofSize: 13)])
        attributed.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 1, colors: .init(main: NSColor.blue.cgColor), space: 4), range: text.range(of: first))
        attributed.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 2, colors: .init(main: NSColor.blue.cgColor), space: 4), range: text.range(of: second))
        func spans(_ source: NSAttributedString, _ quote: String, offset: Int?) -> ([ChatLoomDrawnRowNative.QuoteSpan], [NSString]) {
            let ranges = source.quoteSplitRanges, blocks = ranges.map { source.attributedSubstring(from: $0).string as NSString }
            return (ChatLoomDrawnRowNative.quoteSpans(layoutText: ChatAttributedTextValue(source), blockRanges: ranges, blockStrings: blocks, text: quote, offset: offset), blocks)
        }
        let (inside, blocks) = spans(attributed, "device removed", offset: text.range(of: "device removed").location)
        XCTAssertTrue(blocks.count == 4 && inside.map(\.block) == [1] && blocks[1].substring(with: inside[0].range) == "device removed")
        let cross = "Device: {device}\n[OK] [Telegram made a mistake]"
        XCTAssertEqual(spans(attributed, cross, offset: text.range(of: cross).location).0.map(\.block), [1, 2])
        XCTAssertEqual(spans(attributed, "another user", offset: nil).0.map(\.block), [3])
        XCTAssertTrue(spans(attributed, "not here", offset: 4).0.isEmpty && spans(attributed, "", offset: nil).0.isEmpty)
        XCTAssertEqual(spans(NSAttributedString(string: "Bold it please", attributes: [.font: LoomFont.systemFont(ofSize: 13)]), "it", offset: 5).0, [ChatLoomDrawnRowNative.QuoteSpan(block: 0, range: NSRange(location: 5, length: 2))])

        let quote = "First line\nSecond line\nThird line\nFourth line", full = NSAttributedString(string: "First line\n\n" + quote, attributes: [.font: LoomFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
        let sourceStart = ("First line\n\n" as NSString).length, sourceRange = NSRange(location: sourceStart, length: (quote as NSString).length)
        let blockStr = full.attributedSubstring(from: sourceRange), shaped = try XCTUnwrap(TextSystem.shapeAttributedText(blockStr, maxWidth: 300, alignment: .leading))
        let selectable = ChatHostSelectableText(host: shaped, value: ChatAttributedTextValue(blockStr), interactions: TextViewInteractions(), mayItems: false)
        selectable.selectedRange.range = NSRange(location: 1, length: 2)
        let fold = ChatLoomDrawnTextFold(index: 2, size: CGSize(width: shaped.size.width, height: shaped.lineHeight * 2), isRevealed: false, canReveal: true, wrapped: true, fadeOrigin: shaped.lineHeight)
        let qLayout = ChatLoomQuoteLayout(value: ChatAttributedTextValue(full), blockRanges: [.init(location: 0, length: sourceStart - 2), .init(location: sourceStart - 2, length: 2), sourceRange], blocks: [(selectable, fold)])
        let visible = try XCTUnwrap(qLayout.selections(text: "First line", offset: sourceStart).first)
        XCTAssertTrue(visible.layout === selectable && !visible.rects().isEmpty && !visible.layout.mayItems)
        XCTAssertTrue(try XCTUnwrap(qLayout.selections(text: "Fourth line", offset: sourceStart + (quote as NSString).range(of: "Fourth line").location).first).rects().isEmpty)
        XCTAssertEqual(selectable.selectedRange.range, NSRange(location: 1, length: 2))
        XCTAssertTrue(ChatLoomDrawnRowMotion.quoteRelease > ChatLoomDrawnRowMotion.quoteFade && ChatLoomDrawnRowMotion.quoteHold > ChatLoomDrawnRowMotion.focusDuration * 2)
    }
}
