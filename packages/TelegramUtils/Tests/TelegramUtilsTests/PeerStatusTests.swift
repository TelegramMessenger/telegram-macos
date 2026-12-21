import AppKit
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramUtils

final class PeerStatusTests: XCTestCase {
    func testGroupStatusJoinsOnlineCountAndBroadcastOmitsIt() throws {
        let storage = try openFixturePostbox()
        let group = channel(1, info: .group(.init(flags: [])))
        let broadcast = channel(2, info: .broadcast(.init(flags: [])))
        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
        let first = expectation(description: "Installed group and channel")
        let summary = CachedChannelParticipantsSummary(memberCount: 42, adminCount: nil, bannedCount: nil, kickedCount: nil)
        let setup = storage.transaction { transaction in
            transaction.updatePeersInternal([group, broadcast], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [group.id, broadcast.id]) { _, _ in
                CachedChannelData().withUpdatedParticipantsSummary(summary)
            }
        }.start(completed: { first.fulfill() })
        wait(for: [first], timeout: 5)
        setup.dispose()

        let font = NSFont.systemFont(ofSize: 13)
        let style = PeerStatusStringTheme(titleFont: font, titleColor: .black, statusFont: font, statusColor: .gray, highlightColor: .blue)
        let cases = [
            (group, Int32(1), TelegramUtils.L.peer.statusMember(42)),
            (group, Int32(3), TelegramUtils.L.peer.statusMember(42) + ", " + TelegramUtils.L.peer.statusMemberOnline(3)),
            (broadcast, Int32(3), TelegramUtils.L.peer.statusSubscribers(42)),
        ]
        for (channel, online, expected) in cases {
            let done = expectation(description: "Displayed channel status")
            let disposable = (storage.peerView(id: channel.id) |> take(1) |> deliverOnMainQueue).start(next: { view in
                let result = stringStatus(for: view, timeDifference: { 0 }, theme: style, onlineMemberCount: online)
                XCTAssertEqual(result.title, "Fixture")
                XCTAssertEqual(result.status, expected)
                XCTAssertEqual(result.statusColor, style.statusColor)
                XCTAssertNil(result.presence)
                done.fulfill()
            })
            wait(for: [done], timeout: 5)
            disposable.dispose()
        }
    }

    private func channel(_ id: Int64, info: TelegramChannelInfo) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: "Fixture", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
}
