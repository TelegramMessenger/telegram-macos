import XCTest
import AudioPlayerCore
import LoomCore
import RangeSet
@testable import AudioPlayerUI

final class AudioPlaybackSnapshotTests: XCTestCase {
    private let timing = AudioPlaybackTiming(generationTimestamp: 100, timestamp: 10, baseRate: 1, seekId: 3)

    private func snapshot(_ state: APState, songDuration: Double? = nil, controllerPlaying: Bool = true, timing: AudioPlaybackTiming? = nil) -> AudioPlaybackSnapshot {
        AudioPlaybackSnapshot(state: state, songDuration: songDuration, controllerPlaying: controllerPlaying, timing: timing ?? self.timing)
    }

    func testPlayingStatePublishesProgressAndWholeSeconds() {
        let value = snapshot(.playing(current: 10.75, duration: 60.9, progress: 0.25))
        XCTAssertEqual(value.progress, 0.25)
        XCTAssertEqual(value.played, 10)
        XCTAssertEqual(value.remaining, 50)
        XCTAssertTrue(value.playing)
        XCTAssertFalse(value.fetching)
        let paused = snapshot(.paused(current: 30, duration: 60, progress: 0.5))
        XCTAssertEqual(paused.progress, 0.5)
        XCTAssertEqual(paused.played, 30)
        XCTAssertEqual(paused.remaining, 30)
        XCTAssertFalse(paused.playing)
    }

    func testProgressIsClampedAndNonFiniteBecomesZero() {
        for progress in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(snapshot(.playing(current: 10, duration: 60, progress: progress)).progress, 0)
        }
        XCTAssertEqual(snapshot(.playing(current: 10, duration: 60, progress: -2)).progress, 0)
        XCTAssertEqual(snapshot(.paused(current: 10, duration: 60, progress: 2)).progress, 1)
        XCTAssertEqual(snapshot(.fetching(-1)).progress, 0)
        XCTAssertEqual(snapshot(.fetching(2)).progress, 1)
        for fraction in [Float.nan, .infinity, -.infinity] {
            XCTAssertEqual(snapshot(.fetching(fraction)).progress, 0)
        }
    }

    func testFetchingMarksTheSnapshotAndNothingElse() {
        let value = snapshot(.fetching(0.4))
        XCTAssertTrue(value.fetching)
        XCTAssertEqual(value.progress, Double(Float(0.4)))
        XCTAssertNil(value.clock)
        XCTAssertFalse(snapshot(.playing(current: 1, duration: 2, progress: 0.5)).fetching)
    }

    func testTimesAreOmittedForInvalidCurrentAndDuration() {
        for current in [Double.nan, .infinity, -.infinity] {
            let value = snapshot(.playing(current: current, duration: 60, progress: 0.2))
            XCTAssertNil(value.played)
            XCTAssertNil(value.remaining)
        }
        for duration in [Double.nan, .infinity, -.infinity, -1] {
            let value = snapshot(.playing(current: 10, duration: duration, progress: 0.2))
            XCTAssertEqual(value.played, 10)
            XCTAssertNil(value.remaining)
        }
    }

    func testHugeAndNegativeTimesStayInRange() {
        for current in [Double.greatestFiniteMagnitude, Double(Int.max)] {
            let value = snapshot(.playing(current: current, duration: current, progress: 1))
            XCTAssertNil(value.played)
            XCTAssertEqual(value.remaining, 0)
        }
        let negative = snapshot(.playing(current: -10, duration: 60, progress: 0))
        XCTAssertEqual(negative.played, 0)
        XCTAssertEqual(negative.remaining, 60)
        let past = snapshot(.playing(current: 200, duration: 100, progress: 2))
        XCTAssertEqual(past.played, 100)
        XCTAssertEqual(past.remaining, 0)
        XCTAssertEqual(past.progress, 1)
    }

    func testWaitingAndStoppedReset() {
        for state in [APState.waiting, .stoped] {
            let value = snapshot(state, songDuration: 100)
            XCTAssertEqual(value.progress, 0)
            XCTAssertEqual(value.played, 0)
            XCTAssertEqual(value.remaining, 100)
            XCTAssertFalse(value.playing)
            XCTAssertNil(value.clock)
        }
    }

    func testClockRunsOnlyWhileTheControllerAndSongPlay() throws {
        let value = snapshot(.playing(current: 10, duration: 60, progress: 0.2))
        let clock = try XCTUnwrap(value.clock)
        XCTAssertEqual(clock, AudioPlaybackClock(duration: 60, begin: 100, offset: 10, speed: 1, seek: 3))
        XCTAssertEqual(clock.value, .record(["duration": .double(60), "begin": .double(100), "offset": .double(10), "speed": .double(1), "seek": .int(3)]))
        XCTAssertNil(snapshot(.paused(current: 10, duration: 60, progress: 0.2)).clock)
        XCTAssertNil(snapshot(.playing(current: 10, duration: 60, progress: 0.2), controllerPlaying: false).clock)
        XCTAssertNil(snapshot(.playing(current: 10, duration: 60, progress: 0.2), timing: AudioPlaybackTiming(generationTimestamp: 0, timestamp: 10, baseRate: 1, seekId: 0)).clock)
        XCTAssertNil(snapshot(.playing(current: 10, duration: 60, progress: 0.2), timing: AudioPlaybackTiming(generationTimestamp: 100, timestamp: 10, baseRate: 0, seekId: 0)).clock)
        XCTAssertNil(snapshot(.playing(current: 10, duration: 60, progress: 0.2), timing: AudioPlaybackTiming(generationTimestamp: 100, timestamp: .nan, baseRate: 1, seekId: 0)).clock)
    }

    func testClockFollowsPlaybackRate() {
        let fast = snapshot(.playing(current: 10, duration: 60, progress: 0.2), timing: AudioPlaybackTiming(generationTimestamp: 50, timestamp: 12, baseRate: 1.5, seekId: 9))
        XCTAssertEqual(fast.clock, AudioPlaybackClock(duration: 60, begin: 50, offset: 12, speed: 1.5, seek: 9))
    }

    func testSongDurationFillsInUntilThePlayerReportsOne() {
        let value = snapshot(.playing(current: 10, duration: 0, progress: 0), songDuration: 90)
        XCTAssertEqual(value.duration, 90)
        XCTAssertEqual(value.remaining, 80)
        XCTAssertEqual(snapshot(.playing(current: 10, duration: 60, progress: 0), songDuration: 90).duration, 60)
    }
}

