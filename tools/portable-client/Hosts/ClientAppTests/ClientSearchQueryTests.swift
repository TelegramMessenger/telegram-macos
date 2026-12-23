@testable import ClientApp
import Foundation
import Postbox
import TelegramCore
import XCTest

final class ClientSearchQueryTests: XCTestCase {
    private let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7))
    private let person = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
    private func general(_ tags: MessageTags?, _ scope: TelegramSearchPeersScope = .everywhere) -> SearchMessagesLocation {
        .general(scope: scope, groupId: nil, tags: tags, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
    }

    func testEveryTabAsksForItsOwnTag() {
        let expected: [(ClientSearchTab, MessageTags?)] = [(.chats, nil), (.photos, .photo), (.videos, .video), (.links, .webPage), (.music, .music), (.voice, .voiceOrInstantVideo), (.gifs, .gif), (.files, .file)]
        XCTAssertEqual(expected.map(\.0), ClientSearchTab.allCases)
        for (tab, tags) in expected {
            var query = ClientSearchQuery()
            query.tab = tab
            XCTAssertEqual(query.location, general(tags), "\(tab)")
            query.limit(to: group)
            XCTAssertEqual(query.location, .peer(peerId: group, fromId: nil, tags: tags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), "\(tab)")
        }
    }

    func testSourceIsTheScopeUntilAChatIsChosen() {
        var query = ClientSearchQuery()
        for (source, scope) in [("allChats", .everywhere), ("privateChats", .privateChats), ("groupChats", .groups), ("channels", .channels)] as [(String, TelegramSearchPeersScope)] {
            query.source = source
            XCTAssertEqual(query.location, general(nil, scope))
        }
        query.limit(to: group)
        XCTAssertEqual(query.location, .peer(peerId: group, fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil))
    }

    func testOnlyAPlainTextQueryFindsChatsAndOnlyAnEmptyOneShowsRecents() {
        var query = ClientSearchQuery()
        XCTAssertFalse(query.isActive)
        query.text = "mira"
        XCTAssertTrue(query.isActive && query.findsPeers)
        query.tab = .files
        XCTAssertTrue(query.isActive && !query.findsPeers)
        query = ClientSearchQuery()
        query.limit(to: person)
        XCTAssertTrue(query.isActive && !query.findsPeers)
    }

    func testRetypingIsTheOnlyChangeThatKeepsRows() {
        var old = ClientSearchQuery(), new = old
        new.text = "a"
        XCTAssertTrue(new.isRetyped(from: old))
        old = new
        new.tab = .music
        XCTAssertFalse(new.isRetyped(from: old))
        new = old
        new.source = "channels"
        XCTAssertFalse(new.isRetyped(from: old))
        new = old
        new.limit(to: group)
        XCTAssertFalse(new.isRetyped(from: old))
    }
}
