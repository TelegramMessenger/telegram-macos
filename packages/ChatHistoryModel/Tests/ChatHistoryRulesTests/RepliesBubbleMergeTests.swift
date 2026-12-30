import Foundation
import XCTest
import RepliesPeerIds
@testable import TelegramCore
import ChatHistoryRules

final class RepliesBubbleMergeTests: XCTestCase {
    private let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))
    private let discussionGroup = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2000))
    private let repliesPeer = RepliesPeerIds.current
    private let channelPeer = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3000))
    private func user(_ id: Int64, _ name: String) -> TelegramUser {
        TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    private func group(_ id: EnginePeer.Id, _ title: String) -> TelegramChannel {
        TelegramChannel(id: id, accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
    private func message(peerId: EnginePeer.Id, author: EngineRawPeer?, forwardAuthor: EngineRawPeer?, timestamp: Int32, sourcePeerId: EnginePeer.Id?) -> EngineRawMessage {
        var peers: [EnginePeer.Id: EngineRawPeer] = [peerId: peerId == channelPeer ? group(peerId, "Channel") : user(peerId.id._internalGetInt64Value(), "Chat")]
        for peer in [author, forwardAuthor] {
            if let peer = peer {
                peers[peer.id] = peer
            }
        }
        peers[discussionGroup] = group(discussionGroup, "Discussion")
        var attributes: [EngineMessage.Attribute] = []
        if let sourcePeerId = sourcePeerId {
            attributes.append(SourceReferenceMessageAttribute(messageId: EngineMessage.Id(peerId: sourcePeerId, namespace: Namespaces.Message.Cloud, id: 10)))
        }
        var forwardInfo: EngineMessage.ForwardInfo?
        if let forwardAuthor = forwardAuthor {
            forwardInfo = .init(author: forwardAuthor, source: forwardAuthor, sourceMessageId: EngineMessage.Id(peerId: sourcePeerId ?? discussionGroup, namespace: Namespaces.Message.Cloud, id: 10), date: timestamp - 5, authorSignature: nil, psaType: nil, flags: [])
        }
        return EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forwardInfo, author: author, text: "comment", attributes: attributes, media: [], peers: EngineSimpleDictionary(peers), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
    private func ownMessage(_ id: Int32, timestamp: Int32, media: [EngineRawMedia]) -> EngineRawMessage {
        let chat = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(500))
        let me = user(100, "Me")
        let peers: [EnginePeer.Id: EngineRawPeer] = [chat: user(500, "Chat"), me.id: me]
        return EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: chat, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: me, text: "", attributes: [], media: media, peers: EngineSimpleDictionary(peers), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
    func testSkinRuleGroupsRoundVideosAndLongerPausesByAuthorAndTime() {
        let round = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 3), partialReference: nil, resource: LocalFileMediaResource(fileId: 3), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 10, attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let text = ownMessage(1, timestamp: 1000, media: [])
        let video = ownMessage(2, timestamp: 1010, media: [round])
        let late = ownMessage(3, timestamp: 1010 + 700, media: [])
        let tdesktop = BubbleRunRule(window: 900, joinsRoundVideos: true)
        XCTAssertEqual(BubbleRunRule.standard, BubbleRunRule(window: 600, joinsRoundVideos: false))
        XCTAssertFalse(shouldMergeBubbles(upper: text, lower: video, accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: video, lower: late, accountPeerId: accountPeerId, rule: tdesktop.withWindow(600)))
        XCTAssertTrue(shouldMergeBubbles(upper: text, lower: video, accountPeerId: accountPeerId, rule: tdesktop))
        XCTAssertTrue(shouldMergeBubbles(upper: video, lower: late, accountPeerId: accountPeerId, rule: tdesktop))
        XCTAssertFalse(shouldMergeBubbles(upper: text, lower: ownMessage(4, timestamp: 1000 + 900, media: []), accountPeerId: accountPeerId, rule: tdesktop))
    }

    func testRepliesCopiesOfDifferentAuthorsDoNotMerge() {
        let first = message(peerId: repliesPeer, author: user(501, "AeroXP"), forwardAuthor: user(501, "AeroXP"), timestamp: 1000, sourcePeerId: discussionGroup)
        let second = message(peerId: repliesPeer, author: user(502, "Katy"), forwardAuthor: user(502, "Katy"), timestamp: 1300, sourcePeerId: discussionGroup)
        XCTAssertFalse(shouldMergeBubbles(upper: first, lower: second, accountPeerId: accountPeerId))
    }

    func testRepliesCopiesOfTheSameAuthorMerge() {
        let first = message(peerId: repliesPeer, author: user(501, "AeroXP"), forwardAuthor: user(501, "AeroXP"), timestamp: 1000, sourcePeerId: discussionGroup)
        let second = message(peerId: repliesPeer, author: user(501, "AeroXP"), forwardAuthor: user(501, "AeroXP"), timestamp: 1200, sourcePeerId: discussionGroup)
        XCTAssertTrue(shouldMergeBubbles(upper: first, lower: second, accountPeerId: accountPeerId))
    }

    func testRepliesCopiesResolveAuthorFromForwardInfoWhenAuthorIsMissing() {
        let first = message(peerId: repliesPeer, author: nil, forwardAuthor: user(501, "AeroXP"), timestamp: 1000, sourcePeerId: discussionGroup)
        let second = message(peerId: repliesPeer, author: nil, forwardAuthor: user(502, "Katy"), timestamp: 1300, sourcePeerId: discussionGroup)
        XCTAssertFalse(shouldMergeBubbles(upper: first, lower: second, accountPeerId: accountPeerId))
    }

    func testChannelCopiesQuotingTheSameSourceChatStillMerge() {
        let first = message(peerId: channelPeer, author: nil, forwardAuthor: nil, timestamp: 1000, sourcePeerId: discussionGroup)
        let second = message(peerId: channelPeer, author: nil, forwardAuthor: nil, timestamp: 1200, sourcePeerId: discussionGroup)
        XCTAssertTrue(shouldMergeBubbles(upper: first, lower: second, accountPeerId: accountPeerId))
    }

    func testExtremeTimestampsDoNotOverflowInBubbleMerge() {
        let sender = user(501, "Alice")
        let old = message(peerId: sender.id, author: sender, forwardAuthor: nil, timestamp: -1_000_000_000, sourcePeerId: nil)
        let recent = message(peerId: sender.id, author: sender, forwardAuthor: nil, timestamp: 1_700_000_000, sourcePeerId: nil)
        XCTAssertFalse(shouldMergeBubbles(upper: old, lower: recent, accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: recent, lower: old, accountPeerId: accountPeerId))
    }

    func testBubbleMergeCoversChannelSignaturesPaidMarkupImportedAndMediaRules() {
        let peerId = user(501, "Alice").id
        let alice = user(501, "Alice")
        let bob = user(502, "Bob")
        let basePeers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([peerId: alice, accountPeerId: user(100, "Me"), bob.id: bob])

        func makeMsg(id: Int32, peerId: EnginePeer.Id = peerId, namespace: EngineMessage.Id.Namespace = Namespaces.Message.Cloud, timestamp: Int32 = 1000, flags: EngineMessage.Flags = [.Incoming], author: EngineRawPeer? = alice, forwardInfo: EngineMessage.ForwardInfo? = nil, attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = [], peers: EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer> = basePeers) -> EngineRawMessage {
            EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: namespace, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forwardInfo, author: author, text: "m", attributes: attributes, media: media, peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }

        XCTAssertTrue(shouldMergeBubbles(upper: makeMsg(id: 1, timestamp: 1000), lower: makeMsg(id: 2, timestamp: 1100), accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, timestamp: 1000), lower: makeMsg(id: 2, timestamp: 1700), accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, flags: [.Incoming]), lower: makeMsg(id: 2, flags: []), accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, peerId: peerId), lower: makeMsg(id: 2, peerId: bob.id), accountPeerId: accountPeerId))

        let markup = ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: [ReplyMarkupButton(title: "Go", titleWhenForwarded: nil, action: .url("https://t.me"), style: nil)])], flags: [.inline], placeholder: nil)
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, attributes: [markup]), lower: makeMsg(id: 2), accountPeerId: accountPeerId))
        XCTAssertTrue(shouldMergeBubbles(upper: makeMsg(id: 1), lower: makeMsg(id: 2, attributes: [markup]), accountPeerId: accountPeerId))

        let paid = PaidStarsMessageAttribute(stars: StarsAmount(value: 10, nanos: 0), postponeSending: false)
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, attributes: [paid]), lower: makeMsg(id: 2, attributes: [paid]), accountPeerId: accountPeerId))
        XCTAssertTrue(shouldMergeBubbles(upper: makeMsg(id: 1, attributes: [paid]), lower: makeMsg(id: 2), accountPeerId: accountPeerId))

        let impA = EngineMessage.ForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 5000, authorSignature: nil, psaType: nil, flags: [.isImported])
        let impB = EngineMessage.ForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 5100, authorSignature: nil, psaType: nil, flags: [.isImported])
        let impC = EngineMessage.ForwardInfo(author: bob, source: nil, sourceMessageId: nil, date: 5100, authorSignature: nil, psaType: nil, flags: [.isImported])
        XCTAssertTrue(shouldMergeBubbles(upper: makeMsg(id: 1, timestamp: 1000, flags: [.Incoming], forwardInfo: impA), lower: makeMsg(id: 2, timestamp: 5000, flags: [], forwardInfo: impB), accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, timestamp: 1000, forwardInfo: impA), lower: makeMsg(id: 2, timestamp: 1001, forwardInfo: impC), accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, forwardInfo: impA), lower: makeMsg(id: 2), accountPeerId: accountPeerId))
        XCTAssertEqual([impB, impC, nil].map { isSameListAuthor(upper: makeMsg(id: 1, forwardInfo: impA), lower: makeMsg(id: 2, forwardInfo: $0), accountPeerId: accountPeerId) }, [true, false, false])

        let grp = group(channelPeer, "G")
        let grpPeers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([channelPeer: grp])
        let sigA = AuthorSignatureMessageAttribute(signature: "Admin A")
        let sigB = AuthorSignatureMessageAttribute(signature: "Admin B")
        XCTAssertTrue(shouldMergeBubbles(upper: makeMsg(id: 1, peerId: channelPeer, author: grp, attributes: [sigA], peers: grpPeers), lower: makeMsg(id: 2, peerId: channelPeer, author: grp, attributes: [sigA], peers: grpPeers), accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, peerId: channelPeer, author: grp, attributes: [sigA], peers: grpPeers), lower: makeMsg(id: 2, peerId: channelPeer, author: grp, attributes: [sigB], peers: grpPeers), accountPeerId: accountPeerId))

        let actionMedia = TelegramMediaAction(action: .groupCreated(title: "x"))
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, media: [actionMedia]), lower: makeMsg(id: 2), accountPeerId: accountPeerId))
    }
}

private extension BubbleRunRule {
    func withWindow(_ window: Int32) -> BubbleRunRule {
        BubbleRunRule(window: window, joinsRoundVideos: joinsRoundVideos)
    }
}
