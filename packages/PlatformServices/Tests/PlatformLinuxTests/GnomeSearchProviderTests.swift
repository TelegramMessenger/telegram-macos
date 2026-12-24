import Foundation
import PlatformServices
import XCTest
@testable import PlatformLinux

final class GnomeSearchProviderTests: XCTestCase {
    private final class FakeBus: GnomeSearchBus {
        var handler: ((GnomeSearchCall) -> Void)?

        func observe(_ handler: @escaping (GnomeSearchCall) -> Void) -> PlatformObservation {
            self.handler = handler
            return PlatformBlockObservation { [weak self] in self?.handler = nil }
        }

        func search(_ terms: String..., within previous: [String]? = nil) -> [String]? {
            var answers: [[String]] = []
            if let previous = previous {
                handler?(.subsearchResultSet(previous: previous, terms: terms) { answers.append($0) })
            } else {
                handler?(.initialResultSet(terms: terms) { answers.append($0) })
            }
            return answers.count == 1 ? answers[0] : nil
        }

        func metas(_ ids: String...) -> [GnomeSearchMeta]? {
            var answers: [[GnomeSearchMeta]] = []
            handler?(.resultMetas(ids: ids) { answers.append($0) })
            return answers.count == 1 ? answers[0] : nil
        }
    }

    private final class CountingIcon: PlatformImageStorage {
        var reads = 0

        func pixels() -> PlatformPixels? {
            reads += 1
            return PlatformPixels(premultipliedRGBA: Data([1, 2, 3, 255]))
        }
    }

    private let bus = FakeBus()
    private lazy var provider = GnomeSearchProvider(bus: bus)

    private func add(_ titles: [String: String], detail: String = "Popular contact", thumbnail: PlatformImage? = nil) {
        provider.update(titles.map { PlatformSearchEntry(id: $0.key, title: $0.value, detail: detail, thumbnail: thumbnail, kind: "Contact") })
    }

    func testEveryWordStartsAWordOfTheTitleOrDetail() {
        add(["1": "Anna Smith → home", "2": "Anna Jones → home", "3": "Joanna Smith → work"])
        XCTAssertEqual(bus.search("anna"), ["2", "1"])
        XCTAssertEqual(bus.search("smi", "ann"), ["1"])
        XCTAssertEqual(bus.search("smith home"), ["1"])
        XCTAssertEqual(bus.search("anna", "pop"), ["2", "1"])
        XCTAssertEqual(bus.search("nna"), [])
        XCTAssertEqual(bus.search("anna", "x"), [])
    }

    func testCaseDiacriticsAndPunctuationAreIgnored() {
        add(["1": "ÉMILE (Zoë)", "2": "Андрей Ёлкин", "3": "team_news-2026", "4": "ﾃｽﾄ ＡＢＣ", "5": "हिन्दी"])
        XCTAssertEqual(bus.search("emile", "ZOE"), ["1"])
        XCTAssertEqual(bus.search("e\u{301}mi"), ["1"])
        XCTAssertEqual(bus.search("АНДРЕИ", "елк"), ["2"])
        XCTAssertEqual(bus.search("@team_news", "2026"), ["3"])
        XCTAssertEqual(bus.search("abc", "テスト"), ["4"])
        XCTAssertEqual(bus.search("ह"), ["5"])
    }

    func testSearchesWithoutWordsOrBeyondTheLimitsFindNothing() {
        add(["1": "a b"])
        XCTAssertEqual(bus.search(), [])
        XCTAssertEqual(bus.search("", " ", "→"), [])
        XCTAssertEqual(bus.search("a", "→"), ["1"])
        let longest = Array(repeating: "a", count: GnomeSearchProvider.wordLimit).joined(separator: " ")
        XCTAssertEqual(bus.search(longest), ["1"])
        XCTAssertEqual(bus.search(longest, "b"), [])
        XCTAssertEqual(bus.search("a", String(repeating: " ", count: GnomeSearchProvider.textLimit)), [])
    }

