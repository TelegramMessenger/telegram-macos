import TelegramCore
import XCTest
@testable import ChatListRules

final class ChatListSearchMessagePeerTests: XCTestCase {
    private let me = sampleUser(1, name: "Me"), author = sampleUser(2, name: "Author")

    private func message(in chat: EngineRawPeer, peers known: [EngineRawPeer] = [], threadId: Int64? = nil, forwarded: EngineMessage.ForwardInfo? = nil, attributes: [EngineMessage.Attribute] = []) -> EngineRawMessage {
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        for peer in [chat] + known { peers[peer.id] = peer }
        return EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 5), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: threadId, timestamp: 10, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forwarded, author: me, text: "", attributes: attributes, media: [], peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func forward(author: EngineRawPeer? = nil, source: EngineRawPeer? = nil, signature: String? = nil) -> EngineMessage.ForwardInfo {
        EngineMessage.ForwardInfo(author: author, source: source, sourceMessageId: nil, date: 1, authorSignature: signature, psaType: nil, flags: [])
    }

    func testAMessageOfAnUpgradedGroupShowsTheChannel() {
        let channel = TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9)), accessHash: nil, title: "New", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let group = TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(8)), title: "Old", photo: [], participantCount: 3, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: .init(peerId: channel.id, accessHash: 1), creationDate: 0, version: 0)
        XCTAssertEqual(searchMessagePeer(message(in: group, peers: [channel]), target: .common(.root), accountPeerId: me.id).0.peerId, channel.id)
        XCTAssertEqual(searchMessagePeer(message(in: group), target: .common(.root), accountPeerId: me.id).0.peerId, group.id)
        XCTAssertNil(searchMessagePeer(message(in: group), target: .common(.root), accountPeerId: me.id).1)
    }

    func testASavedMessageShowsWhereItCameFrom() {
        let anonymous = EnginePeer.Id(anonymousSavedMessagesId)
        let cases: [(EngineRawMessage, EnginePeer.Id, Bool)] = [
            (message(in: me, peers: [author], threadId: author.id.toInt64()), author.id, true),
            (message(in: me, peers: [author], attributes: [SourceReferenceMessageAttribute(messageId: EngineMessage.Id(peerId: author.id, namespace: Namespaces.Message.Cloud, id: 3))]), author.id, true),
            (message(in: me, peers: [author], forwarded: forward(author: me, source: author)), author.id, true),
            (message(in: me, peers: [author], forwarded: forward(author: author)), author.id, true),
            (message(in: me, forwarded: forward(author: author)), author.id, false),
            (message(in: me), me.id, true),
            (message(in: me, forwarded: forward(signature: "Hidden")), anonymous, true),
        ]
        for (position, (message, source, shown)) in cases.enumerated() {
            let result = searchMessagePeer(message, target: .savedMessages(me.id), accountPeerId: me.id)
            XCTAssertEqual(result.1, source, "\(position)")
            XCTAssertEqual(result.0.peerId, shown ? source : me.id, "\(position)")
        }
    }
}
