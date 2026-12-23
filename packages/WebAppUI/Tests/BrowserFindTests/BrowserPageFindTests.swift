import XCTest
@testable import BrowserFind

private final class FakeFindTarget: BrowserPageFindTarget {
    var isPageFindAvailable = true
    var calls: [(query: String, backwards: Bool)] = []
    private var completions: [(Bool) -> Void] = []

    func find(_ query: String, backwards: Bool, completion: @escaping (Bool) -> Void) {
        calls.append((query, backwards))
        completions.append(completion)
    }

    func complete(_ index: Int, _ found: Bool) {
        let completion = completions[index]
        completion(found)
    }
}

final class BrowserPageFindTests: XCTestCase {
    func testUnavailableTargetsAndEmptyQueries() {
        let find = BrowserPageFind()
        var statuses: [String] = []
        find.onStatusChange = { statuses.append($0) }

        find.find("", in: nil)
        XCTAssertEqual(find.status, "idle")
        XCTAssertEqual(statuses, [])

        find.find("query", in: nil)
        XCTAssertEqual(find.status, "unavailable")

        let oldSystem = FakeFindTarget()
        oldSystem.isPageFindAvailable = false
        find.find("", in: oldSystem)
        XCTAssertEqual(find.status, "idle")
        find.find("query", in: oldSystem)
        XCTAssertEqual(find.status, "unavailable")
        XCTAssertTrue(oldSystem.calls.isEmpty)
        XCTAssertEqual(statuses, ["unavailable", "idle", "unavailable"])
    }

    func testFindNavigateForwardBackwardAndEmptyQuery() {
        let find = BrowserPageFind()
        let target = FakeFindTarget()
        var statuses: [String] = []
        find.onStatusChange = { statuses.append($0) }

        find.navigate(backwards: true)
        XCTAssertTrue(target.calls.isEmpty)

        find.find("cat", in: target)
        XCTAssertEqual(find.status, "searching")
        XCTAssertEqual(target.calls.map { $0.query }, ["cat"])
        XCTAssertEqual(target.calls.map { $0.backwards }, [false])
        target.complete(0, true)
        XCTAssertEqual(find.status, "found")

        find.navigate(backwards: true)
        XCTAssertEqual(find.status, "searching")
        XCTAssertEqual(target.calls.map { $0.query }, ["cat", "cat"])
        XCTAssertEqual(target.calls.map { $0.backwards }, [false, true])
        target.complete(1, false)
        XCTAssertEqual(find.status, "notFound")

        find.navigate(backwards: false)
        XCTAssertEqual(target.calls.count, 3)
        XCTAssertEqual(target.calls[2].backwards, false)
        target.complete(2, true)
        XCTAssertEqual(find.status, "found")

        target.isPageFindAvailable = false
        find.navigate(backwards: true)
        XCTAssertEqual(target.calls.count, 3)
        XCTAssertEqual(find.status, "found")
        target.isPageFindAvailable = true

        find.find("", in: target)
        XCTAssertEqual(find.status, "idle")
        XCTAssertEqual(target.calls.count, 4)
        XCTAssertEqual(target.calls[3].query, "")
        target.complete(3, true)
        XCTAssertEqual(find.status, "idle")

        find.navigate(backwards: true)
        XCTAssertEqual(target.calls.count, 4)
        XCTAssertEqual(statuses, ["searching", "found", "searching", "notFound", "searching", "found", "idle"])
    }

    func testTargetChangeDropsOldFindAndIgnoresStaleCompletion() {
        let find = BrowserPageFind()
        let first = FakeFindTarget()
        let second = FakeFindTarget()
        var statuses: [String] = []
        find.onStatusChange = { statuses.append($0) }

        find.find("one", in: first)
        XCTAssertEqual(first.calls.map { $0.query }, ["one"])
        find.find("two", in: second)
        XCTAssertEqual(first.calls.map { $0.query }, ["one"])
        XCTAssertEqual(second.calls.map { $0.query }, ["two"])
        XCTAssertEqual(find.status, "searching")

        first.complete(0, true)
        XCTAssertEqual(first.calls.map { $0.query }, ["one"])
        XCTAssertEqual(first.calls.map { $0.backwards }, [false])
        XCTAssertEqual(find.status, "searching")

        second.complete(0, false)
        XCTAssertEqual(find.status, "notFound")

        find.navigate(backwards: true)
        XCTAssertEqual(second.calls.map { $0.query }, ["two", "two"])
        XCTAssertEqual(second.calls.map { $0.backwards }, [false, true])
        second.complete(1, true)
        XCTAssertEqual(find.status, "found")
        XCTAssertEqual(statuses, ["searching", "notFound", "searching", "found"])
    }

    func testNewQueryDropsStaleReply() {
        let find = BrowserPageFind()
        let target = FakeFindTarget()
        var statuses: [String] = []
        find.onStatusChange = { statuses.append($0) }

        find.find("a", in: target)
        find.find("b", in: target)
        XCTAssertEqual(target.calls.map { $0.query }, ["a"])
        XCTAssertEqual(find.status, "searching")

        target.complete(0, true)
        XCTAssertEqual(target.calls.map { $0.query }, ["a", "b"])
        XCTAssertEqual(find.status, "searching")
        target.complete(1, false)
        XCTAssertEqual(find.status, "notFound")
        XCTAssertEqual(statuses, ["searching", "notFound"])
    }

    func testNavigateDuringSearchRunsAfterCurrentRequest() {
        let find = BrowserPageFind()
        let target = FakeFindTarget()
        var statuses: [String] = []
        find.onStatusChange = { statuses.append($0) }

        find.find("cat", in: target)
        find.navigate(backwards: true)
        XCTAssertEqual(target.calls.count, 1)

        target.complete(0, true)
        XCTAssertEqual(target.calls.map { $0.query }, ["cat", "cat"])
        XCTAssertEqual(target.calls.map { $0.backwards }, [false, true])
        XCTAssertEqual(find.status, "searching")
        target.complete(1, false)
        XCTAssertEqual(find.status, "notFound")
        XCTAssertEqual(statuses, ["searching", "notFound"])
    }

    func testCloseClearsActiveFindAndPublishesIdle() {
        let find = BrowserPageFind()
        let target = FakeFindTarget()
        var statuses: [String] = []
        find.onStatusChange = { statuses.append($0) }

        find.find("cat", in: target)
        find.close()
        XCTAssertEqual(find.status, "idle")
        XCTAssertEqual(target.calls.map { $0.query }, ["cat"])

        target.complete(0, true)
        XCTAssertEqual(target.calls.map { $0.query }, ["cat", ""])
        XCTAssertEqual(find.status, "idle")
        target.complete(1, true)
        XCTAssertEqual(find.status, "idle")

        find.close()
        XCTAssertEqual(target.calls.count, 2)
        XCTAssertEqual(statuses, ["searching", "idle"])
    }
}
