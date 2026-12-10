import AppKit
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

private final class OpaqueLinkTarget: NSObject {}

final class ChatCompactRightToLeftTextTests: XCTestCase {
    private func decorations() -> ChatCompactTextLayout.Decorations {
        .init(strokeLinks: true, isDomainLink: { _, _ in true }, vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]), highlight: nil)
    }

    private func text(_ string: String, link: String? = nil, underline: String? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString(string: string, attributes: [.font: NSFont.normal(.text), .foregroundColor: NSColor.black])
        let plain = string as NSString
        if let link {
            result.addAttribute(.link, value: OpaqueLinkTarget(), range: plain.range(of: link))
        }
        if let underline {
            result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: plain.range(of: underline))
        }
        return result
    }

    func testRightToLeftTextWithALinkLaysOutWithItsDecorations() throws {
        let samples = [
            "درکنار اخبار جنگ و محاصره و قیمت دلار، بالاخره یه خبر خوب.\n\n\njamali\n@Aalijnab",
            "فرق چای با قهوه :)\n\n\n@Aalijnab",
            "هذا الفيديو يفاجئك أكثر في كل لحظة @Aalijnab",
            "הסרטון הזה מפתיע אותך יותר בכל רגע @Aalijnab"
        ]
        for sample in samples {
            for width: CGFloat in [120, 260, 420] {
                let layout = try XCTUnwrap(ChatCompactTextLayout.body(text(sample, link: "@Aalijnab"), maxWidth: width, decorations: decorations()), "\(sample.prefix(12)) @\(width)")
                XCTAssertTrue(layout.supported)
                XCTAssertFalse(layout.lines.isEmpty)
                XCTAssertFalse(layout.backgroundFills.isEmpty, "the link keeps its stroke: \(sample.prefix(12)) @\(width)")
                for stroke in layout.backgroundFills {
                    XCTAssertGreaterThan(stroke.rect.width, 0)
                    XCTAssertGreaterThanOrEqual(stroke.rect.minX, -0.5)
                    XCTAssertLessThanOrEqual(stroke.rect.maxX, layout.size.width + 0.5)
                }
            }
        }
    }

    func testUnderlineUnderARightToLeftWordCoversOnlyThatWord() throws {
        let string = "خبر فوری از تهران"
        let layout = try XCTUnwrap(ChatCompactTextLayout.body(text(string, underline: "فوری"), maxWidth: 400, decorations: decorations()))
        XCTAssertEqual(layout.lines.count, 1)
        let fill = try XCTUnwrap(layout.fills.first)
        XCTAssertEqual(layout.fills.count, 1)
        let line = layout.lines[0]
        let origin = layout.origins[0]
        let word = (string as NSString).range(of: "فوری")
        let first = origin.x + CTLineGetOffsetForStringIndex(line, word.location + 1, nil)
        let last = origin.x + CTLineGetOffsetForStringIndex(line, word.location + word.length - 1, nil)
        XCTAssertLessThan(fill.rect.minX, min(first, last))
        XCTAssertGreaterThan(fill.rect.maxX, max(first, last))
        XCTAssertLessThan(fill.rect.width, layout.size.width / 2)
    }

    func testSpansSplitARangeThatCrossesADirectionChange() {
        let string = "abc שלום def"
        let line = CTLineCreateWithAttributedString(text(string))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let whole = ChatCompactTextLayout.spans(line, range: NSRange(location: 0, length: (string as NSString).length))
        XCTAssertEqual(whole.count, 1)
        XCTAssertEqual(whole.first?.minX ?? -1, 0, accuracy: 0.5)
        XCTAssertEqual(whole.first?.maxX ?? -1, width, accuracy: 0.5)
        let hebrew = ChatCompactTextLayout.spans(line, range: (string as NSString).range(of: "שלום"))
        XCTAssertEqual(hebrew.count, 1)
        let crossing = ChatCompactTextLayout.spans(line, range: NSRange(location: 2, length: 4))
        XCTAssertEqual(crossing.count, 2)
        for span in crossing {
            XCTAssertGreaterThan(span.maxX, span.minX)
        }
    }

    func testLeftToRightSpansMatchCaretOffsets() {
        let string = "Hello world, a plain left to right line"
        let line = CTLineCreateWithAttributedString(text(string))
        let range = (string as NSString).range(of: "world")
        let spans = ChatCompactTextLayout.spans(line, range: range)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans[0].minX, CTLineGetOffsetForStringIndex(line, range.location, nil), accuracy: 0.01)
        XCTAssertEqual(spans[0].maxX, CTLineGetOffsetForStringIndex(line, range.location + range.length, nil), accuracy: 0.01)
    }
}

