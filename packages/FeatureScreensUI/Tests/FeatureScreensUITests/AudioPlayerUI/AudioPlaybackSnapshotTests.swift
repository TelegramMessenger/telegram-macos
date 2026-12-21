import LoomCore
import RangeSet
import TelegramMedia
import XCTest
@testable import FeatureScreensUI

final class AudioPlaybackSnapshotTests: XCTestCase {
    private let timing = AudioPlaybackTiming(generationTimestamp: 100, timestamp: 10, baseRate: 1, seekId: 3)
    private func snap(_ state: APState, songDuration: Double? = nil, controllerPlaying: Bool = true, timing: AudioPlaybackTiming? = nil) -> AudioPlaybackSnapshot {
        AudioPlaybackSnapshot(state: state, songDuration: songDuration, controllerPlaying: controllerPlaying, timing: timing ?? self.timing)
    }

    func testSnapshotStateClampingTimesAndClock() throws {
        let playing = snap(.playing(current: 10.75, duration: 60.9, progress: 0.25)), paused = snap(.paused(current: 30, duration: 60, progress: 0.5))
        XCTAssertTrue(playing.progress == 0.25 && playing.played == 10 && playing.remaining == 50 && playing.playing && !playing.fetching && paused.progress == 0.5 && paused.played == 30 && paused.remaining == 30 && !paused.playing)
        for p in [Double.nan, .infinity, -.infinity, -2] { XCTAssertEqual(snap(.playing(current: 10, duration: 60, progress: p)).progress, 0) }
        XCTAssertEqual(snap(.paused(current: 10, duration: 60, progress: 2)).progress, 1)
        for (f, exp) in [(-1 as Float, 0.0), (2, 1.0), (.nan, 0.0), (.infinity, 0.0), (-.infinity, 0.0)] { XCTAssertEqual(snap(.fetching(f)).progress, exp) }
        let fetching = snap(.fetching(0.4))
        XCTAssertTrue(fetching.fetching && fetching.progress == Double(Float(0.4)) && fetching.clock == nil)
        for c in [Double.nan, .infinity, -.infinity] { let v = snap(.playing(current: c, duration: 60, progress: 0.2)); XCTAssertTrue(v.played == nil && v.remaining == nil) }
        for d in [Double.nan, .infinity, -.infinity, -1] { let v = snap(.playing(current: 10, duration: d, progress: 0.2)); XCTAssertTrue(v.played == 10 && v.remaining == nil) }
        for c in [Double.greatestFiniteMagnitude, Double(Int.max)] { let v = snap(.playing(current: c, duration: c, progress: 1)); XCTAssertTrue(v.played == nil && v.remaining == 0) }
        let neg = snap(.playing(current: -10, duration: 60, progress: 0)), past = snap(.playing(current: 200, duration: 100, progress: 2))
        XCTAssertTrue(neg.played == 0 && neg.remaining == 60 && past.played == 100 && past.remaining == 0 && past.progress == 1)
        for state in [APState.waiting, .stoped] { let v = snap(state, songDuration: 100); XCTAssertTrue(v.progress == 0 && v.played == 0 && v.remaining == 100 && !v.playing && v.clock == nil) }

        let clock = try XCTUnwrap(snap(.playing(current: 10, duration: 60, progress: 0.2)).clock)
        XCTAssertEqual(clock, AudioPlaybackClock(duration: 60, begin: 100, offset: 10, speed: 1, seek: 3))
        XCTAssertEqual(clock.value, .record(["duration": .double(60), "begin": .double(100), "offset": .double(10), "speed": .double(1), "seek": .int(3)]))
        for nilCase in [
            snap(.paused(current: 10, duration: 60, progress: 0.2)), snap(.playing(current: 10, duration: 60, progress: 0.2), controllerPlaying: false),
            snap(.playing(current: 10, duration: 60, progress: 0.2), timing: .init(generationTimestamp: 0, timestamp: 10, baseRate: 1, seekId: 0)),
            snap(.playing(current: 10, duration: 60, progress: 0.2), timing: .init(generationTimestamp: 100, timestamp: 10, baseRate: 0, seekId: 0)),
            snap(.playing(current: 10, duration: 60, progress: 0.2), timing: .init(generationTimestamp: 100, timestamp: .nan, baseRate: 1, seekId: 0)),
        ] { XCTAssertNil(nilCase.clock) }
        XCTAssertEqual(snap(.playing(current: 10, duration: 60, progress: 0.2), timing: .init(generationTimestamp: 50, timestamp: 12, baseRate: 1.5, seekId: 9)).clock, AudioPlaybackClock(duration: 60, begin: 50, offset: 12, speed: 1.5, seek: 9))
        let fb = snap(.playing(current: 10, duration: 0, progress: 0), songDuration: 90)
        XCTAssertTrue(fb.clock?.duration == 90 && fb.remaining == 80 && snap(.playing(current: 10, duration: 60, progress: 0), songDuration: 90).clock?.duration == 60)
    }

