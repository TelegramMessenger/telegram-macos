@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSavedPeersTests: XCTestCase {
    func testListAndSearchRevokeRemovedSources() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let own = sample.account.peerId, source = seedSavedSource(sample).source
        let ownId = String(own.toInt64()), sourceId = String(source.toInt64())
        let saved = backend(sample)
        var matches: [String] = []
        let search = saved.search("Large").start(next: { matches = self.ids($0) })
        defer { search.dispose() }

        let visible = try XCTUnwrap(first(saved.list(), where: { self.ids($0).count == 2 }))
        XCTAssertEqual(ids(visible), [sourceId, ownId])
        XCTAssertEqual(visible.fields?["items"]?.asList?.first?.fields?["pinned"]?.isTruthy, true)
        XCTAssertEqual(visible.fields?["items"]?.asList?.last?.fields?["text"]?.asString, "Own note")
        XCTAssertGreaterThan(source.toInt64(), Int64(Int32.max))
        XCTAssertEqual(saved.source(sourceId), source)
        for invalid in ["", "+\(sourceId)", "0\(sourceId)", String(Int64.max), String(Int64.min), "not-a-peer"] {
            XCTAssertNil(saved.source(invalid))
        }
        try sample.settle("поиск источника") { matches == [sourceId] }
        let notes = saved.search(sample.app.strings.localized("Peer.MyNotes"))
        XCTAssertEqual(first(notes).map(ids), [ownId])
        XCTAssertEqual(first(saved.search("alexsample")).map(ids), [ownId])
        let removed = first(sample.account.postbox.transaction { transaction -> Bool in
            transaction.clearHistory(own, threadId: source.toInt64(), minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
            transaction.setPeerPinnedThreads(peerId: own, threadIds: [])
            return true
        })
        XCTAssertEqual(removed, true)
        XCTAssertEqual(first(saved.contains(source), where: { !$0 }), false)
        XCTAssertNil(saved.source(sourceId))
        XCTAssertEqual(matches, [])
        XCTAssertEqual(first(saved.list()).map(ids), [ownId])
    }

    func testProtectedAndSpoilerPreviewsStayEmpty() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let protected = seedSavedSource(sample, text: "Protected text", flags: [.CopyProtected]).source
        let textSpoiler = seedSavedSource(sample, offset: 1, text: "Text spoiler", attributes: [
            TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 5 ..< 12, type: .Spoiler)])
        ]).source
        let mediaSpoiler = seedSavedSource(sample, offset: 2, text: "Media spoiler caption", attributes: [MediaSpoilerMessageAttribute()]).source
        let saved = backend(sample)
        let value = try XCTUnwrap(first(saved.list(), where: { self.ids($0).count == 4 }))
        let rows = try XCTUnwrap(value.fields?["items"]?.asList)
        for peer in [protected, textSpoiler, mediaSpoiler] {
            let row = try XCTUnwrap(rows.first { $0.fields?["id"]?.asString == String(peer.toInt64()) })
            XCTAssertEqual(row.fields?["text"]?.asString, "")
        }
        XCTAssertEqual(rows.first { $0.fields?["isSelf"]?.isTruthy == true }?.fields?["text"]?.asString, "Own note")
    }

    func testLiveHiddenChatSettingsAndFailClosedAccess() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let source = seedSavedSource(sample).source, own = sample.account.peerId
        let sourceId = String(source.toInt64())
        let saved = backend(sample)
        var matches: [String] = []
        let search = saved.search("Large").start(next: { matches = self.ids($0) })
        defer { search.dispose() }
        try sample.settle("список и поиск источников") { saved.source(sourceId) == source && matches == [sourceId] }

        let manager = sample.app.session.manager
        _ = HiddenChatsStorage.updateOccupiedSlots(accountManager: manager, { _ in [0] }).startStandalone()
        try sample.settle("занятый слот скрывает источники") { saved.source(sourceId) == nil && matches.isEmpty }
        XCTAssertEqual(first(saved.list())?.fields?["ready"]?.isTruthy, true)
        XCTAssertEqual(first(saved.list()).map(ids), [])
        _ = HiddenChatsStorage.updateOccupiedSlots(accountManager: manager, { _ in [] }).startStandalone()
        try sample.settle("освобождённый слот возвращает источники") { saved.source(sourceId) == source && matches == [sourceId] }

        _ = HiddenChatsStorage.update(postbox: sample.account.postbox, userId: own) { $0.adding([source]) }.startStandalone()
        try sample.settle("локальные скрытые чаты закрывают доступ") { saved.source(sourceId) == nil && matches.isEmpty }
        XCTAssertEqual(first(saved.list()).map(ids), [])
        XCTAssertEqual(first(saved.contains(source)), false)
        _ = HiddenChatsStorage.update(postbox: sample.account.postbox, userId: own) { $0.removing([source]) }.startStandalone()
        try sample.settle("удаление скрытых чатов возвращает доступ") { saved.source(sourceId) == source && matches == [sourceId] }
    }

    func testSubscriptionsDoNotRetainSavedPeers() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let source = seedSavedSource(sample).source
        var saved: ClientSavedPeers? = backend(sample)
        weak var observer = saved
        let list = try XCTUnwrap(saved?.list()).start()
        let search = try XCTUnwrap(saved?.search("Large")).start()
        let contains = try XCTUnwrap(saved?.contains(source)).start()
        defer { list.dispose(); search.dispose(); contains.dispose() }
        saved = nil
        XCTAssertNil(observer)
    }

    private func ids(_ value: Value) -> [String] {
        value.fields?["items"]?.asList?.compactMap { $0.fields?["id"]?.asString } ?? []
    }

    private func backend(_ sample: SampleApp) -> ClientSavedPeers {
        let account = sample.account
        let labels = ClientLabels(sample.app.strings, events: sample.app.events, account: account.peerId)
        return ClientSavedPeers(account: account, labels: labels, avatars: ClientAvatars(labels, pictures: ClientPictures(account)), manager: sample.app.session.manager)
    }
}