    func testTitlesComeBeforeDetailsAndTheOrderIsStable() {
        let titles = ["1": "News of the day", "2": "Daily news", "3": "Alice", "4": "Daily news", "5": "Bob"]
        for _ in 0 ..< 10 {
            provider.remove(ids: Array(titles.keys))
            for (id, title) in titles.shuffled() { add([id: title], detail: "news") }
            XCTAssertEqual(bus.search("news"), ["1", "2", "4", "3", "5"])
        }
    }

    func testTheNumberOfResultsIsLimited() {
        let ids = (0 ..< GnomeSearchProvider.resultLimit + 5).map { String(1000 + $0) }
        add(Dictionary(uniqueKeysWithValues: ids.map { ($0, "Chat \($0)") }))
        XCTAssertEqual(bus.search("chat"), Array(ids.prefix(GnomeSearchProvider.resultLimit)))
        XCTAssertEqual(bus.search("chat", ids[104]), [ids[104]])
        var count = 0
        bus.handler?(.resultMetas(ids: ids) { count = $0.count })
        XCTAssertEqual(count, GnomeSearchProvider.resultLimit)
    }

    func testTypingOnFindsEntriesTheFirstSearchDidNotReturn() throws {
        _ = provider
        let early = try XCTUnwrap(bus.search("a"))
        XCTAssertEqual(early, [])
        add(["1": "Anna", "2": "Berta"])
        XCTAssertEqual(bus.search("an", within: early), ["1"])
        add(["3": "Anton"])
        XCTAssertEqual(bus.search("an", within: ["1"]), ["1", "3"])
        XCTAssertEqual(bus.search("ant", within: ["1", "3"]), ["3"])
        let sign = try XCTUnwrap(bus.search("@"))
        XCTAssertEqual(bus.search("@an", within: sign), ["1", "3"])
    }

    func testARemovedEntryIsGoneFromEveryAnswer() throws {
        add(["1": "Anna", "2": "Anton"])
        let previous = try XCTUnwrap(bus.search("an"))
        XCTAssertEqual(previous, ["1", "2"])
        provider.remove(ids: ["2"])
        XCTAssertEqual(bus.search("an"), ["1"])
        XCTAssertEqual(bus.search("ant", within: previous), [])
        XCTAssertEqual(bus.metas("1", "2")?.map(\.id), ["1"])
        add(["2": "Anton"])
        XCTAssertEqual(bus.search("ant"), ["2"])
    }

    func testARenamedEntryIsFoundOnlyByItsNewName() {
        add(["1": "Anna"])
        add(["1": "Berta"])
        XCTAssertEqual(bus.search("anna"), [])
        XCTAssertEqual(bus.search("berta"), ["1"])
    }

