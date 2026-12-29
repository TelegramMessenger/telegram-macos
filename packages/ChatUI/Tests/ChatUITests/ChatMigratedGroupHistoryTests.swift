import Foundation
import ChatHistoryModel
import TelegramTheme
import XCTest
import TelegramCore
import ChatModeTypes
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testOriginalGroupIsUsedOnlyForItsOwnSupergroup() throws {
        let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(51))
        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(52))
        let unrelated = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(53))
        let group = TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 7, role: .member,
                                  membership: .Member, flags: [], defaultBannedRights: nil,
                                  migrationReference: .init(peerId: channelId, accessHash: 1), creationDate: 0, version: 0)
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        let author = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
        peers[author.id] = author
        peers[groupId] = group
        let row = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 1),
                          globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [.Incoming],
                          tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author,
                          text: "Before migration", attributes: [], media: [], peers: peers, associatedMessages: EngineSimpleDictionary(),
                          associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        XCTAssertEqual(ChatCompactChrome.historyPeer(row, chatPeerId: channelId, chatPeer: nil, mode: .history)?.id, groupId)
        XCTAssertNil(ChatCompactChrome.historyPeer(row, chatPeerId: unrelated, chatPeer: nil, mode: .history))
        XCTAssertEqual(ChatCompactChrome.historyPeer(row, chatPeerId: groupId, chatPeer: nil, mode: .history)?.id, groupId)

        try withContext { context in
            let interaction = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
            let size = CGSize(width: 795, height: 0)
            let text = try XCTUnwrap(ChatCompactTextItem(size, entry: bubbleTestEntry(row, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil))
            XCTAssertNotNil(text.chrome.header)
            XCTAssertTrue(text.canHasFloatingPhoto)

            let options = ["Red", "Green", "Blue"].enumerated().map {
                TelegramMediaPollOption(text: $0.element, entities: [], opaqueIdentifier: Data([UInt8($0.offset)]), date: nil, addedBy: nil)
            }
            let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous,
                                         kind: .poll(multipleAnswers: false), text: "Pick a colour", textEntities: [], options: options, correctAnswers: nil,
                                         results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                         isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            let message = row.withUpdatedText("").withUpdatedMedia([poll])
            let card = try XCTUnwrap(ChatCompactCardItem.make(size, entry: bubbleTestEntry(message, isRead: false), interaction: interaction, presentation: theme))
            _ = card.makeSize(size.width, oldWidth: 0)
            XCTAssertNotNil(card.drawnBubble(width: size.width, textOffset: 0, backingScale: 2))
        }
    }
}
