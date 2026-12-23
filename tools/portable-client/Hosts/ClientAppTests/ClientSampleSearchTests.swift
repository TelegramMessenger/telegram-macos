@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSampleSearchTests: XCTestCase {
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("client-search-\(UUID().uuidString)")
    private var postbox: Postbox!
    private let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7))

    override func setUpWithError() throws {
        initializeAccountManagement()
        let key = try XCTUnwrap(ValueBoxEncryptionParameters.Key(data: Data(repeating: 1, count: 32))), salt = try XCTUnwrap(ValueBoxEncryptionParameters.Salt(data: Data(repeating: 2, count: 16)))
        let opened = openPostbox(basePath: folder.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: key, salt: salt),
                                 timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        postbox = try XCTUnwrap(wait(opened |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(postbox) = result { return .single(postbox) }
            return .complete()
        }))
        _ = wait(postbox.transaction { ClientSample.fill($0, own: ClientSample.accounts[0]) })
    }

    override func tearDown() {
        postbox = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func wait<T>(_ signal: Signal<T, NoError>) -> T? {
        let arrived = DispatchSemaphore(value: 0)
        var value: T?
        let running = (signal |> take(1)).start(next: {
            value = $0
            arrived.signal()
        })
        _ = arrived.wait(timeout: .now() + 30)
        running.dispose()
        return value
    }

    private func find(_ change: (inout ClientSearchQuery) -> Void) -> [Message] {
        var query = ClientSearchQuery(), page: ClientSearchPage?, turns = 0
        change(&query)
        repeat {
            let next = wait(ClientSample.search(postbox, query, after: page?.next))
            XCTAssertGreaterThan(next?.messages.count ?? 0, page?.messages.count ?? -1)
            page = next
            turns += 1
        } while page?.next != nil && turns < 20
        return page?.messages ?? []
    }

    func testEveryTabHasMatchingResultsNewestFirst() {
        for tab in ClientSearchTab.allCases where tab != .chats {
            let found = find { $0.tab = tab }
            XCTAssertFalse(found.isEmpty, "\(tab)")
            XCTAssertTrue(found.allSatisfy { $0.tags.isSuperset(of: tab.tags!) }, "\(tab)")
            XCTAssertEqual(found.map(\.index), found.map(\.index).sorted(by: >), "\(tab)")
            XCTAssertEqual(find { $0.tab = tab }.map(\.id), found.map(\.id), "\(tab)")
        }
    }

    func testLinksArriveInPages() throws {
        var query = ClientSearchQuery()
        query.tab = .links
        let first = try XCTUnwrap(wait(ClientSample.search(postbox, query, after: nil)))
        XCTAssertEqual(first.messages.count, 40)
        let second = try XCTUnwrap(wait(ClientSample.search(postbox, query, after: first.next)))
        XCTAssertEqual(second.messages.prefix(40).map(\.id), first.messages.map(\.id))
        XCTAssertEqual(second.messages.count, 55)
        XCTAssertEqual(Set(second.messages.map(\.id)).count, 55)
        XCTAssertNil(second.next)
    }

    func testFiltersNarrowTheResults() throws {
        let links = find { $0.tab = .links }
        let limited = find {
            $0.tab = .links
            $0.limit(to: group)
        }
        XCTAssertEqual(limited.map(\.id), links.filter { $0.id.peerId == group }.map(\.id))
        XCTAssertTrue(!limited.isEmpty && limited.count < links.count)
        XCTAssertTrue(find {
            $0.tab = .links
            $0.source = "privateChats"
        }.allSatisfy { $0.id.peerId != group })
    }

    func testATopicFindsOnlyItsOwnMessages() {
        let forum = ClientSample.forum.id, everywhere = find { $0.limit(to: forum) }, topic = find { $0.limit(to: forum, thread: 3) }
        XCTAssertEqual(topic.map(\.id), everywhere.filter { $0.threadId == 3 }.map(\.id))
        XCTAssertTrue(!topic.isEmpty && topic.count < everywhere.count)
    }

    func testTextMatchesCaptionsAndFileNames() {
        XCTAssertEqual(find {
            $0.tab = .files
            $0.text = "Notes"
        }.compactMap { ($0.media.first as? TelegramMediaFile)?.fileName }, ["notes.txt", "notes.txt"])
        XCTAssertEqual(find {
            $0.tab = .files
            $0.text = "no such file"
        }.count, 0)
    }
}
