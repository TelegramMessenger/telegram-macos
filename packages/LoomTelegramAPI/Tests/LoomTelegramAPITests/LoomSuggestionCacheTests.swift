import LoomTelegramAPI
import XCTest

final class LoomSuggestionCacheTests: XCTestCase {
    func testDuplicatesAndWidgetReflowKeepTheOriginalRevision() {
        let cache = LoomSuggestionCache<String, String>()
        var builds = [String]()
        var records = [String]()
        func render(_ height: Double, _ revision: Int64) {
            records = []
            cache.update(["a", "a", "b"], identity: { $0 }, height: { $0 == "b" ? height : nil }, revision: { _ in revision }, build: { _, id, _, version in
                builds.append(id)
                return id + "@" + String(version ?? 0)
            }, emit: { _, _, value in records.append(value) })
        }
        render(90, 1)
        XCTAssertEqual(builds, ["a", "a.1", "b"])
        builds = []
        render(90, 2)
        XCTAssertTrue(builds.isEmpty)
        render(120, 3)
        XCTAssertEqual(builds, ["b"])
        XCTAssertEqual(records, ["a@1", "a.1@1", "b@1"])
        cache.reset()
        render(120, 4)
        XCTAssertEqual(records, ["a@4", "a.1@4", "b@4"])
    }
}