final class AudioPlayerBarFormatTests: XCTestCase {
    func testDurationUsesMinutesAndHours() {
        XCTAssertEqual(AudioPlayerBarFormat.duration(0), "0:00")
        XCTAssertEqual(AudioPlayerBarFormat.duration(5.9), "0:05")
        XCTAssertEqual(AudioPlayerBarFormat.duration(65), "1:05")
        XCTAssertEqual(AudioPlayerBarFormat.duration(3600), "1:00:00")
        XCTAssertEqual(AudioPlayerBarFormat.duration(3725), "1:02:05")
    }

    func testDurationIsSafeForInvalidValues() {
        XCTAssertEqual(AudioPlayerBarFormat.duration(.nan), "0:00")
        XCTAssertEqual(AudioPlayerBarFormat.duration(.infinity), "0:00")
        XCTAssertEqual(AudioPlayerBarFormat.duration(-5), "0:00")
        XCTAssertFalse(AudioPlayerBarFormat.duration(Double.greatestFiniteMagnitude).isEmpty)
    }

    func testTooltipShowsHoveredTimeAndTotal() throws {
        let parts = try XCTUnwrap(AudioPlayerBarFormat.tooltip(duration: 200, fraction: 0.5))
        XCTAssertEqual(parts.current, "1:40")
        XCTAssertEqual(parts.total, "3:20")
        XCTAssertEqual(AudioPlayerBarFormat.tooltip(duration: 200, fraction: 2)?.current, "3:20")
        XCTAssertEqual(AudioPlayerBarFormat.tooltip(duration: 200, fraction: -1)?.current, "0:00")
        XCTAssertNil(AudioPlayerBarFormat.tooltip(duration: 0, fraction: 0.5))
        XCTAssertNil(AudioPlayerBarFormat.tooltip(duration: .nan, fraction: 0.5))
        XCTAssertNil(AudioPlayerBarFormat.tooltip(duration: 100, fraction: .nan))
    }
}

final class AudioPlayerBarGeometryTests: XCTestCase {
    func testCollapsedGeometry() {
        let geometry = AudioPlayerBarGeometry(size: CGSize(width: 524, height: 52), expansion: 0)
        XCTAssertEqual(geometry.width, 500)
        XCTAssertEqual(geometry.height, 40)
        XCTAssertEqual(geometry.thickness, 2)
        XCTAssertEqual(geometry.lineHeight, 2)
        XCTAssertEqual(geometry.lineY, 38)
        XCTAssertEqual(geometry.progressRect, CGRect(x: 32, y: 50, width: 460, height: 2))
    }

