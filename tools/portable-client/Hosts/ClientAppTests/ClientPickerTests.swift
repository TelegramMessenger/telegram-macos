@testable import ClientApp
import Postbox
import TelegramCore
import XCTest

final class ClientPickerTests: XCTestCase {
    private func channel(_ number: Int64, _ info: TelegramChannelInfo, _ flags: TelegramChannelFlags = []) -> TelegramChannel {
        TelegramChannel(id: SamplePeers.id(number, Namespaces.Peer.CloudChannel), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: flags,
                        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func testOnlyTheWantedKindsAreOffered() {
        let own = SamplePeers.user(1), person = SamplePeers.user(2), bot = SamplePeers.user(3, isBot: true), deleted = SamplePeers.user(4, nil)
        let group = TelegramGroup(id: SamplePeers.id(5, Namespaces.Peer.CloudGroup), title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        let news = channel(6, .broadcast(TelegramChannelBroadcastInfo(flags: []))), supergroup = channel(7, .group(TelegramChannelGroupInfo(flags: []))), messages = channel(8, .group(TelegramChannelGroupInfo(flags: [])), .isMonoforum)
        let peers: [Peer] = [person, own, bot, deleted, group, news, person, supergroup, messages]
        func offered(_ kinds: Set<String>, _ excluded: Set<PeerId> = []) -> [PeerId] { ClientPicker.offered(peers, ClientPicker.Request(title: "", kinds: kinds, excluded: excluded), own: own.id).map(\.id) }
        XCTAssertEqual(offered(["contacts", "remote", "bots"]), [person.id, bot.id])
        XCTAssertEqual(offered(["contacts", "remote"], [person.id]), [])
        XCTAssertEqual(ClientPicker.offered(peers, ClientPicker.Request(title: "", kinds: ["contacts"], offersOwn: true), own: own.id).map(\.id), [person.id, own.id])
        XCTAssertEqual(offered(["groups", "remote"]), [group.id, supergroup.id])
        XCTAssertEqual(offered(["channels", "remote"]), [news.id])
        XCTAssertEqual(offered(["contacts", "bots", "groups", "channels"], [group.id, news.id]), [person.id, bot.id, supergroup.id])
    }
}
