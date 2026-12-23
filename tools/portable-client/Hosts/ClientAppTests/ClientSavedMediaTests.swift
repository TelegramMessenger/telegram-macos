@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientSavedMediaTests: XCTestCase {
    private let kinds = ["media", "files", "links", "music", "voice"]

    func testSavedHeaderShowsAllMediaAndAFileRowRevealsItsMessage() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let ids = try seed(sample, withMedia: true, includingRestrictedFile: true)
        guard ids.count == kinds.count + 1, let restricted = ids.last else { return XCTFail("Не хватает тестовых вложений") }
        let restrictedKey = ClientSharedRow.key(restricted)
        let page = try openSaved(sample)
        try sample.settle("вкладки избранного") { self.tabs(page) == self.kinds && page.value("loadingMedia") == false }
        XCTAssertEqual(page.value("tab"), "media")
        for (index, kind) in kinds.enumerated() {
            XCTAssertTrue(page.send("select", [.int(index)]))
            let key = ClientSharedRow.key(ids[index])
            let expected = kind == "files" ? [restrictedKey, key] : [key]
            try sample.settle("вкладка \(kind)") {
                page.value("tab") == .string(kind) && self.rows(page) == expected && sample.shows(key)
            }
        }
        XCTAssertTrue(page.send("select", [1]))
        try sample.tap(restrictedKey)
        XCTAssertTrue(sample.page === page)
        let file = ids[1]
        let blockedRow = try XCTUnwrap(sample.element(restrictedKey))
        XCTAssertEqual(blockedRow.style.accessibilityRole, "staticText")
        XCTAssertEqual(blockedRow.frame.size, try XCTUnwrap(sample.element(ClientSharedRow.key(file))).frame.size)
        let placeholder = try XCTUnwrap(page.value("shared").fields?["rows"]?.asList?.first?.fields)
        XCTAssertEqual(placeholder["id"], .string(restrictedKey))
        XCTAssertEqual(placeholder["restricted"], true)
        XCTAssertEqual(placeholder["image"], "")
        XCTAssertNil(placeholder["name"])
        XCTAssertNil(placeholder["bytes"])
        XCTAssertEqual(page.emitted?("message", [.string(restrictedKey)]), false)
        XCTAssertEqual(page.emitted?("message", [.string(ClientSharedRow.key(file))]), true)
        XCTAssertNil(sample.page)
        try sample.settle("подсветка исходного сообщения") {
            guard let stable = sample.history?.message(file)?.stableId else { return false }
            return sample.page == nil && sample.app.screens["history"]?.value("ix").fields?["\(stable)"]?.fields?["mh"] != nil
        }
        XCTAssertEqual(sample.history?.place, PeerAndThreadId(peerId: sample.account.peerId, threadId: nil))
    }

    func testEmptySavedFinishesLoadingAndSettingsPhotoActionOpensOwnProfile() throws {
        let sample = try SampleApp(self, opensSettings: false)
        _ = try seed(sample, withMedia: false)
        let page = try openSaved(sample)
        try sample.settle("пустое избранное") { page.value("loadingMedia") == false && sample.shows("mediaEmpty") }
        XCTAssertEqual(page.value("tabs"), .list([]))
        XCTAssertEqual(page.value("tab"), "")
        XCTAssertEqual(page.value("shared"), .null)
        XCTAssertFalse(sample.shows("tabs"))
        XCTAssertFalse(sample.shows("mediaLoading"))
        try sample.leave()
        try XCTUnwrap(sample.app.main).pages.section("info-photo")
        try sample.settle("свой профиль в настройках") { sample.page?.value("person").fields?["me"] == true && sample.shows("photo") }
        XCTAssertEqual(sample.page?.value("savedMedia"), false)
        XCTAssertEqual(sample.page?.value("bar").fields?["title"], "Navigation.Edit")
    }

    func testOccupiedHiddenSlotRemovesVisibleMediaAndRejectsAnOldRow() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let photo = try XCTUnwrap(seed(sample, withMedia: true).first)
        let page = try openSaved(sample)
        let key = ClientSharedRow.key(photo)
        try sample.settle("видимое вложение") { sample.shows(key) }
        XCTAssertEqual(first(sample.app.session.manager.transaction { transaction -> Bool in
            transaction.updateSharedData(HiddenChatsStorage.occupancyKey, { _ in PreferencesEntry(HiddenSpaceOccupancy(slots: [0])) })
            return true
        }), true)
        try sample.settle("отзыв доступа к вложениям") {
            page.value("shared") == .null && page.value("tabs") == .list([]) && !sample.shows(key) && !sample.shows("tabs")
        }
        XCTAssertEqual(page.value("tab"), "")
        XCTAssertEqual(page.value("loadingMedia"), false)
        XCTAssertEqual(page.emitted?("message", [.string(key)]), false)
        XCTAssertTrue(sample.page === page)
    }

    private func tabs(_ page: Screen) -> [String] { page.value("tabs").asList?.compactMap(\.asString) ?? [] }

    private func rows(_ page: Screen) -> [String] {
        page.value("shared").fields?["rows"]?.asList?.compactMap { $0.fields?["id"]?.asString } ?? []
    }

    private func openSaved(_ sample: SampleApp) throws -> Screen {
        let main = try XCTUnwrap(sample.app.main)
        main.open(PeerAndThreadId(peerId: sample.account.peerId, threadId: nil))
        try sample.open("chat-info", main.labels.text("Peer.SavedMessages"))
        let page = try XCTUnwrap(sample.page)
        XCTAssertEqual(page.value("savedMedia"), true)
        XCTAssertEqual(page.value("person"), .null)
        XCTAssertEqual(page.value("bar"), .null)
        XCTAssertEqual(sample.app.window?.value("page").fields?["action"], .null)
        XCTAssertFalse(sample.shows("photo"))
        return page
    }

    private func seed(_ sample: SampleApp, withMedia: Bool, includingRestrictedFile: Bool = false) throws -> [MessageId] {
        let own = sample.account.peerId, namespace = Namespaces.Message.Cloud
        return try XCTUnwrap(first(sample.account.postbox.transaction { transaction -> [MessageId] in
            let sources = withMedia ? [(ClientSampleChannels.diary.id, 1 ... 28), (ClientSample.people[2].peer.id, 300 ... 400)] : []
            var fixtures: [ClientSharedKind: Message] = [:]
            for (peer, range) in sources {
                for id in range {
                    guard let message = transaction.getMessage(MessageId(peerId: peer, namespace: namespace, id: Int32(id))) else { continue }
                    for kind in ClientSharedKind.allCases where fixtures[kind] == nil && message.tags.contains(kind.tag) {
                        fixtures[kind] = message
                    }
                }
            }
            var ids: [MessageId] = []
            let variants = ClientSharedKind.allCases.map { ($0, false) } + (includingRestrictedFile ? [(.files, true)] : [])
            let stored = variants.enumerated().compactMap { index, variant -> StoreMessage? in
                let (kind, restricted) = variant
                guard let message = fixtures[kind] else { return nil }
                let id = MessageId(peerId: own, namespace: namespace, id: Int32(index + 1))
                ids.append(id)
                return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: message.timestamp + (restricted ? 1 : 0),
                                    flags: restricted ? [.CopyProtected] : [], tags: message.tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: own, text: message.text,
                                    attributes: message.attributes, media: message.media)
            }
            ClientSample.keep(stored, in: own, last: ids.last?.id ?? 0, transaction)
            return ids
        }))
    }
}
