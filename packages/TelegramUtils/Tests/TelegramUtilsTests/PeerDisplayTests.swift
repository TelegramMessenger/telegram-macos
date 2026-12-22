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

    func testCompleteAndRawTitlesKeepTheOriginalNameSpacingAndFallbacks() {
        let samples: [(String?, String?, String?, String, String)] = [
            ("Ada", "Lovelace", nil, "Ada Lovelace", "Ada Lovelace"),
            ("", "Lovelace", nil, " Lovelace", " Lovelace"),
            ("Ada", "", nil, "Ada ", "Ada "),
            ("", "", "1555", " ", " "),
            ("", nil, "1555", "", "1555"),
            (nil, "", nil, "", " "),
            (nil, nil, "1555", "", TelegramUtils.L.peer.deletedUser),
        ]
        for (first, last, phone, raw, displayed) in samples {
            let peer: Peer = user(firstName: first, lastName: last, phone: phone)
            XCTAssertEqual(peer.rawDisplayTitle, raw)
            XCTAssertEqual(peer.displayTitle, displayed)
        }
    }

    func testFilterCategoryTitlesAreAvailableOnlyForSingleCategories() {
        XCTAssertEqual(TelegramFilterCategory(category: .contacts).displayTitle, TelegramUtils.L.chatList.filterContacts)
        XCTAssertEqual(TelegramFilterCategory(category: .premiumUsers).displayTitle, TelegramUtils.L.chatList.filterPremiumUsers)
        XCTAssertNil(TelegramFilterCategory(category: [.contacts, .bots]).displayTitle)
        XCTAssertNil(TelegramFilterCategory(category: []).icon)
    }

    func testEveryFilterCategoryHasItsOwnBadgeIcon() {
        let categories: [ChatListFilterPeerCategories] = [
            .contacts, .nonContacts, .groups, .channels, .bots, .excludeRead, .excludeMuted, .excludeArchived,
            .existingChats, .newChats, .premiumUsers, .miniApps,
        ]
        let icons = categories.compactMap { TelegramFilterCategory.badges[$0.rawValue]?.icon }
        XCTAssertEqual(icons.count, categories.count)
        XCTAssertEqual(Set(icons).count, categories.count)
        XCTAssertEqual(icons.first, .themed(.chat_filter_private_chats_avatar, colorIndex: 5))
        XCTAssertEqual(icons.suffix(2), [.premium(.iconPeerPremium), .premium(.iconFilterBots)])
    }

    func testUniquePeersKeepFirstOccurrencesInOrder() {
        let first = user(firstName: "Ada", lastName: nil)
        let second = channel(flags: [])
        XCTAssertEqual(uniquePeers(from: [first, second, first]).map(\.id), [first.id, second.id])
    }

    func testCompactDisplayTitlesSkipMissingPeersWithoutLeavingASeparator() {
        let ada = user(firstName: "Ada", lastName: nil, id: 1)
        let bob = user(firstName: "Bob", lastName: nil, id: 2)
        let missing = user(firstName: "Cy", lastName: nil, id: 3)
        let dict = SimpleDictionary<PeerId, Peer>([ada.id: ada, bob.id: bob])
        XCTAssertEqual(peerCompactDisplayTitles([ada.id, bob.id, missing.id], dict), "Ada, Bob")
        XCTAssertEqual(peerCompactDisplayTitles([ada.id, bob.id, ada.id], dict), "Ada, Bob, Ada")
    }

    private func user(firstName: String?, lastName: String?, botInfo: BotUserInfo? = nil, phone: String? = nil, id: Int64 = 1) -> TelegramUser {
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
                            accessHash: nil, firstName: firstName, lastName: lastName, username: nil, phone: phone,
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
