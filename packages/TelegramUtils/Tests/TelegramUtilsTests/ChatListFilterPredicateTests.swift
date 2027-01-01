import TelegramCore
import TelegramUtils
import XCTest

final class ChatListFilterPredicateTests: XCTestCase {
    func testFolderCategoriesKeepContactClassificationAndCommunityFallback() throws {
        let person = user(bot: false)
        let group = TelegramGroup(id: id(Namespaces.Peer.CloudGroup, 2), title: "Group", photo: [], participantCount: 0, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let community = TelegramCommunity(id: id(Namespaces.Peer.CloudChannel, 3), accessHash: nil, title: "Community", photo: [], creationDate: 0, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        let samples: [(EngineRawPeer, Bool)] = [(person, true), (person, false), (user(bot: true), true), (group, false), (community, false)]
        let cases: [(ChatListFilterPeerCategories, [Bool])] = [
            ([], [false, false, false, false, false]),
            (.contacts, [true, false, false, false, false]),
            (.nonContacts, [false, true, false, false, false]),
            (.bots, [false, false, true, false, false]),
            (.groups, [false, false, false, true, true]),
            (.channels, [false, false, false, false, true]),
        ]
        for (categories, expected) in cases {
            let rule = try predicate(categories)
            XCTAssertEqual(samples.map { rule.include($0.0, false, false, $0.1, nil) }, expected)
        }
        XCTAssertFalse(try predicate(.groups, communities: [community.id: .channels]).include(community, false, false, false, nil))
        XCTAssertTrue(try predicate(.channels, communities: [community.id: .channels]).include(community, false, false, false, nil))
        XCTAssertFalse(try predicate(.channels, communities: [community.id: []]).include(community, false, false, false, nil))
    }

    func testMentionCounterBypassesMuteAndReadFiltersWithoutBypassingCategories() throws {
        let person = user(bot: false)
        for excludeRead in [false, true] {
            for excludeMuted in [false, true] {
                let rule = try predicate(.contacts, excludeRead: excludeRead, excludeMuted: excludeMuted)
                XCTAssertEqual(rule.messageCounterKind, excludeRead || excludeMuted ? .mention : nil)
                for muted in [false, true] {
                    for unread in [false, true] {
                        for mentioned in [nil, false, true] {
                            let expected = mentioned == true || ((!excludeRead || unread) && (!excludeMuted || !muted))
                            XCTAssertEqual(rule.include(person, muted, unread, true, mentioned), expected)
                            XCTAssertFalse(rule.include(person, muted, unread, false, mentioned))
                        }
                    }
                }
            }
        }
    }

    func testAnArchivedChatStaysInTheFolderItWasAddedTo() throws {
        let archive = Namespaces.PeerGroup.archive, person = user(bot: false), bot = user(bot: true)
        func holds(_ peer: EngineRawPeer, _ rule: EngineChatListFilterPredicate) -> Bool {
            rule.includeAdditionalPeerGroupIds.contains(archive) && rule.includes(peer: peer, groupId: archive, isRemovedFromTotalUnreadCount: false,
                                                                                  isUnread: false, isContact: false, messageCounterResult: nil)
        }
        let named = try predicate([], excludeArchived: true, chats: [person.id])
        XCTAssertTrue(holds(person, named))
        XCTAssertFalse(holds(bot, named))
        XCTAssertFalse(holds(bot, try predicate(.bots, excludeArchived: true)))
        XCTAssertFalse(holds(bot, try predicate(.bots, excludeArchived: true, chats: [person.id])))
        XCTAssertTrue(holds(bot, try predicate(.bots)))
    }

    private func predicate(_ categories: ChatListFilterPeerCategories, excludeRead: Bool = false, excludeMuted: Bool = false, excludeArchived: Bool = false, chats: [EnginePeer.Id] = [], communities: [EnginePeer.Id: ChatListFilterPeerCategories] = [:]) throws -> EngineChatListFilterPredicate {
        var includePeers = ChatListFilterIncludePeers()
        for chat in chats { _ = includePeers.addPeer(chat) }
        let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: categories, excludeMuted: excludeMuted, excludeRead: excludeRead, excludeArchived: excludeArchived, includePeers: includePeers, excludePeers: [], color: nil)
        let filter = ChatListFilter.filter(id: 5, title: .init(text: "Folder", entities: [], enableAnimations: false), emoticon: nil, data: data)
        return try XCTUnwrap(chatListFilterPredicate(for: filter, communityCategories: communities))
    }

    private func user(bot: Bool) -> TelegramUser {
        TelegramUser(id: id(Namespaces.Peer.CloudUser, bot ? 4 : 1), accessHash: nil, firstName: "Peer", lastName: nil, username: nil, phone: nil, photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func id(_ namespace: EnginePeer.Id.Namespace, _ value: Int64) -> EnginePeer.Id {
        EnginePeer.Id(namespace: namespace, id: ._internalFromInt64Value(value))
    }
}
