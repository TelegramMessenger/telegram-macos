import XCTest
@testable import NewsUI

final class NewsFeedSupportTests: XCTestCase {
    func testWeakEntriesSurviveSweepsOnlyWhileOwned() {
        final class Entry {}
        let cache = NewsWeakCache<Entry>()
        var owner: Entry? = Entry()
        weak var observed = owner
        cache["post"] = owner
        for index in 0..<200 {
            let transient = Entry()
            cache[String(index)] = transient
            XCTAssertTrue(cache[String(index)] === transient)
        }
        XCTAssertTrue(cache["post"] === owner)
        owner = nil
        XCTAssertNil(observed)
        XCTAssertNil(cache["post"])
        let replacement = Entry()
        cache["post"] = replacement
        XCTAssertTrue(cache["post"] === replacement)
    }

    func testDiscreteGlideUsesLastFrameAtEachBoundary() {
        let times = [0.0, 0.25, 0.25, 1]
        let offsets: [CGFloat] = [12, 9, 6, 0]
        let samples = [8.0, 10, 10.49, 10.5, 11.99, 12, 13].map {
            NewsGlide.delta(times: times, offsets: offsets, begin: 10, duration: 2, at: $0)
        }
        XCTAssertEqual(samples, [12, 12, 12, 6, 6, 0, 0])
        XCTAssertNil(NewsGlide.delta(times: times, offsets: offsets, begin: 0, duration: 0, at: 1))
        XCTAssertNil(NewsGlide.offset(times: [], offsets: offsets, at: 0))
        XCTAssertNil(NewsGlide.offset(times: times, offsets: [], at: 1))
    }
}
