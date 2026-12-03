import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func storedStory(id: Int32) -> CodableEntry? {
        let item = Stories.StoredItem.item(Stories.Item(id: id, timestamp: 1_800_000_000, expirationTimestamp: 1_900_000_000, media: nil, alternativeMediaList: [], mediaAreas: [],
                                                        text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isCloseFriends: false,
                                                        isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil,
                                                        forwardInfo: nil, music: nil, authorId: nil, folderIds: nil))
        return CodableEntry(item)
    }

    private func storyCardUser(_ id: Int64, name: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: .personal(7), firstName: name, lastName: nil, username: nil, phone: nil,
                     photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                     profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func storyCardMessage(chat: TelegramUser, mention: Bool, stored: Bool, expired: Bool = false, forwardedFrom: Peer? = nil) -> Message {
        let storyId = StoryId(peerId: chat.id, id: 5)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        var stories: [StoryId: CodableEntry] = [:]
        if expired {
            stories[storyId] = CodableEntry(data: Data())
        } else if stored, let entry = storedStory(id: 5) {
            stories[storyId] = entry
        }
        let forward = forwardedFrom.map { MessageForwardInfo(author: $0, source: nil, sourceMessageId: nil, date: 1_800_000_000, authorSignature: nil, psaType: nil, flags: []) }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: forward, author: chat, text: "", attributes: [],
                       media: [TelegramMediaStory(storyId: storyId, isMention: mention)], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: stories)
    }

    func testLiveStoryMentionBuildsAPreviewCardThatOpensTheStory() throws {
        applyMacEnglishStrings()
        try cardContext { _, _, interaction in
            let chat = storyCardUser(40, name: "Alice")
            var opened: [StoryId] = []
            interaction.openStory = { _, id in opened.append(id) }
            let message = storyCardMessage(chat: chat, mention: true, stored: true)
            let item = try XCTUnwrap(ChatCompactStoryMentionItem.makeMention(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme))
            XCTAssertEqual(item.cardHeight, 10 + 80 + 10 + item.info.layoutSize.height + 10, accuracy: 0.5)
            XCTAssertEqual(item.info.attributedString.string, "Alice mentioned you in a story")
            let card = try XCTUnwrap(item.drawnCard(width: 460))
            XCTAssertEqual(card.kind, .story)
            XCTAssertTrue(card.groups.contains { group in group.layers.contains { if case .tap = $0 { return true } else { return false } } })
            XCTAssertTrue(item.open())
            XCTAssertEqual(opened, [StoryId(peerId: chat.id, id: 5)])
        }
    }

    func testStoryMentionsThatAreExpiredOrNotLoadedOrNotMentionsAreNotPreviewCards() throws {
        try cardContext { _, _, interaction in
            let chat = storyCardUser(41, name: "Alice")
            for (mention, stored, expired) in [(true, true, true), (true, false, false), (false, true, false)] {
                let message = storyCardMessage(chat: chat, mention: mention, stored: stored, expired: expired)
                XCTAssertNil(ChatCompactStoryMentionItem.makeMention(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme),
                             "mention \(mention) stored \(stored) expired \(expired)")
            }
        }
    }

    func testAForwardedStoryShowsForwardedStoryFromItsAuthorInsteadOfTheForwardHeader() throws {
        applyMacEnglishStrings()
        try cardContext { _, _, interaction in
            let author = storyCardUser(42, name: "Alice")
            let forwarder = storyCardUser(43, name: "Carol")
            let message = storyCardMessage(chat: author, mention: false, stored: true, forwardedFrom: forwarder)
            let source = try XCTUnwrap(ChatCompactForward.source(message, entry: cardEntry(message), interaction: interaction, presentation: theme, incoming: true))
            XCTAssertTrue(source.string.string.contains("Alice"))
            XCTAssertFalse(source.string.string.contains("Carol"))
        }
    }

    func testALoadingSharedStoryIsARealTextRowWithAPlaceholderThatShrinksInNarrowWindows() throws {
        applyMacEnglishStrings()
        try cardContext { context, chat, interaction in
            let shared = storyCardMessage(chat: chat, mention: false, stored: false)
            let entry = cardEntry(shared)
            XCTAssertFalse(ChatCompactTextEntry.isLoadingStory(shared, context: context))
            XCTAssertNil(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil))
            ChatCompactTextEntry.loadingStoryProbe = { _ in true }
            defer { ChatCompactTextEntry.loadingStoryProbe = nil }
            XCTAssertTrue(ChatCompactTextEntry.eligible(entry, interaction: interaction, context: context))
            let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil))
            XCTAssertEqual(item.accessibilityLabel, "Loading...")
            for width in [700, 460, 300, 200] as [CGFloat] {
                _ = item.makeSize(width, oldWidth: 0)
                let geometry = try XCTUnwrap(item.geometry, "width \(width)")
                let side = max(1, min(geometry.blockWidth, 320))
                XCTAssertEqual(geometry.contentSize.height, side, accuracy: 0.5, "width \(width)")
                XCTAssertEqual(geometry.contentSize.width, side * 9 / 16, accuracy: 0.5, "width \(width)")
                XCTAssertLessThanOrEqual(geometry.bubbleFrame.width, width)
                let layout = try XCTUnwrap(item.textRowLayout(width: width, textOffset: 0), "width \(width)")
                XCTAssertNil(layout.body)
                let bubble = ChatLoomTextBubble.make(layout)
                XCTAssertNotNil(bubble.extras.shimmer)
                XCTAssertEqual(bubble.extras.boxes.count, 1)
                XCTAssertEqual(bubble.extras.boxes.first?.frame.size, geometry.contentSize)
                XCTAssertNotNil(layout.time)
            }
            let mention = storyCardMessage(chat: chat, mention: true, stored: false)
            XCTAssertNil(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: cardEntry(mention), interaction: interaction, presentation: theme, channelCommentButton: nil))
        }
    }

    func testALoadingSharedStoryInTheListLayoutAndFromTheAccountKeepsItsChrome() throws {
        applyMacEnglishStrings()
        try cardContext { _, chat, interaction in
            let shared = storyCardMessage(chat: chat, mention: false, stored: false)
            ChatCompactTextEntry.loadingStoryProbe = { _ in true }
            defer { ChatCompactTextEntry.loadingStoryProbe = nil }
            let list = ChatHistoryEntry.MessageEntry(shared, shared.index, false, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let listItem = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 700, height: 0), entry: list, interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = listItem.makeSize(700, oldWidth: 0)
            XCTAssertEqual(listItem.geometry?.contentSize.height, 320)
            XCTAssertTrue(listItem.isList)
            XCTAssertTrue(listItem.isIncoming)
            let outgoing = Message(stableId: 1, stableVersion: 0, id: shared.id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: shared.timestamp,
                                   flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [],
                                   media: shared.media, peers: shared.peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                                   associatedThreadInfo: nil, associatedStories: [:])
            let outgoingItem = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: cardEntry(outgoing), interaction: interaction, presentation: theme, channelCommentButton: nil))
            XCTAssertFalse(outgoingItem.isIncoming)
        }
    }

    private func storyItem(id: Int32, expiresAt: Int32) -> Stories.StoredItem {
        .item(Stories.Item(id: id, timestamp: 1_800_000_000, expirationTimestamp: expiresAt, media: nil, alternativeMediaList: [], mediaAreas: [],
                           text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isCloseFriends: false,
                           isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil,
                           forwardInfo: nil, music: nil, authorId: nil, folderIds: nil))
    }

    func testTheStoryRingIsUnseenOnlyForAnIncomingStoryNewerThanTheReadMarkerAndAbsentWithoutOneOrAfterExpiry() {
        let live = storyItem(id: 5, expiresAt: 1_900_000_000)
        let ring = { (item: Stories.StoredItem, read: Int32?, incoming: Bool, loading: Bool, now: Int32) in
            ChatCompactStoryMentionItem.ring(for: item, readMaxId: read, isIncoming: incoming, isLoading: loading, now: now)
        }
        XCTAssertEqual(ring(live, 4, true, false, 1_800_000_000), .unseen)
        XCTAssertEqual(ring(live, 5, true, false, 1_800_000_000), .seen)
        XCTAssertEqual(ring(live, 9, true, false, 1_800_000_000), .seen)
        XCTAssertEqual(ring(live, 4, false, false, 1_800_000_000), .seen)
        XCTAssertNil(ring(live, nil, true, false, 1_800_000_000))
        XCTAssertNil(ring(live, 4, true, true, 1_800_000_000))
        XCTAssertNil(ring(live, 4, true, false, 1_900_000_001))
    }

    func testTheMentionCardDrawsTheRingAroundThePictureOnlyWhenTheStoryHasAReadMarker() throws {
        applyMacEnglishStrings()
        try cardContext { _, _, interaction in
            let chat = storyCardUser(45, name: "Alice")
            let message = storyCardMessage(chat: chat, mention: true, stored: true)
            func ringLayers(_ read: Int32?) throws -> [CGRect] {
                let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil,
                                                          .init(nil, MessageEntryAdditionalData(storyReadMaxId: read)))
                let item = try XCTUnwrap(ChatCompactStoryMentionItem.makeMention(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
                let card = try XCTUnwrap(item.drawnCard(width: 460))
                return card.groups.flatMap(\.layers).compactMap { layer in
                    if case let .picture(_, frame, _) = layer, frame.width == ChatCompactStoryMentionItem.ringSide { return frame }
                    return nil
                }
            }
            XCTAssertEqual(try ringLayers(nil).count, 0)
            let unseen = try ringLayers(4)
            XCTAssertEqual(unseen.count, 1)
            XCTAssertEqual(unseen.first?.height, ChatCompactStoryMentionItem.ringSide)
            XCTAssertEqual(try ringLayers(5).count, 1)
            XCTAssertNotNil(ChatCompactStoryMentionItem.ringImage(.unseen, presentation: theme))
            XCTAssertNotNil(ChatCompactStoryMentionItem.ringImage(.seen, presentation: theme))
        }
    }

    func testTheLoadingStoryPlaceholderMaskIsCachedPerSizeAndTheCacheIsBounded() throws {
        let first = try XCTUnwrap(ChatCompactTextItem.loadingStoryMask(size: CGSize(width: 180, height: 320)))
        XCTAssertTrue(first === ChatCompactTextItem.loadingStoryMask(size: CGSize(width: 180, height: 320)))
        for width in 100 ..< 120 {
            _ = ChatCompactTextItem.loadingStoryMask(size: CGSize(width: CGFloat(width), height: 200))
        }
        XCTAssertNotNil(ChatCompactTextItem.loadingStoryMask(size: CGSize(width: 180, height: 320)))
    }

    func testALoadingStoryMentionLabelsItselfLoadingAndTheStateIsCapturedOnceForTheRow() throws {
        applyMacEnglishStrings()
        try cardContext { _, chat, interaction in
            let shared = storyCardMessage(chat: chat, mention: false, stored: false)
            ChatCompactTextEntry.loadingStoryProbe = { _ in true }
            let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: cardEntry(shared), interaction: interaction, presentation: theme, channelCommentButton: nil))
            ChatCompactTextEntry.loadingStoryProbe = { _ in false }
            defer { ChatCompactTextEntry.loadingStoryProbe = nil }
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertEqual(item.accessibilityLabel, "Loading...")
            XCTAssertNotNil(item.textRowLayout(width: 460, textOffset: 0))
        }
    }
}
