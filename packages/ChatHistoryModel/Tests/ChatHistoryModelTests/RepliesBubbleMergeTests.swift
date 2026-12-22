import Foundation
import XCTest
import Postbox
@testable import TelegramCore
import TelegramUtils
@testable import ChatHistoryModel

final class RepliesBubbleMergeTests: XCTestCase {
    override class func setUp() { ChatHistoryModelHooks.install(.placeholder) }
    private let accountPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))
    private let discussionGroup = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2000))
    private let repliesPeer = repliesPeerId
    private let channelPeer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3000))
    private func user(_ id: Int64, _ name: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    private func group(_ id: PeerId, _ title: String) -> TelegramChannel {
        TelegramChannel(id: id, accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
    private func message(peerId: PeerId, author: Peer?, forwardAuthor: Peer?, timestamp: Int32, sourcePeerId: PeerId?) -> Message {
        var peers: [PeerId: Peer] = [peerId: peerId == channelPeer ? group(peerId, "Channel") : user(peerId.id._internalGetInt64Value(), "Chat")]
        for peer in [author, forwardAuthor] {
            if let peer = peer {
                peers[peer.id] = peer
            }
        }
        peers[discussionGroup] = group(discussionGroup, "Discussion")
        var attributes: [MessageAttribute] = []
        if let sourcePeerId = sourcePeerId {
            attributes.append(SourceReferenceMessageAttribute(messageId: MessageId(peerId: sourcePeerId, namespace: Namespaces.Message.Cloud, id: 10)))
        }
        var forwardInfo: MessageForwardInfo?
        if let forwardAuthor = forwardAuthor {
            forwardInfo = .init(author: forwardAuthor, source: forwardAuthor, sourceMessageId: MessageId(peerId: sourcePeerId ?? discussionGroup, namespace: Namespaces.Message.Cloud, id: 10), date: timestamp - 5, authorSignature: nil, psaType: nil, flags: [])
        }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forwardInfo, author: author, text: "comment", attributes: attributes, media: [], peers: SimpleDictionary(peers), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
    private func ownMessage(_ id: Int32, timestamp: Int32, media: [Media]) -> Message {
        let chat = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(500))
        let me = user(100, "Me")
        let peers: [PeerId: Peer] = [chat: user(500, "Chat"), me.id: me]
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: me, text: "", attributes: [], media: media, peers: SimpleDictionary(peers), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
    func testSkinRuleGroupsRoundVideosAndLongerPausesByAuthorAndTime() {
        let round = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 3), partialReference: nil, resource: LocalFileMediaResource(fileId: 3), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 10, attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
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

    func testDownloadSettingsSurviveHistoryProjectionAndOverlayCopies() {
        let defaults = MessageEntryAdditionalData().automaticDownload
        let disabled = defaults.settings.withUpdatedAutomaticDownload(false)
        let moved = defaults.settings.withUpdatedDownloadFolder("/custom/downloads")
        let video = defaults.settings.categories.video.withUpdatedSizeLimit(1024)
        let limited = defaults.settings.withUpdatedCategories(defaults.settings.categories.withUpdatedVideo(video))
        for settings in [defaults.settings, disabled, moved, limited] {
            let data = MessageEntryAdditionalData(automaticDownload: .init(settings))
            let overlay = data.withOverlay(isRevealed: true, factCheckRevealed: false, solutionRevealed: true, pollStateData: .init(), isThreadLoading: false, transribeState: nil)
            XCTAssertEqual(data.automaticDownload.settings, settings)
            XCTAssertEqual(overlay.automaticDownload.settings, settings)
            XCTAssertEqual(overlay.automaticDownload, MessageEntryAdditionalData.AutoDownloadProjection(settings))
            XCTAssertEqual(data == MessageEntryAdditionalData(), settings == defaults.settings)
        }
    }

    func testWallpaperProjectionTracksPresenceAndComparesValuesAcrossUpdates() throws {
        typealias Projection = MessageEntryAdditionalData.CachedDataProjection
        let user = CachedUserData()
        let channel = CachedChannelData()
        let plain = try XCTUnwrap(Projection(from: user))
        let first = try XCTUnwrap(Projection(from: user.withUpdatedWallpaper(.color(0x112233))))
        let same = try XCTUnwrap(Projection(from: channel.withUpdatedWallpaper(.color(0x112233))))
        let changed = try XCTUnwrap(Projection(from: channel.withUpdatedWallpaper(.color(0x445566))))
        XCTAssertNil(Projection(from: nil))
        XCTAssertNil(plain.wallpaper)
        XCTAssertEqual(first.wallpaper, .color(0x112233))
        XCTAssertEqual(first, same)
        XCTAssertNotEqual(first, changed)
        XCTAssertNotEqual(first, plain)
        XCTAssertNotEqual(MessageEntryAdditionalData(cachedData: plain), MessageEntryAdditionalData())
        XCTAssertEqual(MessageEntryAdditionalData(cachedData: first), MessageEntryAdditionalData(cachedData: same))
        XCTAssertNotEqual(MessageEntryAdditionalData(cachedData: first), MessageEntryAdditionalData(cachedData: changed))
    }

    func testEventLogSurvivesOverlayChangesAndKeepsEditsDistinct() throws {
        let original = message(peerId: channelPeer, author: nil, forwardAuthor: nil, timestamp: 1000, sourcePeerId: nil)
        let edit = original.withUpdatedText("Edited")
        let first = AdminLogEvent(id: 100, peerId: channelPeer, date: 1010, action: .editMessage(prev: original, new: edit))
        let second = AdminLogEvent(id: 101, peerId: channelPeer, date: 1020, action: .deleteMessage(edit))
        func row(_ event: AdminLogEvent?) -> ChatHistoryEntry {
            .MessageEntry(edit, edit.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(eventLog: event)))
        }

        let ordinary = row(nil)
        let older = row(first)
        let newer = row(second)
        XCTAssertNil(ordinary.additionalData.eventLog)
        XCTAssertEqual(ordinary.stableId, .message(edit))
        XCTAssertNotEqual(ordinary, older)
        XCTAssertNotEqual(older, newer)
        XCTAssertNotEqual(older.stableId, newer.stableId)
        XCTAssertEqual(older, row(first))
        XCTAssertEqual(newer.additionalData.eventLog, second)
        let revealed = try XCTUnwrap(older.withUpdatedMessageData(for: [edit.id]) { _, data in
            data.withOverlay(isRevealed: true, factCheckRevealed: false, solutionRevealed: false, pollStateData: .init(), isThreadLoading: false, transribeState: nil)
        })
        XCTAssertEqual(revealed.stableId, older.stableId)
        XCTAssertEqual(revealed.additionalData.eventLog, first)
        XCTAssertEqual(revealed.additionalData.isRevealed, true)
        XCTAssertNil(older.additionalData.isRevealed)
        guard case let .editMessage(previous, current) = revealed.additionalData.eventLog?.action else {
            return XCTFail("Missing edit")
        }
        XCTAssertTrue(previous === original)
        XCTAssertTrue(current === edit)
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
        let basePeers = SimpleDictionary<PeerId, Peer>([peerId: alice, accountPeerId: user(100, "Me"), bob.id: bob])

        func makeMsg(id: Int32, peerId: PeerId = peerId, namespace: MessageId.Namespace = Namespaces.Message.Cloud, timestamp: Int32 = 1000, flags: MessageFlags = [.Incoming], author: Peer? = alice, forwardInfo: MessageForwardInfo? = nil, attributes: [MessageAttribute] = [], media: [Media] = [], peers: SimpleDictionary<PeerId, Peer> = basePeers) -> Message {
            Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId, namespace: namespace, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forwardInfo, author: author, text: "m", attributes: attributes, media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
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

        let impA = MessageForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 5000, authorSignature: nil, psaType: nil, flags: [.isImported])
        let impB = MessageForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 5100, authorSignature: nil, psaType: nil, flags: [.isImported])
        let impC = MessageForwardInfo(author: bob, source: nil, sourceMessageId: nil, date: 5100, authorSignature: nil, psaType: nil, flags: [.isImported])
        XCTAssertTrue(shouldMergeBubbles(upper: makeMsg(id: 1, timestamp: 1000, flags: [.Incoming], forwardInfo: impA), lower: makeMsg(id: 2, timestamp: 5000, flags: [], forwardInfo: impB), accountPeerId: accountPeerId))
        XCTAssertFalse(shouldMergeBubbles(upper: makeMsg(id: 1, timestamp: 1000, forwardInfo: impA), lower: makeMsg(id: 2, timestamp: 1001, forwardInfo: impC), accountPeerId: accountPeerId))

        let grp = group(channelPeer, "G")
        let grpPeers = SimpleDictionary<PeerId, Peer>([channelPeer: grp])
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