extension XCTestCase {
    func seedSavedSource(_ sample: SampleApp, offset: Int32 = 0, text: String = "Saved from sample", flags: StoreMessageFlags = [],
                         attributes: [MessageAttribute] = []) -> (source: PeerId, message: MessageId, note: MessageId) {
        let own = sample.account.peerId, source = ClientSample.user(9_000_000_001 + Int64(offset), "Large Sample").peer
        let namespace = Namespaces.Message.Cloud
        let message = MessageId(peerId: own, namespace: namespace, id: 501 + offset)
        let note = MessageId(peerId: own, namespace: namespace, id: 504)
        let now = Int32(Date().timeIntervalSince1970)
        let inserted = first(sample.account.postbox.transaction { transaction -> Bool in
            transaction.updatePeersInternal([source]) { $1 }
            if offset == 0 {
                transaction.setPeerThreadCombinedState(peerId: own, state: StoredPeerThreadCombinedState(
                    data: CodableEntry(data: Data()), validIndexBoundary: .init(timestamp: 0, threadId: 1, messageId: 1)))
                transaction.setPeerPinnedThreads(peerId: own, threadIds: [source.id.toInt64()])
            }
            let sourceThread = source.id.toInt64()
            var messages = [StoreMessage(id: message, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                         threadId: sourceThread, timestamp: now - 60, flags: flags,
                                         tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: own, text: text,
                                         attributes: attributes, media: [])]
            if offset == 0 {
                messages.append(StoreMessage(id: note, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                             threadId: own.toInt64(), timestamp: now, flags: [],
                                             tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: own, text: "Own note",
                                             attributes: [], media: []))
            }
            _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
            let threads: [Int64?] = [sourceThread, own.toInt64(), nil]
            for thread in threads {
                transaction.closeHistoryRange(peerId: own, threadId: thread, namespace: namespace, space: .everywhere, range: 1 ... Int32.max - 1)
            }
            return true
        })
        XCTAssertEqual(inserted, true)
        return (source.id, message, note)
    }
}
