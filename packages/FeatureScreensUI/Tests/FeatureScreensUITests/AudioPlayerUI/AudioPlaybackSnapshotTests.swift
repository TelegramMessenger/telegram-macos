import LoomCore
import LoomTelegram
import RangeSet
import TelegramMedia
import XCTest
@testable import FeatureScreensUI

final class AudioPlaybackSnapshotTests: XCTestCase {
    private let timing = AudioPlaybackTiming(generationTimestamp: 100, timestamp: 10, baseRate: 1, seekId: 3)
    private func snap(_ state: APState, songDuration: Double? = nil, controllerPlaying: Bool = true, timing: AudioPlaybackTiming? = nil) -> AudioTimelineFacts {
        AudioTimelineFacts(state: state, songDuration: songDuration, controllerPlaying: controllerPlaying, timing: timing ?? self.timing)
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
        XCTAssertEqual(try LoomValueEncoder.encode(clock), .record(["duration": .double(60), "begin": .double(100), "offset": .double(10), "speed": .double(1), "seek": .int(3)]))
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

        func facts(_ timeline: AudioTimelineFacts, id: String = "t1") -> AudioPlaybackFacts {
            AudioPlaybackFacts(track: AudioTrackFacts(trackId: id, title: "Song", artist: "Artist", cover: nil, saveId: nil, profileCover: false, voice: false, roundVideo: false, music: true, hasList: true, canOpen: true, sentAt: 5, stopped: false, canPause: true, previous: true, next: false, canRepeat: true, order: "normal", repeat: "none", rate: 1.5, volume: 1), timeline: timeline, animated: true)
        }
        var filter = AudioPlaybackFilter(), clocks: [AudioPlaybackClock?] = []
        for step in 0 ..< 600 {
            let t = Double(step) * 0.1
            let s = snap(.playing(current: t, duration: 180, progress: t / 180), timing: .init(generationTimestamp: 100 + t, timestamp: t, baseRate: 1, seekId: 1))
            if let next = filter.next(facts(s)) { clocks.append(next.timeline.clock) }
        }
        XCTAssertTrue(clocks.count == 120 && Set(clocks.map { $0?.begin }) == [100])
        let seek = snap(.playing(current: 90, duration: 180, progress: 0.5), timing: .init(generationTimestamp: 160, timestamp: 90, baseRate: 1, seekId: 2))
        XCTAssertEqual(filter.next(facts(seek))?.timeline.clock, seek.clock)
        let paused = snap(.paused(current: 90, duration: 180, progress: 0.5), controllerPlaying: false)
        XCTAssertTrue(filter.next(facts(paused)) == facts(paused) && filter.next(facts(paused)) == nil)
        XCTAssertEqual(filter.next(facts(seek, id: "t2"))?.timeline.clock, seek.clock)
        filter.reset()
        XCTAssertNotNil(filter.next(facts(seek, id: "t2")))
        guard case let .record(record) = facts(seek).loomValue, case let .record(track)? = record["track"], case let .record(timeline)? = record["timeline"] else { return XCTFail() }
        XCTAssertTrue(track["repeat"] == .string("none") && track["rate"] == .double(1.5) && track["cover"] == nil && track["sentAt"] == .int(5) && timeline["duration"] == .double(180) && timeline["played"] == .int(90) && timeline["ranges"] == .list([]))
        XCTAssertEqual([snap(.fetching(0.4), songDuration: 90), snap(.paused(current: 0, duration: .nan, progress: 0))].map(\.duration), [0, 0])

        XCTAssertTrue(AudioTransportPlayback.sticker(for: .playing) == .playlist_play_pause && AudioTransportPlayback.sticker(for: .paused) == .playlist_pause_play && AudioTransportPlayback.sticker(for: .waiting) == nil && AudioTransportPlayback.sticker(for: .stopped) == nil)
        for (anim, isNew, cur, tot, exp) in [(false, true, 10, 60, Int32.max), (false, false, 0, 20, Int32.max), (true, true, 10, 60, 50), (true, false, 0, 20, 20)] as [(Bool, Bool, Int32, Int32, Int32)] {
            XCTAssertEqual(AudioTransportPlayback.startFrame(animated: anim, isNewSticker: isNew, currentFrame: cur, totalFrames: tot), exp)
        }
        var ranges = RangeSet<Int64>(); ranges.insert(contentsOf: 0 ..< 20); ranges.insert(contentsOf: 60 ..< 80)
        XCTAssertEqual(audioPlayerBufferingRanges(ranges, size: 100), [[0, 0.2], [0.6, 0.8]])
        for (r, size) in [(RangeSet<Int64>(), 100), (RangeSet(0 ..< 40), 0), (RangeSet(0 ..< 40), -1), (RangeSet(0 ..< 100), 100)] { XCTAssertEqual(audioPlayerBufferingRanges(r, size: Int64(size)), []) }
        XCTAssertTrue(audioPlayerBufferingRanges(RangeSet(Int64.min ..< 40), size: 100) == [[0, 0.4]] && audioPlayerBufferingRanges(RangeSet(60 ..< Int64.max), size: 100) == [[0.6, 1]] && audioPlayerBufferingRanges(RangeSet(Int64.min ..< Int64.max), size: 100).isEmpty && audioPlayerBufferingRanges(RangeSet(101 ..< Int64.max), size: 100).isEmpty)
        XCTAssertTrue(isMusicPlaybackControllerType(APChatMusicController.self) && isMusicPlaybackControllerType(APProfileSavedController.self) && !isMusicPlaybackControllerType(APChatController.self))
    }
}
