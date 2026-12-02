import XCTest
import Postbox
import TelegramCore
@testable import ChatUI

final class ChatFloatingAvatarGeometryTests: XCTestCase {
    private typealias Geometry = ChatFloatingAvatarGeometry
    private typealias Span = ChatFloatingAvatarGeometry.Span

    private static func referenceGlideKeyframes(top: CGFloat, bottom: CGFloat, line: CGFloat, offset: CGFloat, times pathTimes: [CFTimeInterval], offsets pathOffsets: [CGFloat]) -> (times: [CFTimeInterval], values: [CGFloat]) {
        let size = Geometry.size
        func avatarBottom(_ viewportTop: CGFloat) -> CGFloat {
            min(bottom, max(top + size, viewportTop + line))
        }
        let base = avatarBottom(offset)
        let cuts = [top + size - line, bottom - line]
        var times: [CFTimeInterval] = []
        var values: [CGFloat] = []
        for (index, time) in pathTimes.enumerated() {
            let viewportTop = offset + pathOffsets[index]
            if index > 0 {
                let previousTop = offset + pathOffsets[index - 1]
                let previousTime = pathTimes[index - 1]
                let crossings = cuts.compactMap { cut -> CGFloat? in
                    (previousTop - cut) * (viewportTop - cut) < 0 ? (cut - previousTop) / (viewportTop - previousTop) : nil
                }.sorted()
                for progress in crossings {
                    times.append(previousTime + (time - previousTime) * Double(progress))
                    values.append(avatarBottom(previousTop + (viewportTop - previousTop) * progress) - base)
                }
            }
            times.append(time)
            values.append(avatarBottom(viewportTop) - base)
        }
        return (times, values)
    }

    func testGlideKeyframesMatchTheReferenceExactly() {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        func pick(_ range: ClosedRange<Double>) -> CGFloat {
            CGFloat(range.lowerBound + (range.upperBound - range.lowerBound) * next())
        }
        var crossingsSeen = 0
        for round in 0 ..< 5000 {
            let top = round % 7 == 0 ? 100 : pick(0 ... 2000)
            let bottom = top + (round % 11 == 0 ? Geometry.size / 2 : pick(0 ... 1500))
            let line = round % 5 == 0 ? 400 : pick(0 ... 800)
            let offset = pick(-500 ... 3000)
            let count = 1 + Int(next() * 60)
            var times: [CFTimeInterval] = []
            var offsets: [CGFloat] = []
            var t = 1000 + next()
            var y: CGFloat = 0
            for step in 0 ..< count {
                times.append(t)
                offsets.append(y)
                t += 1.0 / 240 + next() / 15
                if round % 13 == 0, step % 3 == 0 {
                    y = (top + Geometry.size - line) - offset
                } else if round % 17 == 0, step % 4 == 1 {
                    y = (bottom - line) - offset
                } else {
                    y += pick(-120 ... 400) * (round % 3 == 0 ? -1 : 1)
                }
            }
            let expected = Self.referenceGlideKeyframes(top: top, bottom: bottom, line: line, offset: offset, times: times, offsets: offsets)
            let actual = Geometry.glideKeyframes(top: top, bottom: bottom, line: line, offset: offset, times: times, offsets: offsets)
            XCTAssertEqual(actual.times, expected.times, "round \(round)")
            XCTAssertEqual(actual.values, expected.values, "round \(round)")
            crossingsSeen += expected.times.count - times.count
            if actual.times != expected.times || actual.values != expected.values { return }
        }
        XCTAssertGreaterThan(crossingsSeen, 1000)
    }

    func testGlideKeyframesOrderTwoCrossingsInOneStep() {
        let keyframes = Geometry.glideKeyframes(top: 100, bottom: 400, line: 50, offset: 0, times: [0, 1], offsets: [0, 500])
        let reference = Self.referenceGlideKeyframes(top: 100, bottom: 400, line: 50, offset: 0, times: [0, 1], offsets: [0, 500])
        XCTAssertEqual(keyframes.times.count, 4)
        XCTAssertEqual(keyframes.times, reference.times)
        XCTAssertEqual(keyframes.values, reference.values)
        XCTAssertEqual(keyframes.times, keyframes.times.sorted())
    }

    func testAvatarFollowsRunBottomAboveTheLine() {
        let span = Span(top: 100, bottom: 300, line: 500)
        XCTAssertEqual(Geometry.bottom(span), 300)
        XCTAssertFalse(Geometry.isPinned(span))
    }

    func testAvatarPinsToTheLineInsideTheRun() {
        let span = Span(top: 100, bottom: 900, line: 500)
        XCTAssertEqual(Geometry.bottom(span), 500)
        XCTAssertTrue(Geometry.isPinned(span))
    }

    func testAvatarStopsAtRunTopBelowTheLine() {
        let span = Span(top: 600, bottom: 900, line: 500)
        XCTAssertEqual(Geometry.bottom(span), 600 + Geometry.size)
        XCTAssertFalse(Geometry.isPinned(span))
    }

    func testShortRunKeepsTheAvatarAtItsBottom() {
        let span = Span(top: 480, bottom: 500, line: 490)
        XCTAssertEqual(Geometry.bottom(span), 500)
        XCTAssertFalse(Geometry.isPinned(span))
    }

