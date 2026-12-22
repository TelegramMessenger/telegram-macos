import Foundation
import LoomCore
import Postbox
import TelegramCore
import TelegramUtils
import XCTest
@testable import FeatureScreensUI

final class ChannelEventLogMessageTests: XCTestCase {
    func testBundledServiceRightsAndLogMessageTimestamp() {
        let service = FeatureStrings("channel.eventlog.message")
        XCTAssertFalse(service(["kind": "deleted", "actor": "Ana", "count": 3, "detail": "Bob", "enabled": true]).isEmpty)
        XCTAssertFalse(stringForRight(right: .canInviteUsers, isGroup: true, defaultBannedRights: nil).isEmpty)
        XCTAssertEqual(stringForRight(right: [], isGroup: true, defaultBannedRights: nil), "")

        let id = MessageId(peerId: PeerId(1), namespace: 0, id: 2)
        let message = Message(stableId: 3, stableVersion: 4, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: 5, timestamp: 6, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [MemoryBuffer(data: Data([7]))], forwardInfo: nil, author: nil, text: "Log event", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let display = channelEventLogMessageWithTimestamp(message, 8)
        XCTAssertTrue(display.timestamp == 8 && display.customTags.isEmpty && display.id == message.id && display.stableId == 3 && display.stableVersion == 4 && display.threadId == 5 && display.flags == [.Incoming] && display.text == "Log event")
        XCTAssertTrue(message.timestamp == 6 && message.customTags.count == 1)
    }

    func testAdminRightsDiffListsChannelAndGroupRights() {
        let channel: [TelegramChatAdminRightsFlags] = [.canPostMessages, .canManageDirect, .canEditMessages]
        XCTAssertEqual(eventLogAdminRightsDiff(added: TelegramChatAdminRightsFlags(channel), removed: [.canInviteUsers]),
                       channel.map { "\n+ \($0.localizedString)" } + ["\n- \(TelegramChatAdminRightsFlags.canInviteUsers.localizedString)"])
        let group: [TelegramChatAdminRightsFlags] = [.canBanUsers, .canPinMessages, .canManageTopics]
        XCTAssertEqual(eventLogAdminRightsDiff(added: [], removed: TelegramChatAdminRightsFlags(group)), group.map { "\n- \($0.localizedString)" })
    }

    func testBannedRightsDiffListsMediaReactionAndTopicRights() {
        let rights: [TelegramChatBannedRightsFlags] = [.banSendPhotos, .banSendVideos, .banSendFiles, .banSendMusic, .banSendVoice, .banSendInstantVideos, .banSendReactions, .banManageTopics]
        XCTAssertFalse(rights.contains { $0.localizedString.isEmpty })
        XCTAssertEqual(eventLogBannedRightsDiff(added: TelegramChatBannedRightsFlags(rights), removed: []), rights.map { "\n- \($0.localizedString)" })
        XCTAssertEqual(eventLogBannedRightsDiff(added: [], removed: TelegramChatBannedRightsFlags(rights)), rights.map { "\n+ \($0.localizedString)" })
    }
}
