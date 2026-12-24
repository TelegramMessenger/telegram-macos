@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientProfileTests: SampleProfileTests {
    private let group = SamplePeers.id(7, Namespaces.Peer.CloudGroup), club = ClientSampleChannels.club.id, diary = ClientSampleChannels.diary.id

    private func keys(_ value: Value?) -> [String] { value?.asList?.compactMap { $0.fields?["id"]?.asString } ?? [] }

    func testEveryKindOfPeerListsItsSharedMediaOnceAndToTheEnd() throws {
        let run = try sample()
        let expected: [(PeerId, [String: Int])] = [
            (SamplePeers.id(4), ["media": 1, "music": 1, "voice": 3]), (SamplePeers.id(5), ["files": 4]), (group, ["links": 52]), (club, ["media": 150, "files": 70, "links": 3, "music": 2, "voice": 2]),
            (diary, ["media": 24, "files": 1, "links": 1, "voice": 1]),
        ]
        for (id, counts) in expected {
            let shared = ClientShared(PeerAndThreadId(peerId: id, threadId: nil), account: run.account, labels: run.labels, pictures: run.avatars.pictures) {}
            let kinds = ["media", "files", "links", "music", "voice"].filter { counts[$0] != nil }
            XCTAssertTrue(run.wait { shared.kinds == kinds }, "\(id): \(shared.kinds)")
            for (kind, count) in counts {
                var pages: [[String]] = [keys(shared.value(kind).fields?["rows"])]
                while shared.value(kind).fields?["more"] == true {
                    for _ in 0 ..< 3 { shared.more(kind) }
                    XCTAssertTrue(run.wait { keys(shared.value(kind).fields?["rows"]).count > pages[pages.count - 1].count })
                    pages.append(keys(shared.value(kind).fields?["rows"]))
                }
                XCTAssertEqual(pages.map(\.count), [3, 60, 120, 180].filter { $0 < count } + [count], "\(id) \(kind)")
                XCTAssertEqual(Set(pages[pages.count - 1]).count, count)
                if id == group, kind == "links" { XCTAssertEqual(pages[0].compactMap(ClientSharedRow.id).map(\.id), [210, 202, 149]) }
                for (page, next) in zip(pages, pages.dropFirst()) { XCTAssertEqual(page, Array(next.prefix(page.count))) }
            }
        }
    }

    private func pick(_ tab: String, _ page: Screen) throws { page.send("select", [.int(try XCTUnwrap(page.value("tabs").asList?.firstIndex(of: .string(tab))))]) }

    func testAPageLoadsMoreWhileItsEndIsNear() throws {
        let run = try sample(), page = try run.open(club)
        func count() -> Int { keys(page.value("shared").fields?["rows"]).count }
        XCTAssertTrue(run.wait { page.value("tabs").asList?.contains("voice") == true })
        try pick("links", page)
        XCTAssertTrue(run.wait { page.value("tab") == "links" && count() == 3 })
        _ = run.wait(0.2) { false }
        for (tab, near, all) in [("files", 60, 70), ("media", 120, 150)] {
            try pick(tab, page)
            XCTAssertTrue(run.wait { page.value("tab") == .string(tab) && count() == near }, "\(tab): \(count())")
            XCTAssertFalse(run.wait(0.3) { count() != near })
            XCTAssertGreaterThan(page.root.maxScrollOffset - page.root.scrollOffset.y, 400)
            page.root.scrollOffset.y = page.root.maxScrollOffset
            XCTAssertTrue(run.wait { count() == all }, "\(tab): \(count())")
            page.root.scrollOffset.y = 0
        }
    }

    func testOnlyOtherPeopleHaveAMessageButton() throws {
        let run = try sample()
        for (id, expected) in [(run.account.peerId, false), (SamplePeers.id(4), true)] {
            let page = try run.open(id)
            var ids: Set<String> = []
            XCTAssertTrue(run.wait {
                page.root.forEachDescendant { ids.insert($0.style.id) }
                return ids.contains("photo")
            })
            XCTAssertEqual(ids.contains("message"), expected)
        }
    }

    func testATapOpensTheMessageInTheChat() throws {
        let run = try sample(), page = try run.open(SamplePeers.id(4))
        XCTAssertTrue(run.wait { page.value("tab") == "media" })
        var opened: [MessageId] = []
        run.pages?.reveal = { opened.append($0) }
        let key = try XCTUnwrap(keys(page.value("shared").fields?["rows"]).first)
        try run.tap(key)
        XCTAssertEqual(page.emitted?("message", ["somewhere else"]), true)
        XCTAssertEqual(opened.map(\.peerId), [SamplePeers.id(4)])
        XCTAssertEqual(opened.map(ClientSharedRow.key), [key])
    }
}
