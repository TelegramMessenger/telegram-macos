import Foundation
import PlatformServices
import XCTest

final class PlatformSampleRulesTests: XCTestCase {
    func testPrerollKeepsThePictureThatCoversTheSeekTime() {
        func preroll(before: Double, seekingVideo: Bool, isPicture: Bool = true) -> Bool {
            PlatformSampleRules.isPreroll(start: 1, before: before, seekingVideo: seekingVideo, isPicture: { isPicture }, end: { 1.1 })
        }
        XCTAssertFalse(preroll(before: 1, seekingVideo: false))
        XCTAssertTrue(preroll(before: 1.05, seekingVideo: false))
        XCTAssertFalse(preroll(before: 1.05, seekingVideo: true))
        XCTAssertTrue(preroll(before: 1.2, seekingVideo: true))
        XCTAssertTrue(preroll(before: 1.05, seekingVideo: true, isPicture: false))
    }

    func testSoundIsTrimmedAtTheFirstSampleThatIsNotBeforeTheSeekTime() {
        func first(from: Double) -> Int? {
            PlatformSampleRules.audioAfterSeek(0, from: from, start: 1, end: { 2 }, count: { 10 },
                                               time: { 1 + Double($0) / 10 }, tail: { first, count in first + count == 10 ? first : -1 })
        }
        XCTAssertEqual(first(from: 1), 0)
        XCTAssertEqual(first(from: 1.05), 1)
        XCTAssertEqual(first(from: 1.5), 5)
        XCTAssertNil(first(from: 1.91))
        XCTAssertNil(first(from: 2))
        XCTAssertNil(first(from: 3))
    }

    func testTimesWithinTwoMillisecondsOfTheLastSoundAreJoined() {
        var continuity = PlatformAudioContinuity<Int64>()
        var placed: [Int64] = []
        func add(_ start: Int64, moves: Bool = true) {
            var time = start
            continuity.add(1000, sampleRate: 48000, at: start, expected: { first, samples, _ in first + samples },
                           seconds: { Double($1 - $0) / 48000 }, move: { due in
                guard moves else { return false }
                time = due
                return true
            })
            placed.append(time)
        }
        add(0)
        add(1090)
        add(2000)
        add(3100)
        add(4101)
        add(5190, moves: false)
        add(6200)
        continuity.reset()
        add(7250)
        XCTAssertEqual(placed, [0, 1000, 2000, 3100, 4100, 5190, 6190, 7250])
    }

    func testAContinuityThatRunsOutOfSamplesStartsAgain() {
        var continuity = PlatformAudioContinuity<Int64>()
        var runs: [[Int64]] = []
        for (start, samples) in [(0, Int64.max - 10), (100, 20), (200, 5)] as [(Int64, Int64)] {
            continuity.add(samples, sampleRate: 48000, at: start, expected: { anchor, total, _ in
                runs.append([anchor, total])
                return anchor
            }, seconds: { _, _ in 0 }, move: { _ in true })
        }
        XCTAssertEqual(runs, [[0, Int64.max - 10], [100, 20]])
    }
}
