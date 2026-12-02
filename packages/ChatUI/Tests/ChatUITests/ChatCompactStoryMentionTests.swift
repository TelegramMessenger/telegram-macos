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
    private func storyMessage(chat: TelegramUser, mention: Bool, incoming: Bool, expired: Bool) -> Message {
        let storyId = StoryId(peerId: chat.id, id: 5)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        var stories: [StoryId: CodableEntry] = [:]
        if expired { stories[storyId] = CodableEntry(data: Data()) }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? chat : nil, text: "", attributes: [],
                       media: [TelegramMediaStory(storyId: storyId, isMention: mention)], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                       associatedMedia: [:], associatedThreadInfo: nil, associatedStories: stories)
    }

    func testStoryMentionsAreCentredServiceLinesWithTheirTexts() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let incoming = storyMessage(chat: peer, mention: true, incoming: true, expired: false)
            let outgoing = storyMessage(chat: peer, mention: true, incoming: false, expired: false)
            let expiredIncoming = storyMessage(chat: peer, mention: true, incoming: true, expired: true)
            let expiredOutgoing = storyMessage(chat: peer, mention: true, incoming: false, expired: true)
            XCTAssertEqual(ChatLoomHistoryServiceItem.storyMentionText(incoming, isIncoming: true, isLoading: false), "Recipient mentioned you in a story")
            XCTAssertEqual(ChatLoomHistoryServiceItem.storyMentionText(outgoing, isIncoming: false, isLoading: false), "You mentioned Recipient in a story")
            XCTAssertEqual(ChatLoomHistoryServiceItem.storyMentionText(expiredIncoming, isIncoming: true, isLoading: false), "The story you were mentioned in\nis no longer available")
            XCTAssertEqual(ChatLoomHistoryServiceItem.storyMentionText(expiredOutgoing, isIncoming: false, isLoading: false), "The story where you mentioned Recipient\n is no longer available")
            XCTAssertEqual(ChatLoomHistoryServiceItem.storyMentionText(expiredIncoming, isIncoming: true, isLoading: true), "Recipient mentioned you in a story")
            for message in [incoming, outgoing, expiredIncoming, expiredOutgoing] {
                let entry = cardEntry(message)
                XCTAssertTrue(ChatLoomHistoryServiceItem.handles(entry))
                XCTAssertNotNil(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme, anyAction: true))
            }
        }
    }

    func testAStoryThatIsNotAMentionIsNotAServiceLine() throws {
        try cardContext { _, peer, _ in
            let message = storyMessage(chat: peer, mention: false, incoming: true, expired: false)
            XCTAssertFalse(ChatLoomHistoryServiceItem.handles(cardEntry(message)))
        }
    }
}