    func testMetasDescribeTheEntriesInTheRequestedOrder() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 64, 32, 0, 128, 0, 0, 0, 0]))
        let image = try XCTUnwrap(PlatformImage(width: 3, height: 1, pixels: pixels))
        add(["1": "An\0na"], thumbnail: image)
        add(["2": "Anton"])
        let metas = try XCTUnwrap(bus.metas("2", "1", "unknown"))
        XCTAssertEqual(metas.map(\.id), ["2", "1"])
        XCTAssertEqual(metas.map(\.name), ["Anton", "An\u{FFFD}na"])
        XCTAssertEqual(metas.map(\.description), ["Popular contact", "Popular contact"])
        XCTAssertNil(metas[0].icon)
        let icon = try XCTUnwrap(metas[1].icon)
        XCTAssertEqual([icon.width, icon.height, icon.rowStride, icon.bitsPerSample, icon.channels], [3, 1, 12, 8, 4])
        XCTAssertTrue(icon.hasAlpha)
        XCTAssertEqual(Array(icon.pixels), [255, 0, 0, 255, 128, 64, 0, 128, 0, 0, 0, 0])
    }

    func testDisplayP3ContactPicturesKeepAnSRGBSearchIcon() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([70, 130, 196, 255, 36, 72, 108, 144]), colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: pixels))
        add(["1": "Anna"], thumbnail: image)
        let icon = try XCTUnwrap(bus.metas("1")?.first?.icon)
        XCTAssertEqual(icon.pixels, Data([44, 132, 202, 255, 32, 129, 197, 144]))
    }

    func testThumbnailsSharingTheirBytesKeepTheirOwnDimensions() throws {
        let horizontal = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 0, 0, 255, 255]))))
        let vertical = PlatformImage(width: 1, height: 2, storage: horizontal.storage)
        let entries = [horizontal, vertical].enumerated().map { index, thumbnail in
            PlatformSearchEntry(id: String(index), title: "Contact", detail: "", thumbnail: thumbnail, kind: "Contact")
        }
        provider.update(entries)
        let icons = try XCTUnwrap(bus.metas("0", "1")).compactMap(\.icon)
        XCTAssertEqual(icons.map(\.width), [2, 1])
        XCTAssertEqual(icons.map(\.height), [1, 2])
        XCTAssertEqual(icons.map(\.rowStride), [8, 4])
    }

    func testLargeThumbnailsAreScaledDown() throws {
        let image = try XCTUnwrap(PlatformImage(width: 256, height: 128, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 256 * 128 * 4))))
        add(["1": "Anna"], thumbnail: image)
        let icon = try XCTUnwrap(bus.metas("1")?.first?.icon)
        XCTAssertEqual([icon.width, icon.height, icon.rowStride], [64, 32, 256])
        XCTAssertEqual(icon.pixels, Data(repeating: 255, count: 64 * 32 * 4))
    }

    func testAnIconIsReadOnceWhenTheEntriesArrive() {
        let icon = CountingIcon()
        add(["1": "Anna", "2": "Anton"], thumbnail: PlatformImage(width: 1, height: 1, storage: icon))
        XCTAssertEqual(icon.reads, 1)
        for _ in 0 ..< 2 { XCTAssertEqual(bus.metas("1", "2")?.map(\.icon?.pixels), [Data([1, 2, 3, 255]), Data([1, 2, 3, 255])]) }
        XCTAssertEqual(icon.reads, 1)
    }

    func testActivationReportsTheEntryAndTheTerms() {
        add(["1": "Anna", "2": "Anton"])
        var requests: [PlatformSearchRequest] = []
        provider.onRequest = { [unowned self] in
            requests.append($0)
            self.provider.remove(ids: ["2"])
        }
        bus.handler?(.activateResult(id: "1", terms: ["an", "na"]))
        bus.handler?(.activateResult(id: "2", terms: ["ant"]))
        bus.handler?(.launchSearch(terms: ["an"]))
        XCTAssertEqual(requests, [.open(id: "1", terms: ["an", "na"]), .search(terms: ["ant"]), .search(terms: ["an"])])
    }

    func testReleasingTheProviderStopsListening() {
        var provider: GnomeSearchProvider? = GnomeSearchProvider(bus: bus)
        XCTAssertNotNil(provider)
        XCTAssertNotNil(bus.handler)
        provider = nil
        XCTAssertNil(bus.handler)
    }

    func testUpdatesAndSearchesMayRunTogether() {
        let entries = (0 ..< 20).map { PlatformSearchEntry(id: "\($0)", title: "Chat \($0)", detail: "", kind: "Contact") }
        _ = provider
        DispatchQueue.concurrentPerform(iterations: 200) { step in
            switch step % 4 {
            case 0: provider.update(entries)
            case 1: provider.remove(ids: entries.map(\.id))
            case 2: XCTAssertLessThanOrEqual(bus.search("chat")?.count ?? .max, 20)
            default: XCTAssertLessThanOrEqual(bus.metas("1", "2")?.count ?? .max, 2)
            }
        }
        provider.remove(ids: entries.map(\.id))
        XCTAssertEqual(bus.search("chat"), [])
    }
}