    func testClockContinuityFiltersTransportAndBuffering() throws {
        let c0 = AudioPlaybackClock(duration: 180, begin: 100, offset: 10, speed: 1, seek: 1)
        XCTAssertTrue(AudioPlaybackClock(duration: 180, begin: 100.1, offset: 10.1, speed: 1, seek: 1).continues(c0))
        XCTAssertFalse(AudioPlaybackClock(duration: 180, begin: 100.1, offset: 10.4, speed: 1, seek: 1).continues(c0))
        XCTAssertFalse(AudioPlaybackClock(duration: 180, begin: 100.1, offset: 10.1, speed: 1, seek: 2).continues(c0))
        XCTAssertFalse(AudioPlaybackClock(duration: 180, begin: 100.1, offset: 10.1, speed: 1.5, seek: 1).continues(c0))

        var bar = AudioPlayerBarPlaybackFilter(), emitted = 0, clockUpdates = 0
        for step in 0 ..< 600 {
            let t = Double(step) * 0.1
            let s = snap(.playing(current: t, duration: 180, progress: t / 180), timing: .init(generationTimestamp: 100 + t, timestamp: t, baseRate: 1, seekId: 1))
            if let u = bar.next(animated: false, snapshot: s) { emitted += 1; if u.clock != nil { clockUpdates += 1 } }
        }
        XCTAssertTrue(clockUpdates == 1 && emitted == 34)
        let seek = snap(.playing(current: 90, duration: 180, progress: 0.5), timing: .init(generationTimestamp: 160, timestamp: 90, baseRate: 1, seekId: 2))
        XCTAssertEqual(try XCTUnwrap(bar.next(animated: false, snapshot: seek)).clock, .some(seek.clock))
        let paused = snap(.paused(current: 90, duration: 180, progress: 0.5), controllerPlaying: false, timing: .init(generationTimestamp: 160, timestamp: 90, baseRate: 1, seekId: 2))
        XCTAssertEqual(try XCTUnwrap(bar.next(animated: false, snapshot: paused)).clock, .some(nil))
        XCTAssertNil(bar.next(animated: false, snapshot: paused))

        var list = AudioPlaylistPlaybackFilter(), listEmitted = 0, firstClock: AudioPlaybackClock?
        func payload(_ trackId: String = "t1", _ played: Int?, _ remaining: Int?) -> AudioPlaylistPlaybackPayload {
            AudioPlaylistPlaybackPayload(trackId: trackId, stopped: false, playing: true, canPause: true, title: "Song", artist: "Artist", cover: "c1", profileCover: false, saveId: nil, volume: 1, ranges: [], played: played, remaining: remaining, previous: true, next: true, order: "normal", repeatMode: "none")
        }
        for step in 0 ..< 100 {
            let t = Double(step) * 0.1
            let s = snap(.playing(current: t, duration: 180, progress: t / 180), timing: .init(generationTimestamp: 200 + t, timestamp: t, baseRate: 1, seekId: 1))
            if let r = list.next(payload: payload("t1", s.played, s.remaining), snapshot: s) {
                listEmitted += 1; if firstClock == nil { firstClock = r.clock } else { XCTAssertEqual(r.clock, firstClock) }
            }
        }
        XCTAssertEqual(listEmitted, 20)
        let sought = snap(.playing(current: 45, duration: 180, progress: 0.25), timing: .init(generationTimestamp: 210, timestamp: 45, baseRate: 1, seekId: 2))
        XCTAssertEqual(try XCTUnwrap(list.next(payload: payload("t1", sought.played, sought.remaining), snapshot: sought)).clock, sought.clock)
        let next = snap(.playing(current: 0, duration: 180, progress: 0), timing: .init(generationTimestamp: 210.1, timestamp: 0, baseRate: 1, seekId: 2))
        XCTAssertEqual(try XCTUnwrap(list.next(payload: payload("t2", 0, 180), snapshot: next)).clock, next.clock)
        XCTAssertTrue(list.emitNull() && !list.emitNull())

        XCTAssertTrue(AudioTransportPlayback.sticker(for: .playing) == .playlist_play_pause && AudioTransportPlayback.sticker(for: .paused) == .playlist_pause_play && AudioTransportPlayback.sticker(for: .waiting) == nil && AudioTransportPlayback.sticker(for: .stopped) == nil)
        for (anim, isNew, cur, tot, exp) in [(false, true, 10, 60, Int32.max), (false, false, 0, 20, Int32.max), (true, true, 10, 60, 50), (true, false, 0, 20, 20)] as [(Bool, Bool, Int32, Int32, Int32)] {
            XCTAssertEqual(AudioTransportPlayback.startFrame(animated: anim, isNewSticker: isNew, currentFrame: cur, totalFrames: tot), exp)
        }
        var ranges = RangeSet<Int64>(); ranges.insert(contentsOf: 0 ..< 20); ranges.insert(contentsOf: 60 ..< 80)
        XCTAssertEqual(audioPlayerBufferingValues(ranges, size: 100), [.list([.double(0), .double(0.2)]), .list([.double(0.6), .double(0.8)])])
        for (r, size) in [(RangeSet<Int64>(), 100), (RangeSet(0 ..< 40), 0), (RangeSet(0 ..< 40), -1), (RangeSet(0 ..< 100), 100)] { XCTAssertEqual(audioPlayerBufferingValues(r, size: Int64(size)), []) }
        XCTAssertTrue(audioPlayerBufferingRanges(RangeSet(Int64.min ..< 40), size: 100) == [0 ..< 0.4] && audioPlayerBufferingRanges(RangeSet(60 ..< Int64.max), size: 100) == [0.6 ..< 1] && audioPlayerBufferingRanges(RangeSet(Int64.min ..< Int64.max), size: 100).isEmpty && audioPlayerBufferingRanges(RangeSet(101 ..< Int64.max), size: 100).isEmpty)
        XCTAssertTrue(isMusicPlaybackControllerType(APChatMusicController.self) && isMusicPlaybackControllerType(APProfileSavedController.self) && !isMusicPlaybackControllerType(APChatController.self))
    }
}