extension ChatHistoryMediaModeTests {
    private func rightToLeftChannel() -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5_186_042)), accessHash: nil, title: "عآلیجناب", username: "Aalijnab",
                        photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
                        adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func rightToLeftPost(_ id: Int32, channel: TelegramChannel, text: String, media: [Media],
                                 additionalEntities: [MessageTextEntity] = []) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[channel.id] = channel
        let mention = (text as NSString).range(of: "@Aalijnab")
        let author = (text as NSString).range(of: "jamali")
        var entities = additionalEntities
        entities.append(MessageTextEntity(range: mention.location ..< NSMaxRange(mention), type: .Mention))
        if author.location != NSNotFound {
            entities.append(MessageTextEntity(range: author.location ..< author.location + author.length, type: .TextMention(peerId: channel.id)))
        }
        let reactions = ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 620, chosenOrder: nil)],
                                                  recentPeers: [], topPeers: [])
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: id),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: channel, text: text,
                       attributes: [TextEntitiesMessageAttribute(entities: entities), ViewCountMessageAttribute(count: 14_700), reactions],
                       media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }

    func testRightToLeftChannelPostsWithAMentionKeepTheirMediaCaptionAndBody() throws {
        let context = try sharedCardAccount()
        let channel = rightToLeftChannel()
        let interaction = ChatInteraction(chatLocation: .peer(channel.id), context: context, mode: .history)
        let size = CGSize(width: 600, height: 0)
        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 558_892), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1080, height: 1170), resource: LocalFileMediaResource(fileId: 558_892), progressiveSizes: [],
                                             immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let video = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 558_882), partialReference: nil, resource: LocalFileMediaResource(fileId: 558_882),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4_800_000,
                                      attributes: [.Video(duration: 22, size: PixelDimensions(width: 720, height: 960), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: "h264"),
                                                   .FileName(fileName: "post.mp4")], alternativeRepresentations: [])
        let captions: [(String, Media)] = [
            ("درکنار اخبار جنگ و محاصره و قیمت دلار، بالاخره یه خبر خوب.\n\n\njamali\n@Aalijnab", photo),
            ("فرق چای با قهوه :)\n\n\n@Aalijnab", video),
            ("این ویدیو هرلحظه بیشتر سورپرایزت می\u{200C} کنه؛ دختر ۲۸ ساله رفته بچه ۱۰ ام خودشو بدنیا بیاره\n ۱۴۷عه و کلا ۴۰ کیلو وزن داره!\n\n\n@Aalijnab", video)
        ]
        for (index, caption) in captions.enumerated() {
            let message = rightToLeftPost(Int32(index + 1), channel: channel, text: caption.0, media: [caption.1])
            let item = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: cardEntry(message), interaction: interaction, presentation: theme), "post \(index)")
            let shown = try XCTUnwrap(item.caption, "post \(index)")
            XCTAssertEqual(shown.attributedString.string, caption.0)
            XCTAssertNotNil(item.geometry.caption, "post \(index)")
            XCTAssertGreaterThan(item.geometry.media.height, 100, "post \(index)")
            assertChannelMention(in: shown, color: theme.chat.linkColor(item.isIncoming, true))
        }
        let text = rightToLeftPost(10, channel: channel, text: "از کارای روزمره با ورد و اکسل خسته شدی؟!\nعمو واست ترفندجدید اورده.\n\n\njamali\n @Aalijnab", media: [])
        let row = try XCTUnwrap(ChatCompactTextItem(size, entry: cardEntry(text), interaction: interaction, presentation: theme, channelCommentButton: nil))
        _ = row.makeSize(size.width, oldWidth: 0)
        XCTAssertNotNil(row.body)
        XCTAssertNotNil(row.geometry)
        XCTAssertGreaterThan(row.height, 40)
        try assertChannelMention(in: XCTUnwrap(row.body), color: theme.chat.linkColor(row.isIncoming, true))
    }

    func testChannelTextAndCaptionsLinkUsernamesWithMentionEntities() throws {
        let channel = rightToLeftChannel()
        let interaction = ChatInteraction(chatLocation: .peer(channel.id), context: try sharedCardAccount(), mode: .history)
        let size = CGSize(width: 600, height: 0)
        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 558_893), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1080, height: 1170), resource: LocalFileMediaResource(fileId: 558_893), progressiveSizes: [],
                                             immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let texts = [
            "Follow for more updates.\n\n\n@Aalijnab",
            "آخرین اخبار را در @Aalijnab دنبال کنید.",
            "آخرین اخبار را در این کانال دنبال کنید.\n\n\n@Aalijnab"
        ]
        for (index, text) in texts.enumerated() {
            let message = rightToLeftPost(Int32(index + 20), channel: channel, text: text, media: [])
            let row = try XCTUnwrap(ChatCompactTextItem(size, entry: cardEntry(message), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = row.makeSize(size.width, oldWidth: 0)
            try assertChannelMention(in: XCTUnwrap(row.body, text), color: theme.chat.linkColor(row.isIncoming, true))
            let caption = rightToLeftPost(Int32(index + 23), channel: channel, text: text, media: [photo])
            let media = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: cardEntry(caption), interaction: interaction, presentation: theme), text)
            try assertChannelMention(in: XCTUnwrap(media.caption), color: theme.chat.linkColor(media.isIncoming, true))
        }
    }

    func testRefusedChannelCaptionKeepsVisibleMentionsAndMasksSpoilers() throws {
        let channel = rightToLeftChannel()
        let interaction = ChatInteraction(chatLocation: .peer(channel.id), context: try sharedCardAccount(), mode: .history)
        let size = CGSize(width: 600, height: 0)
        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 558_894), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1080, height: 1170), resource: LocalFileMediaResource(fileId: 558_894), progressiveSizes: [],
                                             immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let text = "درکنار اخبار جنگ و محاصره و قیمت دلار، بالاخره یه خبر خوب. @HiddenName ⢏\n\n\n@Aalijnab"
        let hidden = (text as NSString).range(of: "@HiddenName")
        let maskedGlyph = (text as NSString).range(of: "⢏")
        let hiddenRange = hidden.location ..< NSMaxRange(hidden)
        let maskedGlyphRange = maskedGlyph.location ..< NSMaxRange(maskedGlyph)
        let entities = [
            MessageTextEntity(range: hiddenRange, type: .Spoiler),
            MessageTextEntity(range: hiddenRange, type: .Mention),
            MessageTextEntity(range: maskedGlyphRange, type: .Spoiler),
            MessageTextEntity(range: maskedGlyphRange, type: .TextMention(peerId: channel.id))
        ]
        let message = rightToLeftPost(30, channel: channel, text: text, media: [photo], additionalEntities: entities)
        let original = try XCTUnwrap(ChatCompactMediaItem.make(size, entry: cardEntry(message), interaction: interaction, presentation: theme))
        let refused = ChatLoomHistoryList.refusalFallback(for: original, size: size)
        let unsupported = rightToLeftPost(31, channel: channel, text: text, media: [TelegramMediaUnsupported()], additionalEntities: entities)
        let fallback = ChatLoomHistoryItems.item(size, entry: cardEntry(unsupported), interaction: interaction, presentation: theme, channelCommentButton: nil)
        for item in [refused, fallback] {
            let row = try XCTUnwrap(item as? ChatHistoryContentFallbackItem)
            _ = row.makeSize(size.width, oldWidth: 0)
            let owner = ChatLoomDrawnRows(textOffset: 0)
            owner.begin(row, key: 1, revision: 1, palette: 1, candidate: .service(row.drawn()))
            defer { owner.end(row) }
            let registration = try XCTUnwrap(owner.registration(for: 1))
            let drawn = try XCTUnwrap(registration.texts.first)
            let targets = registration.links.values.filter { $0.layout === drawn.layout }.compactMap { ($0.value as? MentionLink)?.username }
            XCTAssertEqual(targets, ["@Aalijnab"])
            assertChannelMention(in: drawn.layout, origin: drawn.frame.origin, color: theme.chat.linkColor(row.isIncoming, true))
            XCTAssertFalse(drawn.layout.attributedString.string.contains("@HiddenName"))
            XCTAssertNil(drawn.layout.attributedString.attribute(.link, at: hidden.location, effectiveRange: nil))
            XCTAssertNil(drawn.layout.attributedString.attribute(.link, at: maskedGlyph.location, effectiveRange: nil))
        }
    }

    private func assertChannelMention(in layout: ChatDrawnSelectableText, origin: CGPoint = .zero, color: NSColor,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let string = layout.attributedString
        let range = (string.string as NSString).range(of: "@Aalijnab")
        XCTAssertNotEqual(range.location, NSNotFound, file: file, line: line)
        guard range.location != NSNotFound else { return }
        XCTAssertEqual(string.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor, color, file: file, line: line)
        let link = string.attribute(.link, at: range.location, effectiveRange: nil) as? MentionLink
        XCTAssertEqual(link?.username, "@Aalijnab", file: file, line: line)
        let frame = CGRect(origin: origin, size: layout.layoutSize)
        let hover = ChatLoomDrawnRowInteraction.HoverText(frame: frame, layout: layout, selectable: true)
        for y in stride(from: frame.minY + 1, to: frame.maxY, by: 2) {
            for x in stride(from: frame.minX + 1, to: frame.maxX, by: 2) {
                if let hit = ChatLoomDrawnRowInteraction.link(at: CGPoint(x: x, y: y), over: [hover]), hit.range == range {
                    XCTAssertEqual((hit.value as? MentionLink)?.username, "@Aalijnab", file: file, line: line)
                    return
                }
            }
        }
        XCTFail("No clickable region for @Aalijnab", file: file, line: line)
    }
}
