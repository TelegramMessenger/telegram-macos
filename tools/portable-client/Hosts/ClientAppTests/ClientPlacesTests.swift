@testable import ClientApp
import Postbox
import TelegramCore
import XCTest

final class ClientPlacesTests: XCTestCase {
    private let forum = ClientPlace.forum(ClientSample.forum.id)

    func testAFolderReplacesTheTrailAndBackReturnsStepByStep() {
        var places = ClientPlaces()
        XCTAssertEqual(places.current, .all)
        places.open(.folder(2))
        places.open(.archive)
        places.open(forum)
        XCTAssertEqual(places.folder, 2)
        places.back()
        XCTAssertEqual(places.current, .archive)
        places.back()
        XCTAssertEqual(places.current, .folder(2))
        places.back()
        XCTAssertEqual(places.current, .folder(2))
        places.open(forum)
        places.open(.folder(3))
        XCTAssertEqual(places.current, .folder(3))
        places.back()
        XCTAssertEqual(places.current, .folder(3))
    }

    func testAnOpenPlaceIsNotStackedTwice() {
        var places = ClientPlaces()
        places.open(.archive)
        places.open(forum)
        places.open(.archive)
        XCTAssertEqual(places.current, .archive)
        places.back()
        XCTAssertEqual(places.current, .all)
    }

    func testADeletedFolderLeavesWhatIsOpenAboveIt() {
        var places = ClientPlaces()
        places.open(.folder(2))
        places.open(forum)
        places.leaveFolder()
        XCTAssertEqual(places.current, forum)
        XCTAssertEqual(places.folder, 0)
        places.back()
        XCTAssertEqual(places.current, .all)
    }

    func testEveryPlaceKeepsItsOwnSpot() {
        var places = ClientPlaces()
        places.spot = ClientPlaces.Spot(limit: 120, offset: 310)
        places.open(.folder(2))
        XCTAssertEqual(places.spot, ClientPlaces.Spot())
        places.spot.offset = 40
        places.open(.all)
        XCTAssertEqual(places.spot, ClientPlaces.Spot(limit: 120, offset: 310))
        places.open(.folder(2))
        XCTAssertEqual(places.spot.offset, 40)
    }
}

final class ClientFoldersTests: XCTestCase {
    private func folder(_ id: Int32) -> ChatListFilter {
        .filter(id: id, title: ChatFolderTitle(text: "\(id)", entities: [], enableAnimations: true), emoticon: nil,
                data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: .all, excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }

    func testTheListOfAllChatsLeadsUnlessTheAccountPlacedIt() {
        XCTAssertEqual(ClientFolders.listed([]), [])
        XCTAssertEqual(ClientFolders.listed([.allChats]), [])
        XCTAssertEqual(ClientFolders.listed([folder(2)]), [.allChats, folder(2)])
        XCTAssertEqual(ClientFolders.listed([folder(2), .allChats]), [folder(2), .allChats])
    }

    func testAFolderMovesOntoTheOneItWasDroppedOn() {
        let folders = [folder(2), folder(3), folder(4)]
        XCTAssertEqual(ClientFolders.moved(folders, 2, onto: 4).map(\.id), [0, 3, 4, 2])
        XCTAssertEqual(ClientFolders.moved(folders, 4, onto: 2).map(\.id), [0, 4, 2, 3])
        XCTAssertEqual(ClientFolders.moved(folders, 9, onto: 2).map(\.id), [0, 2, 3, 4])
    }
}

final class ClientTopicsTests: XCTestCase {
    func testRowNamesReadBack() {
        let chat = PeerAndThreadId(peerId: SamplePeers.id(7, Namespaces.Peer.CloudGroup), threadId: nil), topic = PeerAndThreadId(peerId: ClientSample.forum.id, threadId: 5)
        XCTAssertEqual(PeerAndThreadId(row: chat.row), chat)
        XCTAssertEqual(PeerAndThreadId(row: topic.row), topic)
        for name in ["archive", "chat-", "topic-5", "topic-a-b", ""] { XCTAssertNil(PeerAndThreadId(row: name), name) }
    }

    func testTheIconNameCarriesTheTopic() throws {
        let name = "chatlist-topic:1" + ClientTopicIcon.suffix(5, EngineMessageHistoryThread.Info(title: "Bugs: old & new", icon: nil, iconColor: 0xfb6f5f))
        let icon = try XCTUnwrap(ClientTopicIcon(name))
        XCTAssertEqual([icon.title, String(icon.color), String(icon.file)], ["Bugs: old & new", String(0xfb6f5f), "0"])
        XCTAssertTrue(icon.isActive)
        XCTAssertFalse(icon.isGeneral)
        XCTAssertEqual(ClientTopicIcon("chatlist-topic:0" + ClientTopicIcon.suffix(1, EngineMessageHistoryThread.Info(title: "General", icon: 7, iconColor: 0)))?.isGeneral, true)
        XCTAssertNil(ClientTopicIcon("chatlist-topic:1:2"))
        XCTAssertNil(ClientTopicIcon("avatar:Mira"))
    }

    func testOnlyAForumWithAListOfTopicsOpensAsTopics() {
        func group(_ flags: TelegramChannelFlags) -> TelegramChannel { ClientSample.channel(1, "A", .group(TelegramChannelGroupInfo(flags: [])), flags: flags) }
        XCTAssertTrue(ClientTopics.isListed(group(.isForum), nil))
        XCTAssertFalse(ClientTopics.isListed(group([]), nil))
        XCTAssertFalse(ClientTopics.isListed(group([.isForum, .displayForumAsTabs]), nil))
        XCTAssertFalse(ClientTopics.isListed(ClientSample.accounts[0].peer, nil))
    }
}
