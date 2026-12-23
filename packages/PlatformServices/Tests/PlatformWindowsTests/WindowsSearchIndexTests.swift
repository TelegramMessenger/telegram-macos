import Dispatch
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsSearchIndexTests: XCTestCase {
    private enum BusEvent: Equatable {
        case upsert([String])
        case remove([String])
    }

    private final class FakeBus: WindowsSearchBus {
        private let lock = NSLock()
        private var storedUpserts: [[WindowsSearchItem]] = []
        private var storedRemovals: [[String]] = []
        private var storedEvents: [BusEvent] = []
        private var activeCalls = 0
        private var peakActiveCalls = 0
        var onUpsert: (([WindowsSearchItem]) -> Void)?
        var onRemove: (([String]) -> Void)?
        var handler: ((WindowsSearchActivation) -> Void)?

        var upserts: [[WindowsSearchItem]] { lock.withLock { storedUpserts } }
        var removals: [[String]] { lock.withLock { storedRemovals } }
        var events: [BusEvent] { lock.withLock { storedEvents } }
        var maxConcurrentCalls: Int { lock.withLock { peakActiveCalls } }

        func upsert(_ items: [WindowsSearchItem]) {
            lock.withLock {
                activeCalls += 1
                peakActiveCalls = max(peakActiveCalls, activeCalls)
                storedUpserts.append(items)
                storedEvents.append(.upsert(items.map(\.id)))
            }
            onUpsert?(items)
            lock.withLock { activeCalls -= 1 }
        }

        func remove(ids: [String]) {
            lock.withLock {
                activeCalls += 1
                peakActiveCalls = max(peakActiveCalls, activeCalls)
                storedRemovals.append(ids)
                storedEvents.append(.remove(ids))
            }
            onRemove?(ids)
            lock.withLock { activeCalls -= 1 }
        }

        func observe(_ handler: @escaping (WindowsSearchActivation) -> Void) -> PlatformObservation {
            self.handler = handler
            return PlatformBlockObservation { [weak self] in self?.handler = nil }
        }
    }

    private final class CountingIcon: PlatformImageStorage {
        var reads = 0

        func pixels() -> PlatformPixels? {
            reads += 1
            return PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255]))
        }
    }

    private final class UnreadableIcon: PlatformImageStorage {
        func pixels() -> PlatformPixels? { nil }
    }

    private let bus = FakeBus()
    private lazy var index = WindowsSearchIndex(bus: bus)

    func testUpsertAndRemoveSyncToBusDeduplicateAndRejectInvalidIDs() {
        let tooLongID = String(repeating: "a", count: WindowsSearchIndex.idLimit + 1)
        index.update([
            PlatformSearchEntry(id: "", title: "Empty", detail: "", kind: "Contact"),
            PlatformSearchEntry(id: "bad\0id", title: "Bad", detail: "", kind: "Contact"),
            PlatformSearchEntry(id: tooLongID, title: "Long", detail: "", kind: "Contact"),
        ])
        XCTAssertTrue(bus.upserts.isEmpty)

        index.update([
            PlatformSearchEntry(id: "1", title: "First", detail: "Old", kind: "Contact"),
            PlatformSearchEntry(id: "2", title: "Second", detail: "Detail", kind: "Group"),
            PlatformSearchEntry(id: "1", title: "Updated", detail: "New", kind: "Contact"),
        ])
        XCTAssertEqual(bus.upserts.count, 1)
        XCTAssertEqual(bus.upserts[0].map(\.id), ["1", "2"])
        XCTAssertEqual(bus.upserts[0].map(\.title), ["Updated", "Second"])
        XCTAssertEqual(bus.upserts[0].map(\.detail), ["New", "Detail"])

        index.remove(ids: ["", "bad\0id", tooLongID])
        XCTAssertTrue(bus.removals.isEmpty)

        index.remove(ids: ["1", "1", "stale"])
        XCTAssertEqual(bus.removals, [["1", "stale"]])
    }

    func testTextSanitizationStripsControlsIncludingCombiningMarksAndCapsLength() throws {
        let longText = String(repeating: "ж", count: WindowsSearchIndex.textLimit)
        index.update([
            PlatformSearchEntry(id: "1", title: "An\0\u{0301}na \r\n Smith\u{0007}\u{0085}", detail: longText, kind: "Con\0tact"),
        ])
        let item = try XCTUnwrap(bus.upserts.first?.first)
        XCTAssertEqual(item.title, "An\u{0301}na Smith")
        XCTAssertEqual(item.kind, "Contact")
        XCTAssertLessThanOrEqual(item.detail.utf8.count, WindowsSearchIndex.textLimit)
        XCTAssertEqual(item.detail.utf8.count % 2, 0)
    }

    func testThumbnailsUsePlatformPNGAndBatchCache() throws {
        let icon = CountingIcon()
        let shared = PlatformImage(width: 1, height: 1, storage: icon)
        let unreadable = PlatformImage(width: 1, height: 1, storage: UnreadableIcon())
        index.update([
            PlatformSearchEntry(id: "1", title: "Anna", detail: "", thumbnail: shared, kind: "Contact"),
            PlatformSearchEntry(id: "2", title: "Anton", detail: "", thumbnail: shared, kind: "Contact"),
            PlatformSearchEntry(id: "3", title: "None", detail: "", thumbnail: unreadable, kind: "Contact"),
        ])
        XCTAssertEqual(icon.reads, 1)
        let firstPNG = try XCTUnwrap(bus.upserts.first?[0].thumbnailPNG)
        let secondPNG = try XCTUnwrap(bus.upserts.first?[1].thumbnailPNG)
        XCTAssertEqual(firstPNG, secondPNG)
        XCTAssertNil(bus.upserts.first?[2].thumbnailPNG)
        XCTAssertTrue(firstPNG.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        XCTAssertEqual(firstPNG, PlatformPNG.notification(shared))

        let horizontal = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 0, 0, 255, 255]))))
        let vertical = PlatformImage(width: 1, height: 2, storage: horizontal.storage)
        index.update([
            PlatformSearchEntry(id: "h", title: "H", detail: "", thumbnail: horizontal, kind: "Contact"),
            PlatformSearchEntry(id: "v", title: "V", detail: "", thumbnail: vertical, kind: "Contact"),
        ])
        let hPNG = try XCTUnwrap(bus.upserts.last?[0].thumbnailPNG)
        let vPNG = try XCTUnwrap(bus.upserts.last?[1].thumbnailPNG)
        XCTAssertNotEqual(hPNG, vPNG)
    }

    func testActivationRoutesKnownToOpenUnknownAndLaunchToSearch() {
        index.update([
            PlatformSearchEntry(id: "1", title: "Anna", detail: "", kind: "Contact"),
            PlatformSearchEntry(id: "2", title: "Anton", detail: "", kind: "Contact"),
        ])
        var requests: [PlatformSearchRequest] = []
        index.onRequest = { [unowned self] request in
            requests.append(request)
            self.index.remove(ids: ["2"])
        }
        bus.handler?(.activateResult(id: "1", terms: ["an", "na"]))
        bus.handler?(.activateResult(id: "2", terms: ["ant"]))
        bus.handler?(.activateResult(id: "bad\0id", terms: ["x"]))
        bus.handler?(.launchSearch(terms: ["an\0\u{0301}", "\0"]))
        let manyTerms = Array(repeating: "t", count: WindowsSearchIndex.termLimit + 5)
        bus.handler?(.launchSearch(terms: manyTerms))
        XCTAssertEqual(
            requests,
            [
                .open(id: "1", terms: ["an", "na"]),
                .search(terms: ["ant"]),
                .search(terms: ["x"]),
                .search(terms: ["an\u{0301}"]),
                .search(terms: Array(repeating: "t", count: WindowsSearchIndex.termLimit)),
            ]
        )
    }

    func testReleasingIndexStopsObservingBus() {
        var instance: WindowsSearchIndex? = WindowsSearchIndex(bus: bus)
        XCTAssertNotNil(instance)
        XCTAssertNotNil(bus.handler)
        instance = nil
        XCTAssertNil(bus.handler)
    }

    func testReentrantActivationInsideBusUpsertDoesNotDeadlockAndPreservesFIFOOrder() {
        var requests: [PlatformSearchRequest] = []
        index.onRequest = { [unowned self] request in
            requests.append(request)
            if case let .open(id, _) = request {
                self.index.remove(ids: [id])
            }
        }
        bus.onUpsert = { [weak bus] items in
            guard let id = items.first?.id else { return }
            bus?.handler?(.activateResult(id: id, terms: ["hi"]))
        }
        index.update([PlatformSearchEntry(id: "1", title: "Anna", detail: "", kind: "Contact")])
        XCTAssertEqual(requests, [.open(id: "1", terms: ["hi"])])
        XCTAssertEqual(bus.events, [.upsert(["1"]), .remove(["1"])])
        XCTAssertEqual(bus.maxConcurrentCalls, 1)

        bus.handler?(.activateResult(id: "1", terms: ["again"]))
        XCTAssertEqual(requests.last, .search(terms: ["again"]))
    }

    func testOverlappingUpdateAndRemoveSerializeWithoutInversion() {
        let enteredUpsert = DispatchSemaphore(value: 0)
        let releaseUpsert = DispatchSemaphore(value: 0)
        let workerDone = expectation(description: "worker finished")
        bus.onUpsert = { _ in
            enteredUpsert.signal()
            _ = releaseUpsert.wait(timeout: .now() + 2)
        }
        let entry = PlatformSearchEntry(id: "1", title: "Anna", detail: "", kind: "Contact")
        DispatchQueue.global(qos: .userInitiated).async {
            self.index.update([entry])
            workerDone.fulfill()
        }
        XCTAssertEqual(enteredUpsert.wait(timeout: .now() + 2), .success)
        index.remove(ids: ["1"])
        XCTAssertEqual(bus.events, [.upsert(["1"])])
        releaseUpsert.signal()
        wait(for: [workerDone], timeout: 2)

        XCTAssertEqual(bus.events, [.upsert(["1"]), .remove(["1"])])
        XCTAssertEqual(bus.maxConcurrentCalls, 1)

        var request: PlatformSearchRequest?
        index.onRequest = { request = $0 }
        bus.handler?(.activateResult(id: "1", terms: ["q"]))
        XCTAssertEqual(request, .search(terms: ["q"]))
    }

    func testConcurrentUpdatesAndRemovalsKeepBusOrderAlignedWithKnownIDs() {
        let entry = PlatformSearchEntry(id: "1", title: "Chat 1", detail: "", kind: "Contact")
        _ = index
        DispatchQueue.concurrentPerform(iterations: 200) { step in
            if step.isMultiple(of: 2) {
                index.update([entry])
            } else {
                index.remove(ids: ["1"])
            }
        }
        XCTAssertEqual(bus.maxConcurrentCalls, 1)
        let lastEvent = bus.events.last
        var request: PlatformSearchRequest?
        index.onRequest = { request = $0 }
        bus.handler?(.activateResult(id: "1", terms: ["t"]))
        switch lastEvent {
        case .upsert:
            XCTAssertEqual(request, .open(id: "1", terms: ["t"]))
        case .remove:
            XCTAssertEqual(request, .search(terms: ["t"]))
        case nil:
            XCTFail("Expected bus events")
        }
    }
}
