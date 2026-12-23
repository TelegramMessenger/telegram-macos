@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSavedSourcesTests: XCTestCase {
    func testSavedRowsAndSearchOpenTheSourceThread() throws {
        let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
        let target = MessageId(peerId: other, namespace: Namespaces.Message.Cloud, id: 22)
        let reply = ReplyMessageAttribute(messageId: target, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        for compact in [false, true] {
            let sample = try SampleApp(self, opensSettings: false)
            sample.size.width = compact ? 1038 : 1039
            let saved = seedSavedSource(sample, attributes: [reply])
            let root = PeerAndThreadId(peerId: sample.account.peerId, threadId: nil)
            let sourceId = String(saved.source.toInt64())
            XCTAssertGreaterThan(saved.source.toInt64(), Int64(Int32.max))
            sample.app.main?.open(root)
            try sample.settle("исходная история Избранного") { sample.shows("history") }
            let initialArea = try XCTUnwrap(sample.area("history"))
            let (sidebar, peers) = try openSources(sample, sourceId)
            let panel = try XCTUnwrap(sample.area("saved-sidebar"))
            let historyArea = try XCTUnwrap(sample.area("history"))
            XCTAssertEqual(panel.maxX, sample.size.width, accuracy: 1)
            if compact {
                XCTAssertEqual(historyArea, initialArea)
                XCTAssertTrue(historyArea.intersects(panel))
                try searchSource(sample, sidebar, peers, sourceId)
            } else {
                XCTAssertEqual(panel.width, 358, accuracy: 1)
                XCTAssertEqual(historyArea.maxX, panel.minX, accuracy: 1)
            }
            try tap(sample, compact ? "search-\(sourceId)" : sourceId, in: peers)
            try waitForThread(sample, source: saved.source, message: saved.message)
            if compact {
                try sample.settle("панель закрылась после выбора") { !sample.shows("saved-sidebar") }
            } else {
                XCTAssertTrue(sample.app.screens["saved-sidebar"] === sidebar)
                XCTAssertNotNil(area(sample, sourceId, in: peers))
            }
            XCTAssertNil(sample.history?.message(saved.note))
            let history = try XCTUnwrap(sample.history)
            let key = try XCTUnwrap(history.message(saved.message)?.stableId)
            XCTAssertEqual(history.screen.emitted?("drawnRow", [.int(Int(key)), "reply", 0]), true)
            XCTAssertEqual(first(sample.account.postbox.transaction { _ in true }), true)
            sample.draw()
            XCTAssertTrue(sample.history === history)
            XCTAssertEqual(sample.app.window?.value("savedThread"), true)
            XCTAssertFalse(sample.shows("chat-topics"))

            try sample.tap("saved-back")
            try sample.settle("корень Избранного") {
                sample.history?.place == root && sample.shows("saved|forum") && sample.shows("history")
            }
            XCTAssertEqual(sample.app.window?.value("saved"), true)
            XCTAssertFalse(sample.shows("saved-back"))
            XCTAssertEqual(sample.shows("saved-sidebar"), !compact)
        }
    }

    func testRejectedReorderRestoresPinnedRows() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let a = seedSavedSource(sample).source.toInt64()
        let b = seedSavedSource(sample, offset: 1).source.toInt64()
        let own = sample.account.peerId
        var config = AppConfiguration.defaultValue
        config.data = ["freeze_since_date": 1_750_000_000.0]
        let entry = PreferencesEntry(config)
        XCTAssertEqual(first(sample.account.postbox.transaction { transaction -> Bool in
            transaction.setPeerPinnedThreads(peerId: own, threadIds: [a, b])
            transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in entry }
            return true
        }), true)
        sample.app.main?.open(PeerAndThreadId(peerId: own, threadId: nil))
        let (_, peers) = try openSources(sample, String(a))
        let original = [String(own.toInt64()), String(b), String(a)]
        try sample.settle("два закреплённых чата") {
            ids(peers, "data") == original && peers.value("freezeSince") == .int(1_750_000_000)
        }
        XCTAssertTrue(peers.send("reorder", [0, 1]))
        try sample.settle("порядок восстановлен после отказа") {
            sample.app.window?.value("dialog") != .null && ids(peers, "data") == original
        }
    }

    func testSavedRowMenu() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let id = String(seedSavedSource(sample).source.toInt64())
        sample.app.main?.open(PeerAndThreadId(peerId: sample.account.peerId, threadId: nil))
        let (_, peers) = try openSources(sample, id)
        try tap(sample, id, in: peers, button: 1)
        let expected = ["ChatList.Context.Unpin", "ChatList.Context.Delete"].map { sample.app.strings.localized($0) }
        try sample.settle("контекстное меню источника") {
            sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } == expected
        }
    }

    func testSourceRemovalKeepsHistoryAndUpdatesSidebar() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let saved = seedSavedSource(sample)
        let own = sample.account.peerId
        let sourceId = String(saved.source.toInt64())
        let root = PeerAndThreadId(peerId: own, threadId: nil)
        sample.app.main?.open(root)
        let history = try XCTUnwrap(sample.history)
        let (sidebar, peers) = try openSources(sample, sourceId)
        try searchSource(sample, sidebar, peers, sourceId)
        let removed = first(sample.account.postbox.transaction { transaction -> Bool in
            transaction.deleteMessages([saved.message], forEachMedia: nil)
            transaction.setPeerPinnedThreads(peerId: own, threadIds: [])
            return true
        })
        XCTAssertEqual(removed, true)
        try sample.settle("источник удалён из списка и результатов поиска") {
            ids(peers, "data")?.contains(sourceId) == false && ids(peers, "matches") == []
                && area(sample, "search-\(sourceId)", in: peers) == nil
        }
        XCTAssertTrue(sample.history === history)
        XCTAssertTrue(sample.app.screens["saved-sidebar"] === sidebar)
        XCTAssertTrue(sample.shows("history"))
        try sample.tap("saved|forum")
        try sample.settle("панель закрыта кнопкой") { !sample.shows("saved-sidebar") }
        let (_, reopened) = try openSources(sample, String(own.toInt64()))
        XCTAssertNil(area(sample, sourceId, in: reopened))
        XCTAssertTrue(sample.history === history)
    }

    func testMyNotesAndRevokedSourceVisibility() throws {
        let sample = try SampleApp(self, opensSettings: false)
        sample.size.width = 900
        let saved = seedSavedSource(sample)
        let own = sample.account.peerId
        let root = PeerAndThreadId(peerId: own, threadId: nil)
        let ownId = String(own.toInt64())
        let sourceId = String(saved.source.toInt64())
        sample.app.main?.open(root)

        let (_, notes) = try openSources(sample, ownId)
        try tap(sample, ownId, in: notes)
        try waitForThread(sample, source: own, message: saved.note)
        let title = sample.app.strings.localized("Peer.MyNotes")
        try sample.settle("заголовок Моих заметок") { sample.texts("chat-info").contains(title) }
        XCTAssertNil(sample.history?.message(saved.message))
        for id in ["composer", "chat-mute", "chat-menu"] {
            XCTAssertFalse(sample.shows(id), id)
        }

        try sample.tap("saved-back")
        let (_, peers) = try openSources(sample, sourceId)
        try tap(sample, sourceId, in: peers)
        try waitForThread(sample, source: saved.source, message: saved.message)
        _ = HiddenChatsStorage.updateOccupiedSlots(accountManager: sample.app.session.manager, { _ in [0] }).startStandalone()
        try sample.settle("корень Избранного после отзыва видимости") {
            sample.history?.place == root && sample.shows("history") && !sample.shows("saved-back") && !sample.shows("saved-sidebar")
        }
        XCTAssertEqual(sample.app.window?.value("saved"), true)
    }

    private func openSources(_ sample: SampleApp, _ sourceId: String) throws -> (sidebar: Screen, peers: Screen) {
        let history = try XCTUnwrap(sample.history)
        try sample.tap("saved|forum")
        let sidebar = try XCTUnwrap(sample.app.screens["saved-sidebar"])
        let peers = try XCTUnwrap(sidebar.embedded?("forum:rows"))
        XCTAssertTrue(sidebar.embedded?("forum:search") === peers)
        try sample.settle("список источников Избранного") { area(sample, sourceId, in: peers) != nil }
        XCTAssertEqual(peers.value("search").fields?["query"]?.asString, "")
        XCTAssertEqual(ids(peers, "data")?.contains(sourceId), true)
        XCTAssertEqual(sample.app.window?.value("saved"), true)
        XCTAssertNil(sample.page)
        XCTAssertTrue(sample.history === history)
        XCTAssertTrue(sample.shows("history"))
        return (sidebar, peers)
    }

    private func searchSource(_ sample: SampleApp, _ sidebar: Screen, _ peers: Screen, _ sourceId: String) throws {
        let query = "large"
        try tap(sample, "search", in: sidebar)
        sample.type(query)
        try sample.settle("результат поиска по имени источника") {
            peers.value("search").fields?["query"]?.asString == query && peers.value("matches").fields?["query"]?.asString == query
                && ids(peers, "matches") == [sourceId] && area(sample, "search-\(sourceId)", in: peers) != nil
        }
        XCTAssertEqual(sample.app.window?.value("search").asString, "")
    }

    private func area(_ sample: SampleApp, _ id: String, in screen: Screen) -> CGRect? {
        sample.app.window?.accessNodes().first { $0.screen === screen && $0.element.style.id == id }?.frame
    }

    private func tap(_ sample: SampleApp, _ id: String, in screen: Screen, button: UInt32 = 0) throws {
        let frame = try XCTUnwrap(area(sample, id, in: screen), id)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        sample.app.window?.down(center, button: button, clicks: 1, modifiers: 0)
        sample.app.window?.up(center, button: button, clicks: 1, modifiers: 0)
        sample.draw()
    }

    private func ids(_ screen: Screen, _ field: String) -> [String]? {
        screen.value(field).fields?["items"]?.asList?.compactMap { $0.fields?["id"]?.asString }
    }

    private func waitForThread(_ sample: SampleApp, source: PeerId, message: MessageId) throws {
        let thread = PeerAndThreadId(peerId: sample.account.peerId, threadId: source.toInt64())
        try sample.settle("переписка источника") {
            sample.page == nil && sample.history?.place == thread && sample.shows("saved-back") && sample.shows("history")
                && sample.history?.message(message) != nil
        }
    }
}
