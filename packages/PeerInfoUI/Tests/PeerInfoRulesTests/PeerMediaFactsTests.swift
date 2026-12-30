import LoomCore
import LoomTelegram
import XCTest
@testable import PeerInfoRules

final class PeerMediaFactsTests: XCTestCase {
    func testTheStripHasTheFieldsOfItsDocument() throws {
        guard case let .record(expected)? = try ProfileDocument.runtime("peerinfo.media.tabs.loom").value(of: "tabs"),
              case let .record(fields) = PeerMediaTabsFacts().value else { return XCTFail() }
        XCTAssertGreaterThan(expected.keys.count, 10)
        XCTAssertEqual(Set(fields.keys), Set(expected.keys).union(["accountCounts"]))
        XCTAssertEqual(PeerMediaTabsFacts().value, .record(expected.merging(["accountCounts": .null, "maxWidth": 0.0]) { $1 }))
    }

    func testTheStripShowsGiftsAndLetsOwnersPickTheMainTab() throws {
        var facts = PeerMediaTabsFacts()
        (facts.titles, facts.mainIds) = (["Posts", "Gifts", "Groups"], [-6, -5, nil])
        (facts.gifts, facts.giftTab) = ([.init(id: "a", file: 77)], 1)
        var main: [Int32] = []
        let bar = LoomTelegramLibraries.sectionControls(
            tabs: { _ in {} }, position: { _ in {} },
            select: { _ in XCTFail() }, setMain: { main.append($0) }
        )
        func picked(_ index: Int) throws -> Value? {
            let strip = try ProfileDocument.runtime("peerinfo.media.tabs.loom", state: ["tabs": facts.value])
            strip.libraries = strip.libraries?.merged(with: bar)
            strip.handle("menu", [.int(index)])
            strip.handle("tabMenu", ["main"])
            return strip.value(of: "menuTab")
        }
        XCTAssertEqual(try picked(1), .null)
        facts.canEdit = true
        XCTAssertEqual(try picked(1), -5)
        (facts.canEdit, facts.own) = (false, true)
        XCTAssertEqual(try [0, 1, 2].map(picked), [.null, -5, .null])
        XCTAssertEqual(main, [Tab.gifts.rawValue, Tab.gifts.rawValue])
        guard case let .record(fields) = facts.value else { return XCTFail() }
        XCTAssertEqual([fields["gifts"], fields["giftTab"], fields["own"], fields["canEdit"]], [[["id": "a", "file": "77"]], 1, true, false])
    }

    func testThePageReadsItsTabs() throws {
        let tabs: [PeerMediaTabEntry<Tab>] = [(.gifts, true, true), (.photoOrVideo, false, true), (.file, true, false)]
        func page(_ tabs: [PeerMediaTabEntry<Tab>], opening: PeerMediaPendingTab<Tab>? = nil, at time: Double = 0, requested: Tab? = nil) throws -> LoomRecord {
            let page = try ProfileDocument.runtime("peerinfo.media.loom")
            page.set("model", .record(peerMediaPageFacts(tabs, bot: false, channel: true, opening: opening, observedAt: time, requested: requested)))
            page.handle("change", ["model"])
            guard case let .record(data)? = page.value(of: "data") else { return [:] }
            return data
        }
        let opened = try page(tabs, opening: .init(mode: .file, until: 10), at: 10)
        XCTAssertEqual([opened["ids"], opened["loaded"], opened["channel"], opened["bot"], opened["initial"]], [[-5, 1], true, true, false, 1])
        XCTAssertEqual(try page(tabs, opening: .init(mode: .file, until: 10), at: 11)["initial"], .null)
        XCTAssertEqual(try page(tabs, requested: .webpage)["fallback"], 1)
        XCTAssertEqual(try page([(.gifts, true, false)])["loaded"], false)
    }

    func testPhotosAndVideosAreCountedTogetherAndSplitForTheDirectory() {
        let counts: [Tab: Int32] = [.file: 4, .polls: 1]
        XCTAssertEqual(peerMediaTaggedCounts(photos: 2, videos: 3, split: false) { (tab: Tab) in counts[tab] }, [-1: 5, 1: 4, 9: 1])
        XCTAssertEqual(peerMediaTaggedCounts(photos: 2, videos: 3, split: true) { (tab: Tab) in counts[tab] }, [-1: 5, 1: 4, 9: 1, 10: 2, 11: 3])
    }

    func testThePageReadsItsCounts() throws {
        let page = try ProfileDocument.runtime("peerinfo.media.loom")
        let counts = peerMediaCountFacts([1: 3, -5: 2])
        XCTAssertEqual(counts, [["id": -5, "count": 2], ["id": 1, "count": 3]])
        page.set("model", ["counts": counts, "tabCandidates": [], "bot": false])
        page.handle("change", ["model"])
        XCTAssertEqual(page.value(of: "counters")?.asList?.count, 2)
    }

    func testTheDirectoryListsOnlyWhatHasMessages() throws {
        func rows(_ tabs: [Tab], _ counts: [Int32: Int32], visible: Bool = true) throws -> Value? {
            let profile = try ProfileDocument.runtime("peer.info.structure.loom")
            XCTAssertTrue(profile.handle("mediaDirectory", [.record(peerMediaDirectoryFacts(tabs, counts: counts, visible: visible, bot: false))]))
            guard case let .record(result)? = profile.value(of: "result") else { return nil }
            return result["rows"]
        }
        XCTAssertEqual(try rows([.photoOrVideo, .file, .gifts], [-5: 4, -1: 5, 10: 2, 11: 3, 1: 0]), [["id": -5, "total": 4], ["id": 10, "total": 2], ["id": 11, "total": 3]])
        XCTAssertEqual(try rows([.photoOrVideo], [-1: 5]), [["id": -1, "total": 5]])
        XCTAssertEqual(try rows([.photoOrVideo], [-1: 5], visible: false), [])
    }
}
