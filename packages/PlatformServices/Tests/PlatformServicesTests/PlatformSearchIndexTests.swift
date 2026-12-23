import Foundation
@testable import PlatformServices
import XCTest

final class PlatformSearchIndexTests: XCTestCase {
    private final class FakeIndex: PlatformSearchIndex {
        var onRequest: ((PlatformSearchRequest) -> Void)?
        var titles: [String: String]
        var calls: [String] = []

        init(titles: [String: String] = [:]) { self.titles = titles }

        func update(_ entries: [PlatformSearchEntry]) {
            calls.append("update " + entries.map(\.id).joined(separator: ","))
            entries.forEach { titles[$0.id] = $0.title }
        }

        func remove(ids: [String]) {
            calls.append("remove " + ids.joined(separator: ","))
            ids.forEach { titles[$0] = nil }
        }

        func takeCalls() -> [String] {
            defer { calls = [] }
            return calls
        }
    }

    func testPublisherRepublishesGeometryChangesButNotIdenticalThumbnails() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 0, 0, 255, 255]))
        let horizontal = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: pixels))
        let vertical = PlatformImage(width: 1, height: 2, storage: horizontal.storage)
        publisher.hide([])
        for thumbnail in [horizontal, vertical, vertical] {
            publisher.show([entry("1", thumbnail: thumbnail)])
        }
        XCTAssertEqual(index.takeCalls(), ["update 1", "update 1"])
    }

    func testThumbnailsReuseOnlyTheLastImageInTheBatchIncludingUnavailableResults() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([64, 32, 0, 128]))
        let a = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: pixels))
        let b = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: pixels))
        let resized = PlatformImage(width: 1, height: 1, scale: 2, storage: a.storage)
        var calls = 0
        var thumbnails = PlatformSearchThumbnailCache<Int>()
        let results = [nil, a, nil, a, b, b, nil, a, resized].map { image in
            thumbnails.thumbnail(for: image) { value in
                calls += 1
                return value == b ? nil : calls
            }
        }
        XCTAssertEqual(results, [nil, 1, nil, 1, nil, nil, nil, 3, 4])
        XCTAssertEqual(calls, 4)
    }

    private let index = FakeIndex()
    private lazy var publisher = PlatformSearchPublisher(index: index)

    private func entry(_ id: String, _ title: String? = nil, thumbnail: PlatformImage? = nil) -> PlatformSearchEntry {
        PlatformSearchEntry(id: id, title: title ?? "Chat \(id)", detail: "Contact", thumbnail: thumbnail, kind: "Contact")
    }

    private func permutations<T>(_ items: [T]) -> [[T]] {
        items.isEmpty ? [[]] : items.indices.flatMap { index -> [[T]] in
            var rest = items
            let item = rest.remove(at: index)
            return permutations(rest).map { [item] + $0 }
        }
    }

    func testWithoutAProviderNothingIsKept() {
        let index = Platform.headless().searchIndex
        index.update([entry("1")])
        index.remove(ids: ["1"])
        XCTAssertNil(index.onRequest)
    }

    func testNothingIsPublishedBeforeTheHiddenChatsAreKnown() {
        publisher.show([entry("1"), entry("2")])
        XCTAssertEqual(index.takeCalls(), [])
        publisher.hide(["2"])
        XCTAssertEqual(index.takeCalls(), ["remove 2", "update 1"])
    }

    func testOnlyDifferencesAreSent() {
        let icon = PlatformImage.empty
        publisher.hide([])
        publisher.show([entry("1", thumbnail: icon), entry("2", thumbnail: icon), entry("3", thumbnail: icon)])
        XCTAssertEqual(index.takeCalls(), ["update 1,2,3"])
        publisher.show([entry("3", thumbnail: icon), entry("1", thumbnail: icon), entry("2", thumbnail: icon)])
        XCTAssertEqual(index.takeCalls(), [])
        publisher.show([entry("4", thumbnail: icon), entry("3", thumbnail: icon), entry("1", "Renamed", thumbnail: icon)])
        XCTAssertEqual(index.takeCalls(), ["remove 2", "update 4,1"])
        XCTAssertEqual(index.titles, ["1": "Renamed", "3": "Chat 3", "4": "Chat 4"])
        publisher.show([])
        XCTAssertEqual(index.takeCalls(), ["remove 1,3,4"])
        publisher.show([])
        XCTAssertEqual(index.takeCalls(), [])
    }

    func testAChatListedTwiceIsPublishedOnce() {
        publisher.hide([])
        for _ in 0 ..< 2 { publisher.show([entry("1", "First"), entry("2"), entry("1", "Second")]) }
        XCTAssertEqual(index.takeCalls(), ["update 1,2"])
        XCTAssertEqual(index.titles["1"], "First")
        publisher.show([entry("2"), entry("1", "First")])
        XCTAssertEqual(index.takeCalls(), [])
    }

    func testHidingRemovesAtOnceAndUnhidingBringsTheChatBack() {
        publisher.hide([])
        publisher.show([entry("1"), entry("2")])
        _ = index.takeCalls()
        publisher.hide(["2"])
        XCTAssertEqual(index.takeCalls(), ["remove 2"])
        publisher.show([entry("2", "Renamed"), entry("1")])
        XCTAssertEqual(index.takeCalls(), [])
        publisher.hide([])
        XCTAssertEqual(index.takeCalls(), ["update 2"])
        XCTAssertEqual(index.titles, ["1": "Chat 1", "2": "Renamed"])
    }

    func testHiddenChatsLeftByAnEarlierRunAreRemoved() {
        let index = FakeIndex(titles: ["1": "Old", "2": "Old"])
        PlatformSearchPublisher(index: index).hide(["2"])
        XCTAssertEqual(index.calls, ["remove 2"])
        XCTAssertEqual(index.titles, ["1": "Old"])
    }

    func testAHiddenChatIsNeverPublishedInAnyOrderOfUpdates() {
        enum Step {
            case show([String]), hide(Set<String>)
        }
        let steps: [Step] = [.show(["1", "2", "3"]), .show(["2", "4"]), .show([]), .hide(["2"]), .hide(["1", "2", "4"]), .hide([])]
        for order in permutations(steps) {
            let index = FakeIndex(), publisher = PlatformSearchPublisher(index: index)
            var shown: [String] = [], hidden: Set<String>?
            for step in order {
                index.calls = []
                switch step {
                case let .show(ids):
                    shown = ids
                    publisher.show(ids.map { entry($0) })
                case let .hide(ids):
                    hidden = ids
                    publisher.hide(ids)
                }
                let expected = hidden.map { Set(shown).subtracting($0) } ?? []
                XCTAssertEqual(Set(index.titles.keys), expected)
                let updated = index.calls.filter { $0.hasPrefix("update ") }.flatMap { $0.dropFirst(7).components(separatedBy: ",") }
                XCTAssertTrue(expected.isSuperset(of: updated), "\(order)")
            }
        }
    }
}
