@_spi(Testing) import AccountTestSupport
@testable import AppWiring
import Foundation
import HiddenChats
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest

final class SpotlightContextTests: WiringTestCase {
    private final class Index: PlatformSearchIndex {
        var onRequest: ((PlatformSearchRequest) -> Void)?
        private let lock = NSLock()
        private var kept: [String: PlatformSearchEntry] = [:], seen: Set<String> = []

        func update(_ entries: [PlatformSearchEntry]) {
            lock.withLock {
                for entry in entries {
                    kept[entry.id] = entry
                    seen.insert(entry.title)
                }
            }
        }

        func remove(ids: [String]) { lock.withLock { ids.forEach { kept[$0] = nil } } }
        var titles: [String] { lock.withLock { kept.values.map(\.title).sorted() } }
        var everShown: Set<String> { lock.withLock { seen } }
        var ids: [String] { lock.withLock { kept.keys.sorted() } }
    }

    private var root: String!
    private let index = Index()
    private var manager: AccountManager<TelegramAccountManagerTypes>!
    private var accounts: [Account] = []

    override func setUpWithError() throws {
        root = try folder().path
        manager = OfflineAccount.manager(at: root, folder: "accounts-metadata")
        HiddenChatsStorage.accountManager = manager
    }

    override func tearDownWithError() throws {
        accounts.forEach { HiddenChatsContext.remove(accountId: $0.id) }
        HiddenChatsStorage.accountManager = nil
        (accounts, manager) = ([], nil)
    }

    private func user(_ id: Int64, _ name: String) -> TelegramUser {
        wiringUser(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), name)
    }

    private func finish(_ signal: Signal<Never, NoError>) {
        let ready = expectation(description: "end")
        let disposable = (signal |> deliverOnMainQueue).start(completed: { ready.fulfill() })
        wait(for: [ready], timeout: 30)
        disposable.dispose()
    }

    private func open(_ own: Int64, _ name: String, recent: [TelegramUser]) throws -> Account {
        let me = user(own, name)
        let account = try OfflineAccount.open(at: root, manager: manager, ownId: me.id) { $0.updatePeersInternal([me] + recent, update: { $1 }) }.account
        accounts.append(account)
        for peer in recent { finish(TelegramEngine(account: account).peers.addRecentlySearchedPeer(peerId: peer.id) |> ignoreValues) }
        return account
    }

    private func hide(_ peers: [TelegramUser], in account: Account) {
        finish(HiddenChatsStorage.update(engine: TelegramEngine(account: account), userId: account.peerId) { _ in HiddenChatsSettings(peerIds: peers.map(\.id)) })
    }

    private func waitForTitles(_ expected: [String], line: UInt = #line) {
        waitUntil("The expected chats are indexed", timeout: 20, line: line) { index.titles == expected }
    }

    func testTheRecentChatsOfEveryAccountAreFoundUntilItLogsOut() throws {
        let first = try open(1, "Ann", recent: [user(11, "Bob"), user(12, "Carl")]), second = try open(2, "Dora", recent: [user(11, "Bob")])
        let spotlights = SpotlightAccounts(index: index)
        spotlights.show([first, second], thumbnail: nil)
        waitForTitles(["Bob → Ann", "Bob → Dora", "Carl → Ann"])
        let found = index.ids.compactMap(parseSpotlightIdentifier)
        XCTAssertEqual(Set(found), [SpotlightIdentifier(recordId: first.id, peerId: user(11, "").id), SpotlightIdentifier(recordId: first.id, peerId: user(12, "").id),
                                    SpotlightIdentifier(recordId: second.id, peerId: user(11, "").id)])
        finish(first.postbox.transaction { $0.updatePeersInternal([self.user(1, "Anna")], update: { $1 }) } |> ignoreValues)
        waitForTitles(["Bob → Anna", "Bob → Dora", "Carl → Anna"])
        spotlights.show([second], thumbnail: nil)
        waitForTitles(["Bob → Dora"])
        spotlights.show([], thumbnail: nil)
        waitForTitles([])
    }

    func testAHiddenChatIsNeverShownAndGoesAwayWhenItIsHidden() throws {
        let bob = user(11, "Bob"), carl = user(12, "Carl"), eve = user(13, "Eve")
        let account = try open(1, "Ann", recent: [bob, carl, eve])
        hide([eve], in: account)
        let spotlights = SpotlightAccounts(index: index)
        spotlights.show([account], thumbnail: nil)
        waitForTitles(["Bob → Ann", "Carl → Ann"])
        hide([eve, carl], in: account)
        waitForTitles(["Bob → Ann"])
        XCTAssertFalse(index.everShown.contains("Eve → Ann"))
        hide([eve], in: account)
        waitForTitles(["Bob → Ann", "Carl → Ann"])
        XCTAssertFalse(index.everShown.contains("Eve → Ann"))
        withExtendedLifetime(spotlights) {}
    }

    func testNothingIsFoundWhileTheAppIsLocked() throws {
        let account = try open(1, "Ann", recent: [user(11, "Bob")])
        var isLocked = true
        let spotlights = SpotlightAccounts(index: index, isLocked: { isLocked })
        spotlights.show([account], thumbnail: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(index.everShown, [])
        for titles in [["Bob → Ann"], [], ["Bob → Ann"]] {
            isLocked = titles.isEmpty
            spotlights.update()
            waitForTitles(titles)
        }
    }

    func testTheEntriesGoWithTheirOwner() throws {
        let account = try open(1, "Ann", recent: [user(11, "Bob")])
        var spotlights: SpotlightAccounts? = SpotlightAccounts(index: index)
        spotlights?.show([account], thumbnail: nil)
        waitForTitles(["Bob → Ann"])
        spotlights = nil
        waitForTitles([])
    }

    func testOnlyAnIdentifierOfOursIsRead() {
        let identifier = SpotlightIdentifier(recordId: AccountRecordId(rawValue: -5), peerId: user(7, "").id)
        XCTAssertEqual(parseSpotlightIdentifier(identifier.stringValue), identifier)
        for text in ["", "accountId=1", "source=peerId:1", "accountId=x&source=peerId:1", "accountId=1&source=peerId:x", "accountId=1&source=chat:1", "accountId=1&source=peerId:1:2"] {
            XCTAssertNil(parseSpotlightIdentifier(text), text)
        }
    }
}
