import XCTest
import Postbox
import TelegramCore
@testable import ChatUI

final class ChatFloatingAvatarGeometryTests: XCTestCase {
    private typealias Geometry = ChatFloatingAvatarGeometry
    private typealias Span = ChatFloatingAvatarGeometry.Span
    private typealias Runs = ChatFloatingAvatarRuns

    func testKeyframesPinningPathInterpolationAndResidualScroll() {
        let size = Geometry.size
        let kf = Geometry.glideKeyframes(top: 100, bottom: 400, line: 50, offset: 0, times: [0, 1], offsets: [0, 500])
        let travel = 400 - (100 + size)
        XCTAssertEqual(kf.times, [0, Double(100 + size - 50) / 500, Double(400 - 50) / 500, 1])
        XCTAssertEqual(kf.values, [0, 0, travel, travel])

        let spanCases: [(Span, CGFloat, Bool)] = [
            (Span(top: 100, bottom: 300, line: 500), 300, false),
            (Span(top: 100, bottom: 900, line: 500), 500, true),
            (Span(top: 600, bottom: 900, line: 500), 600 + size, false),
            (Span(top: 480, bottom: 500, line: 490), 500, false)
        ]
        for (span, bottom, pinned) in spanCases {
            XCTAssertEqual(Geometry.bottom(span), bottom)
            XCTAssertEqual(Geometry.isPinned(span), pinned)
        }
        for offset in stride(from: CGFloat(-600), through: 600, by: 1) {
            XCTAssertFalse(Geometry.isPinned(Span(top: 100 - offset, bottom: 100 + size - offset, line: 500)))
        }
    }

    func testRunsJoiningEmptyRowsAndWindowedScanParity() {
        func row(_ author: Int64, short: Bool = false) -> Runs.Row {
            .init(author: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(author)), continuesNewer: short, isEmpty: false)
        }
        let breaker = Runs.Row(author: nil, continuesNewer: false, isEmpty: false)
        let empty = Runs.Row(author: nil, continuesNewer: false, isEmpty: true)

        let rows = [row(1), row(1, short: true), row(1, short: true), row(2), breaker, row(2), empty, row(2, short: true), row(3, short: true)]
        XCTAssertEqual(Runs.make(count: rows.count, covering: 0 ... rows.count - 1) { rows[$0] }.runs.map { [$0.newest, $0.oldest] }, [[0, 2], [3, 3], [5, 7], [8, 8]])
        let across = [row(1), empty, row(1, short: true)]
        XCTAssertEqual(Runs.make(count: across.count, covering: 0 ... 2) { across[$0] }.runs.map { [$0.newest, $0.oldest] }, [[0, 2]])
        XCTAssertTrue(Runs.make(count: 0, covering: 0 ... 0) { _ in XCTFail(); return breaker }.runs.isEmpty)

        var gen = SystemRandomNumberGenerator()
        for _ in 0 ..< 50 {
            let count = Int.random(in: 1 ... 120, using: &gen)
            let sample: [Runs.Row] = (0 ..< count).map { _ in
                switch Int.random(in: 0 ..< 10, using: &gen) {
                case 0: return breaker
                case 1: return empty
                default: return row(Int64.random(in: 1 ... 3, using: &gen), short: Bool.random(using: &gen))
                }
            }
            let full = Runs.make(count: count, covering: 0 ... count - 1) { sample[$0] }.runs
            let a = Int.random(in: 0 ..< count, using: &gen), b = Int.random(in: a ..< count, using: &gen)
            let windowed = Runs.make(count: count, covering: a ... b) { sample[$0] }
            XCTAssertTrue(windowed.covered.contains(a) && windowed.covered.contains(b))
            XCTAssertEqual(windowed.runs, full.filter { $0.oldest >= windowed.covered.lowerBound && $0.newest <= windowed.covered.upperBound })
            for run in full where run.newest <= b && run.oldest >= a { XCTAssertTrue(windowed.runs.contains(run)) }
        }
    }
}
