import XCTest
import TelegramCore
import TelegramUtils
@testable import ChatListUI

func folderPeer(_ id: Int64 = 100, namespace: EnginePeer.Id.Namespace = Namespaces.Peer.CloudUser, name: String = "Peer") -> TelegramUser {
    TelegramUser(id: EnginePeer.Id(namespace: namespace, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

func folderState(groupId: EnginePeerGroupId? = .root, muted: Bool = false, unread: Bool = false, contact: Bool = false, mention: Bool = false) -> SearchPeerFolderState {
    SearchPeerFolderState(groupId: groupId, isMuted: muted, isUnread: unread, isContact: contact, hasUnreadMention: mention, communityCategories: [:])
}

func folder(_ id: Int32 = 12, title: String = "Work", categories: ChatListFilterPeerCategories = [], included: [EnginePeer.Id] = [], excluded: [EnginePeer.Id] = [], pinned: [EnginePeer.Id] = [], excludeMuted: Bool = false, excludeRead: Bool = false, excludeArchived: Bool = false, shared: Bool = false, hasSharedLinks: Bool = false) -> ChatListFilter {
    var peers = ChatListFilterIncludePeers()
    peers.setPeers(included)
    for id in pinned { _ = peers.addPinnedPeer(id) }
    return .filter(id: id, title: ChatFolderTitle(text: title, entities: [], enableAnimations: false), emoticon: nil,
                   data: ChatListFilterData(isShared: shared, hasSharedLinks: hasSharedLinks, categories: categories, excludeMuted: excludeMuted, excludeRead: excludeRead, excludeArchived: excludeArchived, includePeers: peers, excludePeers: excluded, color: nil))
}

final class SearchPeerContextMenuTests: ChatListTestCase {
    override func setUp() {
        super.setUp()
        applyMacEnglishStrings()
    }

    func testNotificationIdentityAndSponsoredClickCounting() {
        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(10))
        let messagesId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(11))
        let messages = TelegramChannel(id: messagesId, accessHash: nil, title: "Messages", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isMonoforum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: channelId)
        XCTAssertEqual(searchPeerNotificationPeerId(EnginePeer(messages)), messagesId)
        let secret = TelegramSecretChat(id: EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(20)), creationDate: 0, regularPeerId: folderPeer(21).id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        XCTAssertEqual(searchPeerNotificationPeerId(EnginePeer(secret)), folderPeer(21).id)

        let peer = folderPeer(42)
        let first = AdPeer(opaqueId: Data([1, 2]), peer: .user(peer), subscribers: nil, sponsorInfo: nil, additionalInfo: nil)
        let second = AdPeer(opaqueId: Data([6, 7]), peer: .user(peer), subscribers: nil, sponsorInfo: nil, additionalInfo: nil)
        var log: [String] = []
        let actions = [first, second].map { ad in
            searchPeerOpenProfileAction(adPeer: ad, markAdAction: { id, media, full in
                XCTAssertFalse(media || full); log.append("ad:\(id.first ?? 0)")
            }, openProfile: { log.append("open") })
        }
        let ordinary = searchPeerOpenProfileAction(adPeer: nil, markAdAction: { _, _, _ in XCTFail() }, openProfile: { log.append("ordinary") })
        XCTAssertTrue(log.isEmpty)
        actions[1](); actions[0](); ordinary()
        XCTAssertEqual(log, ["ad:6", "open", "ad:1", "open", "ordinary"])
    }

    func testFolderMembershipRulesLimitsAndPinGroup() throws {
        let peer = folderPeer(), other1 = folderPeer(101).id, other2 = folderPeer(102).id
        XCTAssertEqual(searchPeerFolderUpdate(folder(included: [other1, other2]), peer: EnginePeer(peer), state: folderState(), limit: 2), .includeLimitReached)
        if case let .updated(data) = searchPeerFolderUpdate(folder(included: [other1, other2]), peer: EnginePeer(peer), state: folderState(), limit: 3) {
            XCTAssertEqual(Set(data.includePeers.peers), [other1, other2, peer.id])
        } else { XCTFail() }
        if case let .updated(data) = searchPeerFolderUpdate(folder(included: [peer.id, other1]), peer: EnginePeer(peer), state: folderState(), limit: 2) {
            XCTAssertEqual(data.includePeers.peers, [other1]); XCTAssertTrue(data.excludePeers.isEmpty)
        } else { XCTFail() }

        let contacts = folder(categories: [.contacts]), contactState = folderState(contact: true)
        XCTAssertTrue(searchPeerFolderContains(contacts, peer: EnginePeer(peer), state: contactState)); XCTAssertFalse(searchPeerFolderContains(contacts, peer: EnginePeer(peer), state: folderState()))
        if case let .updated(data) = searchPeerFolderUpdate(contacts, peer: EnginePeer(peer), state: contactState, limit: 2) {
            XCTAssertTrue(data.includePeers.peers.isEmpty); XCTAssertEqual(data.excludePeers, [peer.id])
            XCTAssertFalse(searchPeerFolderContains(contacts.withUpdatedData(data), peer: EnginePeer(peer), state: contactState))
        } else { XCTFail() }

        let excludedFull = folder(categories: [.contacts], included: [other1, other2], excluded: [peer.id])
        if case let .updated(data) = searchPeerFolderUpdate(excludedFull, peer: EnginePeer(peer), state: contactState, limit: 2) {
            XCTAssertEqual(data.includePeers.peers, [other1, other2]); XCTAssertTrue(data.excludePeers.isEmpty)
        } else { XCTFail() }

        let excludeLimited = folder(categories: [.contacts], included: [peer.id], excluded: [other1, other2])
        XCTAssertEqual(searchPeerFolderUpdate(excludeLimited, peer: EnginePeer(peer), state: contactState, limit: 2), .excludeLimitReached)

        if case let .updated(data) = searchPeerFolderUpdate(folder(categories: [.nonContacts], included: [peer.id]), peer: EnginePeer(peer), state: folderState(), limit: 2) {
            XCTAssertEqual(data.excludePeers, [peer.id]); XCTAssertFalse(data.includePeers.peers.contains(peer.id))
        } else { XCTFail() }
        if case let .updated(data) = searchPeerFolderUpdate(folder(pinned: [peer.id]), peer: EnginePeer(peer), state: folderState(), limit: 1) {
            XCTAssertTrue(data.includePeers.peers.isEmpty && data.includePeers.pinnedPeers.isEmpty)
        } else { XCTFail() }
        if case let .updated(data) = searchPeerFolderUpdate(folder(included: [peer.id, other1], shared: true), peer: EnginePeer(peer), state: folderState(), limit: 2) {
            XCTAssertEqual(data.includePeers.peers, [other1]); XCTAssertTrue(data.excludePeers.isEmpty)
        } else { XCTFail() }

        let ruleCases: [(ChatListFilter, SearchPeerFolderState, Bool)] = [
            (folder(categories: [.nonContacts], excludeMuted: true), folderState(muted: true), false), (folder(categories: [.nonContacts], excludeMuted: true), folderState(muted: true, mention: true), true),
            (folder(categories: [.nonContacts], excludeRead: true), folderState(), false), (folder(categories: [.nonContacts], excludeRead: true), folderState(unread: true), true),
            (folder(categories: [.nonContacts], excludeRead: true), folderState(mention: true), true), (folder(categories: [.nonContacts], excludeArchived: true), folderState(groupId: Namespaces.PeerGroup.archive), false),
            (folder(categories: [.nonContacts]), folderState(groupId: Namespaces.PeerGroup.archive), true), (folder(included: [peer.id], excludeMuted: true, excludeRead: true, excludeArchived: true), folderState(groupId: Namespaces.PeerGroup.archive, muted: true), true),
            (folder(categories: [.nonContacts], included: [peer.id], excluded: [peer.id]), folderState(), false), (folder(categories: [.nonContacts]), folderState(groupId: nil), false),
            (folder(included: [peer.id]), folderState(groupId: nil), true), (.allChats, folderState(), false),
        ]
        for (f, s, expected) in ruleCases { XCTAssertEqual(searchPeerFolderContains(f, peer: EnginePeer(peer), state: s), expected) }
        if case let .updated(data) = searchPeerFolderUpdate(folder(categories: [.nonContacts]), peer: EnginePeer(peer), state: folderState(groupId: nil), limit: 2) {
            XCTAssertEqual(data.includePeers.peers, [peer.id])
        } else { XCTFail() }
        XCTAssertEqual(searchPeerFolderUpdate(.allChats, peer: EnginePeer(peer), state: folderState(), limit: 2), .unchanged)
        XCTAssertEqual(folderState(groupId: Namespaces.PeerGroup.archive).pinGroupId, Namespaces.PeerGroup.archive); XCTAssertEqual(folderState().pinGroupId, .root); XCTAssertEqual(folderState(groupId: nil).pinGroupId, .root)
    }

    func testRemoveFromFolderAsksTheLimitOnlyForAnExclusionAndKeepsAChatInTheFolder() {
        let peer = folderPeer(), others = [folderPeer(101).id, folderPeer(102).id]
        func removing(_ folder: ChatListFilter, _ state: SearchPeerFolderState) -> SearchPeerFolderUpdate {
            searchPeerFolderClickUpdate(folder, peer: EnginePeer(peer), state: state.listed, isIncluded: true, limit: 2)
        }
        for (name, folder, state, excluded) in [
            ("added by hand, full exclude list", folder(categories: [.groups], included: [peer.id], excluded: others), folderState(), others),
            ("pinned, full exclude list", folder(categories: [.groups], excluded: others, pinned: [peer.id]), folderState(), others),
            ("shared", folder(included: [peer.id, others[0]], shared: true), folderState(), []),
            ("by its type", folder(categories: [.nonContacts]), folderState(), [peer.id]),
            ("read since the folder was opened", folder(categories: [.nonContacts], excludeRead: true), folderState(), [peer.id]),
            ("muted, added by hand", folder(categories: [.nonContacts], included: [peer.id], excludeMuted: true), folderState(muted: true), [peer.id]),
            ("archived, added by hand", folder(categories: [.nonContacts], included: [peer.id], excludeArchived: true), folderState(groupId: Namespaces.PeerGroup.archive), [peer.id]),
        ] {
            guard case let .updated(data) = removing(folder, state) else { XCTFail(name); continue }
            XCTAssertFalse(data.includePeers.peers.contains(peer.id) || data.includePeers.pinnedPeers.contains(peer.id), name)
            XCTAssertEqual(data.excludePeers, excluded, name)
        }
        XCTAssertEqual(removing(folder(categories: [.nonContacts], excluded: others), folderState()), .excludeLimitReached)
        XCTAssertEqual(removing(folder(included: [peer.id]), folderState()), .folderWouldBeEmpty)
        XCTAssertEqual(removing(folder(included: [peer.id], shared: true), folderState()), .folderWouldBeEmpty)
        XCTAssertEqual(removing(folder(included: others), folderState()), .unchanged)
    }

    func testPopularItemEquality() {
        let left = EnginePeer(folderPeer(1)), right = EnginePeer(folderPeer(2)), badge = UnreadSearchBadge.unmuted(2)
        XCTAssertEqual(PopularItemType.savedMessages(left), .savedMessages(right)); XCTAssertEqual(PopularItemType.articles(3), .articles(3)); XCTAssertNotEqual(PopularItemType.articles(3), .articles(4))
        XCTAssertEqual(PopularItemType.peer(left, badge, true), .peer(left, badge, true)); XCTAssertNotEqual(PopularItemType.peer(left, badge, true), .peer(right, badge, true))
        XCTAssertNotEqual(PopularItemType.peer(left, badge, true), .peer(left, .muted(2), true)); XCTAssertNotEqual(PopularItemType.peer(left, badge, true), .peer(left, badge, false)); XCTAssertNotEqual(PopularItemType.peer(left, badge, true), .peer(left, nil, true)); XCTAssertNotEqual(PopularItemType.peer(left, .none, true), .peer(left, badge, true))
        XCTAssertNotEqual(PopularItemType.savedMessages(left), .articles(0)); XCTAssertNotEqual(PopularItemType.articles(0), .peer(left, nil, false)); XCTAssertNotEqual(PopularItemType.peer(left, nil, false), .savedMessages(left))
    }
}
