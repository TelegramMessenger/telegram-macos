import Foundation
import NewsRules
import XCTest

final class NewsViewedStoreTests: XCTestCase {
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    private var file: URL { folder.appendingPathComponent("news-viewed") }

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("news-viewed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func wait(_ timeout: TimeInterval = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !done(), Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func pass(_ seconds: TimeInterval) {
        wait(seconds) { false }
    }

    private func store(_ text: String) throws -> NewsViewedStore {
        try Data(text.utf8).write(to: file)
        let store = NewsViewedStore(basePath: folder.path)
        var version = 0
        let stop = store.observe { version = $0 }
        wait { version > 0 }
        stop()
        return store
    }

    func testAReadPostNeverGoesBackToSkimmed() {
        let store = NewsViewedStore(basePath: folder.path)
        store.mark("a", .skimmed)
        XCTAssertEqual(store.state("a"), .skimmed)
        store.mark("a", .read)
        store.mark("a", .skimmed)
        XCTAssertEqual(store.state("a"), .read)
        XCTAssertNil(store.state("b"))
        store.mark("b", .skimmed)
        XCTAssertEqual(store.unreadCount(["a", "b", "c"]), 2)
    }

    func testAnObserverRemovedDuringAChangeIsNotCalledAnymore() {
        let store = NewsViewedStore(basePath: folder.path)
        var stopSecond = {}, first = 0, second = 0
        let stopFirst = store.observe { version in
            first = version
            if version > 0 { stopSecond() }
        }
        stopSecond = store.observe { second = $0 }
        store.mark("a", .read)
        wait { first > 0 }
        XCTAssertGreaterThan(first, 0)
        XCTAssertEqual(second, 0)
        stopFirst()
    }

    func testTheFileKeepsBothStatesAndSkipsBrokenLines() throws {
        let long = String(repeating: "x", count: 129)
        let store = try store("r\ta\ns\tb\nq\tc\nr d\nr\t\nr\t\(long)\ns\ta\n")
        XCTAssertEqual(store.state("a"), .read)
        XCTAssertEqual(store.state("b"), .skimmed)
        for identity in ["c", "d", "", long] {
            XCTAssertNil(store.state(identity))
        }
    }

    func testMarksAreSavedOnceAfterAPauseAndLoadedAgain() {
        let store = NewsViewedStore(basePath: folder.path)
        store.mark("a", .read)
        store.mark("b", .skimmed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        wait { FileManager.default.fileExists(atPath: file.path) }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "r\ta\ns\tb\n")
        let next = NewsViewedStore(basePath: folder.path)
        wait { next.state("b") != nil }
        XCTAssertEqual(next.state("a"), .read)
        XCTAssertEqual(next.state("b"), .skimmed)
    }

    func testMarksMadeBeforeTheFileIsReadWinOnlyWhenHigher() throws {
        try Data("r\ta\ns\tb\n".utf8).write(to: file)
        let store = NewsViewedStore(basePath: folder.path)
        store.mark("a", .skimmed)
        store.mark("b", .read)
        store.mark("c", .skimmed)
        wait { store.state("a") == .read }
        XCTAssertEqual(store.state("a"), .read)
        XCTAssertEqual(store.state("b"), .read)
        XCTAssertEqual(store.state("c"), .skimmed)
    }

    func testTheOldestPostsAreForgottenPastTheLimit() {
        let store = NewsViewedStore(basePath: folder.path)
        let count = NewsViewedStore.limit + 501
        for index in 0 ..< count {
            store.mark("\(index)", .read)
        }
        XCTAssertNil(store.state("0"))
        XCTAssertNil(store.state("500"))
        XCTAssertEqual(store.state("501"), .read)
        XCTAssertEqual(store.state("\(count - 1)"), .read)
    }

    func testObserversHearOneChangeForManyMarksUntilTheyStop() {
        let store = NewsViewedStore(basePath: folder.path)
        var heard: [Int] = []
        var stopped: [Int] = []
        let stop = store.observe { stopped.append($0) }
        let keep = store.observe { heard.append($0) }
        stop()
        store.mark("a", .read)
        store.mark("b", .read)
        XCTAssertEqual(heard, [0])
        wait { heard.count > 1 }
        XCTAssertEqual(heard, [0, 2])
        XCTAssertEqual(stopped, [0])
        keep()
    }

    func testAPostIsReadAfterASecondAndSkimmedWhenLeftSooner() {
        let store = NewsViewedStore(basePath: folder.path)
        let tracker = NewsViewedTracker(store: store)
        tracker.reading("a")
        tracker.reading("b")
        XCTAssertEqual(store.state("a"), .skimmed)
        XCTAssertNil(store.state("b"))
        wait { store.state("b") != nil }
        XCTAssertEqual(store.state("b"), .read)
        tracker.reading(nil)
        XCTAssertEqual(store.state("b"), .read)
    }

    func testAHiddenFeedReadsNothing() {
        let store = NewsViewedStore(basePath: folder.path)
        let tracker = NewsViewedTracker(store: store)
        tracker.isVisible = { false }
        tracker.reading("a")
        tracker.shown(["b"])
        pass(NewsViewedTracker.readAfter + 0.3)
        XCTAssertNil(store.state("a"))
        XCTAssertNil(store.state("b"))
    }

    func testPostsOnScreenAreReadTogetherAndLeavingInTimeCancels() {
        let store = NewsViewedStore(basePath: folder.path)
        let tracker = NewsViewedTracker(store: store)
        tracker.shown(["a", "b", "gone"])
        pass(0.3)
        tracker.shown(["a", "b"])
        wait { store.state("a") != nil }
        XCTAssertEqual(store.state("a"), .read)
        XCTAssertEqual(store.state("b"), .read)
        pass(0.3)
        XCTAssertNil(store.state("gone"))
    }
}
