import XCTest
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import Colors
import TelegramContext
import TelegramCore
@testable import StatisticsUI
final class MonetizationLoomScreensTests: XCTestCase {
    func testPrivateSharesAreTheTotalWithoutThePublicOnes() {
        for (total, publicShares, expected) in [(12, 5, 7), (12, 0, 12), (3, 5, 0)] {
            XCTAssertEqual(StatisticsPage.privateShares(total: total, publicShares: publicShares), expected)
        }
    }

    func testPublicForwardsKeepTheirShareCount() {
        for (attributes, shares) in [([ForwardCountMessageAttribute(count: 2)], 2), ([ForwardCountMessageAttribute(count: 0)], 0), ([], 0)] as [([MessageAttribute], Int)] {
            let message = EngineMessage(Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: PeerId(7), namespace: 0, id: 1), globallyUniqueId: nil,
                groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [],
                forwardInfo: nil, author: nil, text: "Post", attributes: attributes, media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(),
                associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]))
            guard case let .record(record) = StatisticsPage.forwardRecord(.message(message)).value else { return XCTFail("Missing forward") }
            XCTAssertEqual(record["shares"], .int(shares))
        }
    }

    override func tearDown() {
        AppActions.unregister(.monetizationAdMenuItems)
        super.tearDown()
    }

    func testMonetizationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(Message, any ChatInteractionProtocol), Signal<[ContextMenuItem], NoError>>.monetizationAdMenuItems.name, "monetization.adMenuItems")
        AppActions.register(.monetizationAdMenuItems) { _, _ in .single([]) }
        XCTAssertTrue(AppActions.isRegistered(.monetizationAdMenuItems))
    }
}
