import XCTest
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
@testable import ChatUI

final class ChatHistoryChannelCommentsTests: XCTestCase {
    private let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1))
    private let discussionId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testLinkingAndUnlinkingDiscussionUpdatesOnlyTheAffectedHistoryEntry() {
        let post = makeEntry(id: 1, hasThread: true)
        let unrelated = makeEntry(id: 2, hasThread: false)
        let unlinked = [post, unrelated].map { wrapped($0, discussion: .known(nil)) }
        let linked = [post, unrelated].map { wrapped($0, discussion: .known(discussionId)) }

        for (previous, current, visible) in [(unlinked, linked, true), (linked, unlinked, false)] {
            let (deleted, inserted, updated) = proccessEntries(previous, right: current) { $0 }
            XCTAssertTrue(deleted.isEmpty)
            XCTAssertTrue(inserted.isEmpty)
            XCTAssertEqual(updated.map { $0.1.stableId }, [post.stableId])
            XCTAssertEqual(updated.first?.1.channelCommentButton, visible)
        }
    }

    func testConfirmingAnAlreadyEligibleDiscussionDoesNotReplaceTheHistoryEntry() {
        let post = makeEntry(id: 1, hasThread: true)
        let pending = wrapped(post, discussion: .unknown)
        let confirmed = wrapped(post, discussion: .known(discussionId))
        XCTAssertEqual(pending.channelCommentButton, true)
        XCTAssertEqual(confirmed, pending)
    }

    func testExpandedNewsPreviewEligibilityForChannelPost() throws {
        let text = "https://example.com\nquoted\ncode\npre\nspoiler"
        let entities = TextEntitiesMessageAttribute(entities: [
            .init(range: 0..<19, type: .Url),
            .init(range: 20..<26, type: .BlockQuote(isCollapsed: false)),
            .init(range: 27..<31, type: .Code),
            .init(range: 32..<35, type: .Pre(language: nil)),
            .init(range: 36..<43, type: .Spoiler)
        ])
        let entry = makeEntry(id: 1, hasThread: true, text: text, additionalAttributes: [
            EditedMessageAttribute(date: 1_700_000_100, isHidden: false),
            AuthorSignatureMessageAttribute(signature: "Editor"),
            ForwardOptionsMessageAttribute(hideNames: true, hideCaptions: false),
            ConsumableContentMessageAttribute(consumed: false),
            ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [], topPeers: []),
            RestrictedContentMessageAttribute(rules: []),
            entities
        ])
        let post = try XCTUnwrap(entry.message)
        XCTAssertTrue(ChatCompactTextEntry.newsPreviewEligible(post, contentSettings: .default))

        let embeddedEmoji = TextEntitiesMessageAttribute(entities: [.init(range: 20..<26, type: .CustomEmoji(stickerPack: nil, fileId: 1))])
        let unsupported = post.withUpdatedAttributes(post.attributes.filter { !($0 is TextEntitiesMessageAttribute) } + [embeddedEmoji])
        XCTAssertFalse(ChatCompactTextEntry.newsPreviewEligible(unsupported, contentSettings: .default))

        let restriction = RestrictedContentMessageAttribute(rules: [.init(platform: "all", reason: "copyright", text: "Unavailable")])
        let restricted = post.withUpdatedAttributes(post.attributes + [restriction])
        XCTAssertFalse(ChatCompactTextEntry.newsPreviewEligible(restricted, contentSettings: .default))
        XCTAssertFalse(ChatCompactTextEntry.newsPreviewEligible(post.withUpdatedText(""), contentSettings: .default))
    }

    private func wrapped(_ entry: ChatHistoryEntry, discussion: CachedChannelData.LinkedDiscussionPeerId) -> ChatWrappedEntry {
        ChatWrappedEntry(appearance: AppearanceWrapperEntry(entry: entry, appearance: appAppearance), tag: nil, commentDiscussionGroupId: discussion)
    }

    private func makeEntry(id: Int32, hasThread: Bool, text: String = "First paragraph.\n\nLast paragraph.", additionalAttributes: [MessageAttribute] = []) -> ChatHistoryEntry {
        let channel = TelegramChannel(id: channelId, accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0,
                                      participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup])),
                                      flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
                                      storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                      emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                                      sendPaidMessageStars: nil, linkedMonoforumId: nil)
        var attributes: [MessageAttribute] = [ViewCountMessageAttribute(count: 101)]
        if hasThread {
            attributes.append(ReplyThreadMessageAttribute(count: 0, latestUsers: [], commentsPeerId: discussionId, maxMessageId: nil, maxReadMessageId: nil))
        }
        let message = Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: id),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000 + id,
                              flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: channel, text: text, attributes: attributes + additionalAttributes, media: [], peers: SimpleDictionary([channelId: channel]),
                              associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }
}
