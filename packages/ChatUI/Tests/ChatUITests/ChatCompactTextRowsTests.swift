import Foundation
import ChatHistoryModel
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomCore; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func plainTextMessage(chat: Peer, id: Int32 = 1, text: String, incoming: Bool = true, replyTo: Message? = nil) -> Message {
        let attrs: [MessageAttribute] = replyTo.map { [ReplyMessageAttribute(messageId: $0.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)] } ?? []
        let assoc = replyTo.map { SimpleDictionary([$0.id: $0]) } ?? SimpleDictionary()
        return makeChatTestMessage(
            stableId: UInt32(id), id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000,
            flags: incoming ? [.Incoming] : [], author: chat, text: text, attributes: attrs, peers: SimpleDictionary([chat.id: chat]),
            associatedMessages: assoc
        )
    }

    func testExpiredSharedStoryBodylessRowAndRepliedExpiredStory() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            let storyId = StoryId(peerId: peer.id, id: 5)
            func expiredStory(mention: Bool = false) -> Message {
                makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                    flags: [.Incoming], author: peer, media: [TelegramMediaStory(storyId: storyId, isMention: mention)],
                                    peers: SimpleDictionary([peer.id: peer]), associatedStories: [storyId: CodableEntry(data: Data())])
            }
            let story = expiredStory()
            XCTAssertTrue(story.isExpiredStory && ChatCompactTextEntry.eligible(bubbleTestEntry(story, isRead: false), interaction: interaction, context: context))
            XCTAssertFalse(ChatCompactTextEntry.eligible(bubbleTestEntry(expiredStory(mention: true), isRead: false), interaction: interaction, context: context))
            let storyItem = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: bubbleTestEntry(story, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = storyItem.makeSize(460, oldWidth: 0)
            XCTAssertNil(storyItem.body)
            XCTAssertTrue(storyItem.compactReply?.model is ExpiredStoryReplyModel)
            XCTAssertEqual(storyItem.geometry?.contentSize.height, 0)
            XCTAssertGreaterThan(storyItem.geometry?.bubbleFrame.height ?? 0, storyItem.compactReply?.model.size.height ?? .greatestFiniteMagnitude)
            let bubble = try XCTUnwrap(storyItem.textRowLayout(width: 460, textOffset: 0))
            XCTAssertTrue(bubble.hidesBody && bubble.extras.texts.filter { $0.role == .body }.isEmpty)

            let replyToExpired = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: bubbleTestEntry(plainTextMessage(chat: peer, id: 2, text: "Replying", replyTo: story), isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = replyToExpired.makeSize(460, oldWidth: 0)
            XCTAssertTrue(replyToExpired.compactReply?.model is ExpiredStoryReplyModel && replyToExpired.body != nil && replyToExpired.linkText === replyToExpired.body)
        }
    }

    func testInvisibleTextDrawsABubbleWithoutABody() throws {
        try skipUnlessInvisibleTextHasNoWidth()
        try cardContext { _, peer, interaction in
            let quoted = plainTextMessage(chat: peer, text: "Quoted")
            for text in ["\u{3164}", "\u{200B}", "\u{2060}", "\u{FEFF}", "\u{200E}"] {
                for (type, incoming, reply) in [(ChatItemRenderType.bubble, true, nil), (.bubble, false, quoted), (.list, true, quoted), (.list, false, nil)] {
                    let message = plainTextMessage(chat: peer, id: 2, text: text, incoming: incoming, replyTo: reply)
                    let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, type, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                    let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil))
                    _ = item.makeSize(460, oldWidth: 0)
                    let row = try XCTUnwrap(item.textRowLayout(width: 460, textOffset: 0), "\(text.unicodeScalars.map(\.value)) \(type) \(incoming)")
                    XCTAssertTrue(row.hidesBody && row.time != nil && (item.compactReply != nil) == (reply != nil) && item.shownText.string == text)
                }
            }
        }
    }

    func testCompactTextItemFastPathsWebpageReuseAndScheduledRepeatStamps() throws {
        let context = try sharedCardAccount()
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(61))
        let group = makeChatTestGroup(id: groupId, title: "Creation Group", participantCount: 6)
        let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(62))
        let friend = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(63)), name: "Alice")
        let me = user(context.peerId, name: "Me")
        let secret = TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: friend.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let peers = SimpleDictionary<PeerId, Peer>([groupId: group, secretId: secret, friend.id: friend, me.id: me])
        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        let secretInt = ChatInteraction(chatLocation: .peer(secretId), context: context, mode: .history)

        func makeItem(peerId: PeerId = groupId, id: Int32, incoming: Bool, text: String, attrs: [MessageAttribute] = [], media: [Media] = [], via target: ChatInteraction? = nil) throws -> ChatCompactTextItem {
            let msg = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000 + id * 30,
                                          flags: incoming ? [.Incoming] : [], author: incoming ? friend : me, text: text, attributes: attrs, media: media, peers: peers)
            let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 680, height: 0), entry: bubbleTestEntry(msg), interaction: target ?? interaction, presentation: theme, channelCommentButton: nil))
            _ = item.makeSize(680, oldWidth: 0)
            return item
        }

        let plainItem = try makeItem(id: 1, incoming: true, text: "Plain hello with combining mark a\u{0307}\u{0323}")
        XCTAssertEqual(plainItem.text.string, "Plain hello with combining mark a\u{0323}\u{0307}")
        XCTAssertTrue(ChatCompactRowHelpers.plain(plainItem.text))
        let plainLayout = try XCTUnwrap(plainItem.textRowLayout(width: 680, textOffset: 0))
        let plainFamilies = try XCTUnwrap(ChatLoomTextBubble.textFamilies(plainLayout.body.layout))
        XCTAssertTrue(!plainLayout.hidesBody && plainLayout.body.hosted != nil && plainFamilies.isEmpty)

        let entityItem = try makeItem(id: 2, incoming: false, text: "Spoiler bold https://example.com italic", attrs: [TextEntitiesMessageAttribute(entities: [
            .init(range: 0 ..< 7, type: .Spoiler), .init(range: 8 ..< 12, type: .Bold), .init(range: 13 ..< 32, type: .Url), .init(range: 33 ..< 39, type: .Italic)
        ])])
        XCTAssertFalse(ChatCompactRowHelpers.plain(entityItem.text))
        XCTAssertEqual(entityItem.accessibilityCustomActions?.first.map { $0.perform() ? $0.name : "" }, "Spoiler")
        XCTAssertEqual(interaction.presentation.interfaceState.revealedSpoilers, [try XCTUnwrap(entityItem.message).id])
        XCTAssertTrue(try XCTUnwrap(entityItem.textRowLayout(width: 680, textOffset: 0)).families.isSuperset(of: [.richText, .links, .entities]))

        let quoteText = "Quoted block\nwith trailing space "
        let quoteItem = try makeItem(id: 3, incoming: true, text: quoteText, attrs: [TextEntitiesMessageAttribute(entities: [.init(range: 0 ..< quoteText.utf16.count, type: .BlockQuote(isCollapsed: false))])])
        XCTAssertTrue(quoteItem.foldedBody != nil && quoteItem.height > 0)
        XCTAssertNotNil(try makeItem(peerId: secretId, id: 4, incoming: true, text: "Open https://telegram.org now", via: secretInt).textRowLayout(width: 680, textOffset: 0))

        let wpContent = TelegramMediaWebpageLoadedContent(url: "https://example.com/post", displayUrl: "example.com/post", hash: 1, type: "article", websiteName: "Example", title: "Preview",
                                                          text: "A multi-line preview description for verifying webpage measurement reuse across resizes.", embedUrl: nil, embedType: nil, embedSize: nil,
                                                          duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)
        let wpMsg = makeChatTestMessage(stableId: 5, id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 5), timestamp: 1_800_000_150, flags: [.Incoming], author: friend,
                                        text: "Check https://example.com/post", attributes: [TextEntitiesMessageAttribute(entities: [.init(range: 6 ..< 30, type: .Url)])],
                                        media: [TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 7001), content: .Loaded(wpContent))], peers: peers)
        let wpItem = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 680, height: 0), entry: bubbleTestEntry(wpMsg), interaction: interaction, presentation: theme, channelCommentButton: nil))
        let initWpSize = try XCTUnwrap(wpItem.webpageLayout?.size)
        _ = wpItem.makeSize(680, oldWidth: 0)
        XCTAssertEqual(wpItem.webpageLayout?.size, initWpSize)
        _ = wpItem.makeSize(280, oldWidth: 680)
        let narrowFresh = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 280, height: 0), entry: bubbleTestEntry(wpMsg), interaction: interaction, presentation: theme, channelCommentButton: nil))
        _ = narrowFresh.makeSize(280, oldWidth: 0)
        XCTAssertEqual(wpItem.webpageLayout?.size, narrowFresh.webpageLayout?.size)
        XCTAssertEqual(wpItem.height, narrowFresh.height, accuracy: 0.001)
        _ = wpItem.makeSize(680, oldWidth: 280)
        XCTAssertEqual(wpItem.webpageLayout?.size, initWpSize)

        let scheduled = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .scheduled)
        let known: [Int32] = [60, 300, 86400, 7 * 86400, 14 * 86400, 30 * 86400, 91 * 86400, 182 * 86400, 365 * 86400]
        for (index, period) in ([nil, 120] + known.map(Optional.some)).enumerated() {
            let msg = makeChatTestMessage(stableId: UInt32(100 + index), id: MessageId(peerId: groupId, namespace: Namespaces.Message.ScheduledCloud, id: Int32(100 + index)),
                                          timestamp: 1_800_000_600, author: me, text: "Scheduled \(index)",
                                          attributes: period.map { [OutgoingScheduleInfoMessageAttribute(scheduleTime: 1_800_000_600, repeatPeriod: $0)] } ?? [], peers: peers)
            let media = ChatCompactChrome.stampTime(msg, interaction: scheduled, date: Date(timeIntervalSince1970: TimeInterval(msg.timestamp) - context.timeDifference))
            XCTAssertEqual(media.contains(" · "), period.map(known.contains) ?? false)
            let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 680, height: 0), entry: bubbleTestEntry(msg), interaction: scheduled, presentation: theme, channelCommentButton: nil))
            XCTAssertEqual(try XCTUnwrap(item.dateText?.string), (period == 120 ? " " : "") + media.replacingOccurrences(of: " · ", with: " "))
        }
    }

    func testRichDocumentWithFoldedQuoteCodeAndEditedTrailingText() throws {
        try cardContext { _, peer, interaction in
            let page = InstantPage(blocks: [
                .paragraph(.concat([.plain("🆘 "), .bold(.plain("Restore request #2459"))])),
                .paragraph(.concat([.plain("Victim "), .textHashtag(text: .plain("#tq8479455915"))])),
                .paragraph(.concat([.bold(.plain("Login issue: ")), .plain("Too many attempts")]))
            ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            func richMsg(id: Int32, text: String, extra: [MessageAttribute] = []) -> Message {
                cardMessage(id: id, chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming]).withUpdatedText(text)
                    .withUpdatedAttributes([RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)] + extra)
            }

            let quote = "First 😀\nSecond\nThird\nFourth\nFifth"
            let code = "let answer = 42"
            let text = "قبل 😀\n\(quote)\nNext\n\(code)\nAfter"
            func range(_ s: String) -> Range<Int> { let r = (text as NSString).range(of: s); return r.location ..< NSMaxRange(r) }
            let richQuoteMsg = richMsg(id: 303, text: text, extra: [TextEntitiesMessageAttribute(entities: [
                .init(range: range(quote), type: .BlockQuote(isCollapsed: true)),
                .init(range: range("Second"), type: .Spoiler),
                .init(range: range(code), type: .Pre(language: "swift"))
            ])])
            var revealed: Set<Int> = []
            interaction.toggleQuote = { XCTAssertEqual($0.messageId, richQuoteMsg.id); revealed.insert($0.index) }
            func buildRow(_ width: CGFloat) throws -> (ChatCompactTextItem, ChatLoomDrawnTextRun, [ChatDrawnSelectableText]) {
                let entry = ChatHistoryEntry.MessageEntry(richQuoteMsg, richQuoteMsg.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(quoteRevealed: revealed)))
                let item = try XCTUnwrap(prepareRows([entry], interaction: interaction, width: width).first as? ChatCompactTextItem)
                let bubble = try XCTUnwrap(item.textRowLayout(width: width, textOffset: 0))
                let pageFrame = try XCTUnwrap(bubble.extras.anchors.first { $0.id == "richtext" }).frame
                let owner = ChatLoomDrawnRows(textOffset: 0)
                owner.begin(item, key: 1, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(bubble))
                defer { owner.end(item) }
                let reg = try XCTUnwrap(owner.registration(for: 1))
                let run = try XCTUnwrap(reg.textRuns.first { $0.kind == .quoteExpand(block: 1) })
                XCTAssertEqual(run.part, "tx1")
                XCTAssertGreaterThanOrEqual(run.frame.minY, pageFrame.maxY)
                XCTAssertTrue(reg.textRuns.contains { $0.kind == .spoiler && run.frame.intersects($0.frame) })
                let copy = try XCTUnwrap(reg.textRuns.first { $0.kind == .codeCopy(quote: 0) })
                var copied: String?
                copy.layout.interactions.copyToClipboard = { copied = $0 }
                XCTAssertTrue(copy.perform(item: item, window: nil))
                XCTAssertEqual(copied?.trimmingCharacters(in: .newlines), code)
                let stamp = try XCTUnwrap(reg.texts.first { $0.role == .time }).frame
                XCTAssertTrue(bubble.backdrop.frame.contains(stamp) && stamp.minY >= copy.frame.maxY)
                let selectable = reg.texts.filter(\.selectable)
                let bodies = selectable.filter { $0.role == .body }
                XCTAssertEqual(bodies.count, item.foldedBody?.blocks.count)
                return (item, run, selectable.map(\.layout))
            }
            defer { selectManager.removeAll() }
            let (collapsed, run, layouts) = try buildRow(390)
            let selected = NSRange(location: 0, length: "First 😀".utf16.count)
            let title = try XCTUnwrap(layouts.first)
            let idx = try XCTUnwrap(layouts.firstIndex { $0 === run.layout })
            for (pos, rng) in [(0, NSRange(location: 0, length: title.value.length)), (idx, selected)] {
                layouts[pos].selectedRange.range = rng
                selectManager.add(range: rng, layout: layouts[pos], header: nil, stableId: collapsed.stableId, index: pos)
            }
            XCTAssertEqual(selectManager.selectedText, title.value.string.trimmingCharacters(in: .whitespacesAndNewlines) + "\nFirst 😀")
            let expected = (text as NSString).range(of: "First 😀")
            XCTAssertEqual(collapsed.foldedBody?.selectedRange, expected)
            let hit = try XCTUnwrap(try XCTUnwrap(ChatLoomQuoteLayout.lookup(collapsed, messageId: richQuoteMsg.id)).selections(text: "First 😀", offset: expected.location).first)
            XCTAssertTrue(hit.layout === run.layout && !hit.rects().isEmpty)
            XCTAssertTrue(run.perform(item: collapsed, window: nil))
            let (expanded, expRun, updated) = try buildRow(412)
            XCTAssertEqual(updated.first?.selectedRange.range, NSRange(location: 0, length: title.value.length))
            XCTAssertEqual(expRun.layout.selectedRange.range, selected)
            _ = collapsed.makeSize(412, oldWidth: 390)
            XCTAssertEqual(collapsed.foldedBody?.selectedRange, expected)
            selectManager.removeAll()
            XCTAssertNil(collapsed.foldedBody?.selectedRange)
            XCTAssertTrue(!expRun.layout.hasSelectText && expRun.frame.height > run.frame.height && expanded.height > collapsed.height)

            let appended = "\n\nRecent sessions of user #tq8479455915 were logged out."
            let hash = (appended as NSString).range(of: "#tq8479455915")
            let pageOnly = try XCTUnwrap(prepareRows([bubbleTestEntry(richMsg(id: 301, text: ""), isRead: false)], interaction: interaction, width: 460).first as? ChatCompactTextItem)
            let edited = try XCTUnwrap(prepareRows([bubbleTestEntry(richMsg(id: 302, text: appended, extra: [TextEntitiesMessageAttribute(entities: [.init(range: hash.location ..< NSMaxRange(hash), type: .Hashtag)]), EditedMessageAttribute(date: 1_800_000_100, isHidden: false)]), isRead: false)], interaction: interaction, width: 460).first as? ChatCompactTextItem)
            XCTAssertNil(pageOnly.richTrailingTextTop)
            let pageBubble = try XCTUnwrap(pageOnly.textRowLayout(width: 460, textOffset: 0))
            let editedBubble = try XCTUnwrap(edited.textRowLayout(width: 460, textOffset: 0))
            let editedAnchor = try XCTUnwrap(editedBubble.extras.anchors.first { $0.id == "richtext" }).frame
            XCTAssertEqual(editedAnchor, try XCTUnwrap(pageBubble.extras.anchors.first { $0.id == "richtext" }).frame)
            let trailing = try XCTUnwrap(editedBubble.extras.parts.first { $0.suffix == "tx" }).text
            XCTAssertEqual((trailing.layout as? ChatHostSelectableText)?.attributedString.string, appended)
            XCTAssertEqual(trailing.origin.y, editedAnchor.minY + (try XCTUnwrap(edited.richTrailingTextTop)), accuracy: 0.001)
            XCTAssertTrue(trailing.origin.y >= editedAnchor.maxY && editedBubble.backdrop.frame.contains(CGRect(origin: trailing.origin, size: trailing.drawingSize)))
            XCTAssertEqual(edited.height - pageOnly.height, editedBubble.backdrop.frame.height - pageBubble.backdrop.frame.height, accuracy: 0.5)
        }
    }
}