    func testExpandedGeometry() {
        let geometry = AudioPlayerBarGeometry(size: CGSize(width: 524, height: 66), expansion: 1)
        XCTAssertEqual(geometry.height, 54)
        XCTAssertEqual(geometry.thickness, 6)
        XCTAssertEqual(geometry.lineHeight, 22)
        XCTAssertEqual(geometry.lineY, 32)
        XCTAssertEqual(geometry.progressRect, CGRect(x: 32, y: 44, width: 460, height: 22))
        XCTAssertEqual(geometry.value, .record([
            "width": .double(500), "height": .double(54), "lineY": .double(32), "lineHeight": .double(22), "thickness": .double(6), "expansion": .double(1)
        ]))
    }

    func testHeaderHeightFollowsExpansion() {
        XCTAssertEqual(AudioPlayerBarGeometry.headerHeight(expansion: 0), 52)
        XCTAssertEqual(AudioPlayerBarGeometry.headerHeight(expansion: 0.5), 59)
        XCTAssertEqual(AudioPlayerBarGeometry.headerHeight(expansion: 1), 66)
        XCTAssertEqual(AudioPlayerBarGeometry.headerHeight(expansion: 4), 66)
        XCTAssertEqual(AudioPlayerBarGeometry.headerHeight(expansion: -1), 52)
    }

    func testNarrowWidthNeverGoesNegative() {
        let geometry = AudioPlayerBarGeometry(size: CGSize(width: 10, height: 52), expansion: 0)
        XCTAssertEqual(geometry.width, 0)
        XCTAssertEqual(geometry.progressRect.width, 0)
    }
}

final class AudioTransportPlaybackTests: XCTestCase {
    func testStatusPicksTheMorphAnimation() {
        XCTAssertEqual(AudioTransportPlayback.sticker(for: .playing), .playlist_play_pause)
        XCTAssertEqual(AudioTransportPlayback.sticker(for: .paused), .playlist_pause_play)
        XCTAssertNil(AudioTransportPlayback.sticker(for: .waiting))
        XCTAssertNil(AudioTransportPlayback.sticker(for: .stopped))
    }

    func testUnanimatedChangeJumpsToTheLastFrame() {
        XCTAssertEqual(AudioTransportPlayback.startFrame(animated: false, isNewSticker: true, currentFrame: 10, totalFrames: 60), .max)
        XCTAssertEqual(AudioTransportPlayback.startFrame(animated: false, isNewSticker: false, currentFrame: 0, totalFrames: 20), .max)
    }

    func testAnimatedChangeResumesFromTheMirroredFrame() {
        XCTAssertEqual(AudioTransportPlayback.startFrame(animated: true, isNewSticker: true, currentFrame: 10, totalFrames: 60), 50)
        XCTAssertEqual(AudioTransportPlayback.startFrame(animated: true, isNewSticker: false, currentFrame: 0, totalFrames: 20), 20)
    }
}

final class AudioPlayerBufferingTests: XCTestCase {
    func testRangesBecomeLoomPairs() {
        var ranges = RangeSet<Int64>()
        ranges.insert(contentsOf: 0 ..< 20)
        ranges.insert(contentsOf: 60 ..< 80)
        XCTAssertEqual(audioPlayerBufferingValues(ranges, size: 100), [
            .list([.double(0), .double(0.2)]), .list([.double(0.6), .double(0.8)])
        ])
    }

    func testEmptyUnknownSizeAndFullResourceHaveNoOverlay() {
        XCTAssertEqual(audioPlayerBufferingValues(RangeSet(), size: 100), [])
        XCTAssertEqual(audioPlayerBufferingValues(RangeSet(0 ..< 40), size: 0), [])
        XCTAssertEqual(audioPlayerBufferingValues(RangeSet(0 ..< 40), size: -1), [])
        XCTAssertEqual(audioPlayerBufferingValues(RangeSet(0 ..< 100), size: 100), [])
    }

    func testOutOfBoundsRangesAreClipped() {
        XCTAssertEqual(audioPlayerBufferingRanges(RangeSet(Int64.min ..< 40), size: 100), [0 ..< 0.4])
        XCTAssertEqual(audioPlayerBufferingRanges(RangeSet(60 ..< Int64.max), size: 100), [0.6 ..< 1])
        XCTAssertEqual(audioPlayerBufferingRanges(RangeSet(Int64.min ..< Int64.max), size: 100), [])
        XCTAssertEqual(audioPlayerBufferingRanges(RangeSet(101 ..< Int64.max), size: 100), [])
    }
}