    func testPathMatchesTheRuleAtEveryProgress() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 2_000 {
            let start = randomSpan(&generator)
            let end = randomSpan(&generator)
            let path = Geometry.path(from: start, to: end)
            XCTAssertEqual(path.first?.progress, 0)
            XCTAssertEqual(path.last?.progress, 1)
            XCTAssertEqual(path.last?.offset ?? .nan, 0, accuracy: 0.0001)
            for step in 0 ... 100 {
                let progress = CGFloat(step) / 100
                let expected = Geometry.bottom(start.interpolated(to: end, progress: progress)) - Geometry.bottom(end)
                XCTAssertEqual(interpolate(path, at: progress), expected, accuracy: 0.001, "\(start) → \(end) at \(progress)")
            }
        }
    }

    func testThresholdsBoundThePinnedState() {
        let line: CGFloat = 740
        let top: CGFloat = 1_000
        let bottom: CGFloat = 1_600
        let thresholds = Geometry.thresholds(top: top, bottom: bottom, line: line)
        var previous: Bool?
        var changes = 0
        for offset in stride(from: CGFloat(-400), through: 2_400, by: 1) {
            let pinned = Geometry.isPinned(Span(top: top - offset, bottom: bottom - offset, line: line))
            if let previous, previous != pinned {
                changes += 1
                XCTAssertTrue(thresholds.contains { abs($0 - offset) <= 1 }, "pinned state changed at \(offset) outside \(thresholds)")
            }
            previous = pinned
        }
        XCTAssertEqual(changes, 2)
    }

    func testRunsTooShortToPinHaveNoThresholds() {
        XCTAssertTrue(Geometry.thresholds(top: 100, bottom: 100 + Geometry.size, line: 500).isEmpty)
        for offset in stride(from: CGFloat(-600), through: 600, by: 1) {
            XCTAssertFalse(Geometry.isPinned(Span(top: 100 - offset, bottom: 100 + Geometry.size - offset, line: 500)))
        }
    }

    func testRunsJoinShortRowsOfOneAuthor() {
        let rows = [row(1), row(1, short: true), row(1, short: true), row(2), breaker(), row(2), empty(), row(2, short: true), row(3, short: true)]
        let runs = Runs.make(count: rows.count, covering: 0 ... rows.count - 1) { rows[$0] }.runs
        XCTAssertEqual(runs.map { [$0.newest, $0.oldest] }, [[0, 2], [3, 3], [5, 7], [8, 8]])
    }

    func testRunsAcrossAnEmptyRowStayOneRun() {
        let rows = [row(1), empty(), row(1, short: true)]
        let runs = Runs.make(count: rows.count, covering: 0 ... 2) { rows[$0] }.runs
        XCTAssertEqual(runs.map { [$0.newest, $0.oldest] }, [[0, 2]])
    }

    func testWindowedRunsMatchTheFullScan() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 500 {
            let count = Int.random(in: 1 ... 120, using: &generator)
            let rows: [Runs.Row] = (0 ..< count).map { _ in
                switch Int.random(in: 0 ..< 10, using: &generator) {
                case 0: return breaker()
                case 1: return empty()
                default: return row(Int64.random(in: 1 ... 3, using: &generator), short: Bool.random(using: &generator))
                }
            }
            let full = Runs.make(count: count, covering: 0 ... count - 1) { rows[$0] }.runs
            let a = Int.random(in: 0 ..< count, using: &generator)
            let b = Int.random(in: a ..< count, using: &generator)
            let windowed = Runs.make(count: count, covering: a ... b) { rows[$0] }
            XCTAssertTrue(windowed.covered.contains(a) && windowed.covered.contains(b))
            let expected = full.filter { $0.oldest >= windowed.covered.lowerBound && $0.newest <= windowed.covered.upperBound }
            XCTAssertEqual(windowed.runs, expected)
            for run in full where run.newest <= b && run.oldest >= a {
                XCTAssertTrue(windowed.runs.contains(run), "\(run) cut by window \(a)…\(b) covered \(windowed.covered)")
            }
        }
    }

    private typealias Runs = ChatFloatingAvatarRuns

    private func row(_ author: Int64, short: Bool = false) -> Runs.Row {
        Runs.Row(author: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(author)), continuesNewer: short, isEmpty: false)
    }

    private func breaker() -> Runs.Row {
        Runs.Row(author: nil, continuesNewer: false, isEmpty: false)
    }

    private func empty() -> Runs.Row {
        Runs.Row(author: nil, continuesNewer: false, isEmpty: true)
    }

    private func randomSpan(_ generator: inout SystemRandomNumberGenerator) -> Span {
        let top = CGFloat.random(in: -400 ... 900, using: &generator)
        let bottom = top + CGFloat.random(in: 10 ... 900, using: &generator)
        return Span(top: top, bottom: bottom, line: CGFloat.random(in: 300 ... 900, using: &generator))
    }

    private func interpolate(_ path: [(progress: CGFloat, offset: CGFloat)], at progress: CGFloat) -> CGFloat {
        for index in 1 ..< path.count where progress <= path[index].progress {
            let a = path[index - 1], b = path[index]
            let span = b.progress - a.progress
            guard span > 0 else { return b.offset }
            return a.offset + (b.offset - a.offset) * (progress - a.progress) / span
        }
        return path.last?.offset ?? 0
    }
}
