import Postbox
import TelegramCore
import XCTest
@testable import TelegramUtils

final class PeerDisplayTests: XCTestCase {
    func testDisplayLettersUseTheFirstGraphemeOfEachAvailableName() {
        XCTAssertEqual(peerDisplayLetters(user(firstName: "ßeta", lastName: "👩🏽‍🚀Name")), ["SS", "👩🏽‍🚀"])
        XCTAssertEqual(peerDisplayLetters(user(firstName: "Alice", lastName: "")), ["A"])
        XCTAssertEqual(peerDisplayLetters(user(firstName: nil, lastName: "Example")), ["E"])
    }

    func testNamelessUsersUseTheLocalizedDeletedUserInitial() {
        let name = TelegramUtils.L.peer.deletedUser
        let expected = name.isEmpty ? [] : [name.prefix(1).uppercased()]
        XCTAssertEqual(peerDisplayLetters(user(firstName: nil, lastName: nil)), expected)
        XCTAssertEqual(peerDisplayLetters(user(firstName: "", lastName: "")), expected)
    }

    func testChannelDisplayLettersUseTheTitle() {
        XCTAssertEqual(peerDisplayLetters(channel(title: "équipe", flags: [])), ["É"])
        XCTAssertEqual(peerDisplayLetters(channel(title: "", flags: [])), [])
    }

    func testOnlyAChannelWithTheForumFlagIsAChannelForum() {
        XCTAssertTrue(peerIsChannelForum(channel(flags: [.isForum])))
        XCTAssertFalse(peerIsChannelForum(channel(flags: [.isMonoforum])))
        XCTAssertFalse(peerIsChannelForum(user(firstName: "Bot", lastName: nil, botInfo: BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil))))
    }

    private func user(firstName: String?, lastName: String?, botInfo: BotUserInfo? = nil) -> TelegramUser {
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)),
                            accessHash: nil, firstName: firstName, lastName: lastName, username: nil, phone: nil,
                            photo: [], botInfo: botInfo, restrictionInfo: nil, flags: [], emojiStatus: nil,
                            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func channel(title: String = "Channel", flags: TelegramChannelFlags) -> TelegramChannel {
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1)),
                               accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0,
                               participationStatus: .member, info: .group(.init(flags: [])), flags: flags,
                               restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
                               usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                               profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                               approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                               sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
}
