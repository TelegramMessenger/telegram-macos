import XCTest
import Postbox
import TelegramCore
@testable import ChatUI

final class ChatInputNewsBarTests: XCTestCase {
    private func newsChannel(isMember: Bool, isMuted: Bool, isInNews: Bool = false) -> ChatState {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1))
        return .newsChannel(.init(peerId: peerId, title: "News", isMember: isMember, isMuted: isMuted, isInNews: isInNews), right: nil, left: nil)
    }

    func testWithNewsTheChannelKeepsItsNewsBar() {
        for (isMember, isMuted, isInNews) in [(false, false, false), (false, false, true), (true, false, false), (true, true, true)] {
            XCTAssertEqual(chatInputNewsBar(newsChannel(isMember: isMember, isMuted: isMuted, isInNews: isInNews), newsFeedEnabled: true), .news)
        }
    }

    func testWithoutNewsAMemberGetsMuteAndAVisitorJoin() {
        XCTAssertEqual(chatInputNewsBar(newsChannel(isMember: true, isMuted: false), newsFeedEnabled: false), .mute(isMuted: false))
        XCTAssertEqual(chatInputNewsBar(newsChannel(isMember: true, isMuted: true), newsFeedEnabled: false), .mute(isMuted: true))
        XCTAssertEqual(chatInputNewsBar(newsChannel(isMember: false, isMuted: false, isInNews: true), newsFeedEnabled: false), .join)
    }

    func testAnAccessChangeSwitchesOnlyTheNewsBar() {
        let channel = newsChannel(isMember: false, isMuted: false)
        XCTAssertNotEqual(chatInputNewsBar(channel, newsFeedEnabled: true), chatInputNewsBar(channel, newsFeedEnabled: false))
        for state in [ChatState.normal, .editing, .selecting] {
            XCTAssertNil(chatInputNewsBar(state, newsFeedEnabled: true))
            XCTAssertEqual(chatInputNewsBar(state, newsFeedEnabled: true), chatInputNewsBar(state, newsFeedEnabled: false))
        }
    }
}
