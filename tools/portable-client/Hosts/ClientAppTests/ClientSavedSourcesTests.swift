@testable import ClientApp
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSavedSourcesTests: XCTestCase {
    func testSavedRowsAndSearchOpenTheSourceThread() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
        let target = MessageId(peerId: other, namespace: Namespaces.Message.Cloud, id: 22)
        let reply = ReplyMessageAttribute(messageId: target, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let saved = seedSavedSource(sample, attributes: [reply])
        let own = sample.account.peerId
        let root = PeerAndThreadId(peerId: own, threadId: nil)
        let sourceId = String(saved.source.toInt64())
        XCTAssertGreaterThan(saved.source.toInt64(), Int64(Int32.max))

        sample.app.main?.open(root)
        for searching in [false, true] {
            let page = try openSources(sample, sourceId)
            XCTAssertEqual(sample.history?.place, root)
            if searching {
                try searchSource(sample, page, sourceId)
            }
            try sample.tap(searching ? "search-\(sourceId)" : "saved-\(sourceId)")
            try waitForThread(sample, source: saved.source, message: saved.message)
            XCTAssertNil(sample.history?.message(saved.note))
            let history = try XCTUnwrap(sample.history)
            let key = try XCTUnwrap(history.message(saved.message)?.stableId)
            XCTAssertEqual(history.screen.emitted?("drawnRow", [.int(Int(key)), "reply", 0]), true)
            XCTAssertEqual(first(sample.account.postbox.transaction { _ in true }), true)
            sample.draw()
            XCTAssertTrue(sample.history === history)
            let chat = sample.app.window?.value("chat").fields
            XCTAssertEqual(chat?["savedThread"], true)
            XCTAssertEqual(chat?["forum"], "")

            try sample.tap("saved-back")
            try sample.settle("корень Избранного") {
                sample.page == nil && sample.history?.place == root && sample.shows("saved-chats")
            }
            XCTAssertEqual(sample.app.window?.value("chat").fields?["saved"], true)
            XCTAssertFalse(sample.shows("saved-back"))
        }
    }

    func testMissingSourcesCannotBeOpenedFromThePage() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let saved = seedSavedSource(sample)
        let own = sample.account.peerId
        let sourceId = String(saved.source.toInt64())
        let root = PeerAndThreadId(peerId: own, threadId: nil)
        sample.app.main?.open(root)
        let page = try openSources(sample, sourceId)
        let emit = try XCTUnwrap(page.emitted)

        _ = emit("open", [.string(String(saved.source.toInt64() + 1))])
        sample.draw()
        XCTAssertTrue(sample.page === page)
        XCTAssertEqual(sample.history?.place, root)

        try searchSource(sample, page, sourceId)
        let removed = first(sample.account.postbox.transaction { transaction -> Bool in
            transaction.deleteMessages([saved.message], forEachMedia: nil)
            transaction.setPeerPinnedThreads(peerId: own, threadIds: [])
            return true
        })
        XCTAssertEqual(removed, true)
        try sample.settle("источник удалён из списка и результатов поиска") {
            ids(page, "data")?.contains(sourceId) == false && ids(page, "matches") == []
                && !sample.shows("search-\(sourceId)")
        }

        _ = emit("open", [.string(sourceId)])
        sample.draw()
        XCTAssertTrue(sample.page === page)
        XCTAssertEqual(sample.history?.place, root)
    }

    func testMyNotesAndRevokedSourceVisibility() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let saved = seedSavedSource(sample)
        let own = sample.account.peerId
        let root = PeerAndThreadId(peerId: own, threadId: nil)
        let ownId = String(own.toInt64())
        let sourceId = String(saved.source.toInt64())
        sample.app.main?.open(root)

        _ = try openSources(sample, ownId)
        try sample.tap("saved-\(ownId)")
        try waitForThread(sample, source: own, message: saved.note)
        let title = sample.app.strings.localized("Peer.MyNotes")
        try sample.settle("заголовок Моих заметок") { sample.texts("chat-info").contains(title) }
        XCTAssertNil(sample.history?.message(saved.message))
        for id in ["composer", "chat-mute", "chat-menu"] {
            XCTAssertFalse(sample.shows(id), id)
        }

        try sample.tap("saved-back")
        _ = try openSources(sample, sourceId)
        try sample.tap("saved-\(sourceId)")
        try waitForThread(sample, source: saved.source, message: saved.message)
        _ = HiddenChatsStorage.updateOccupiedSlots(accountManager: sample.app.session.manager, { _ in [0] }).startStandalone()
        try sample.settle("корень Избранного после отзыва видимости") {
            sample.page == nil && sample.history?.place == root && sample.shows("history") && !sample.shows("saved-back")
        }
        XCTAssertEqual(sample.app.window?.value("chat").fields?["saved"], true)
    }

    private func openSources(_ sample: SampleApp, _ sourceId: String) throws -> Screen {
        try sample.tap("saved-chats")
        try sample.settle("список источников Избранного") {
            sample.shows("saved-search") && sample.shows("saved-\(sourceId)")
        }
        let page = try XCTUnwrap(sample.page)
        XCTAssertEqual(page.value("query").asString, "")
        XCTAssertEqual(ids(page, "data")?.contains(sourceId), true)
        XCTAssertEqual(sample.app.window?.value("chat").fields?["saved"], true)
        return page
    }

    private func searchSource(_ sample: SampleApp, _ page: Screen, _ sourceId: String) throws {
        let query = "large"
        try sample.tap("saved-search")
        sample.type(query)
        try sample.settle("результат поиска по имени источника") {
            page.value("query").asString == query && page.value("matches").fields?["query"]?.asString == query
                && ids(page, "matches") == [sourceId] && sample.shows("search-\(sourceId)")
        }
    }

    private func ids(_ page: Screen, _ field: String) -> [String]? {
        page.value(field).fields?["items"]?.asList?.compactMap { $0.fields?["id"]?.asString }
    }

    private func waitForThread(_ sample: SampleApp, source: PeerId, message: MessageId) throws {
        let thread = PeerAndThreadId(peerId: sample.account.peerId, threadId: source.toInt64())
        try sample.settle("переписка источника") {
            sample.page == nil && sample.history?.place == thread && sample.shows("saved-back")
                && sample.history?.message(message) != nil
        }
    }
}
