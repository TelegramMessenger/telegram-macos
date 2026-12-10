import Foundation
import Postbox
import XCTest
@testable import ChannelAdminUI

final class ChannelEventLogMessageTests: XCTestCase {
    func testLogMessageUsesEventTimestampAndDropsCustomTags() {
        let id = MessageId(peerId: PeerId(1), namespace: 0, id: 2)
        let message = Message(
            stableId: 3, stableVersion: 4, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil,
            threadId: 5, timestamp: 6, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
            customTags: [MemoryBuffer(data: Data([7]))], forwardInfo: nil, author: nil, text: "Log event",
            attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(),
            associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
        )

        let display = channelEventLogMessageWithTimestamp(message, 8)
        XCTAssertEqual(display.timestamp, 8)
        XCTAssertTrue(display.customTags.isEmpty)
        XCTAssertEqual(display.id, message.id)
        XCTAssertEqual(display.stableId, message.stableId)
        XCTAssertEqual(display.stableVersion, message.stableVersion)
        XCTAssertEqual(display.threadId, message.threadId)
        XCTAssertEqual(display.flags, message.flags)
        XCTAssertEqual(display.text, message.text)
        XCTAssertEqual(message.timestamp, 6)
        XCTAssertEqual(message.customTags.count, 1)
    }
}
