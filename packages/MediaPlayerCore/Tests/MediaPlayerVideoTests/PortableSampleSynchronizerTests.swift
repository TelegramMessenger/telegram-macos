import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
@testable import MediaPlayerVideo
import PlatformServices
import XCTest

final class PortableSampleSynchronizerTests: XCTestCase {
    private func film(_ seconds: Double, soundSeconds: Double? = nil, audio: ((SampleTime) -> PlatformAudio)? = nil) -> SampleRig {
        let rig = SampleRig(audio: audio)
        rig.pictures.samples = SampleFilm.pictures(seconds: seconds)
        rig.sounds.samples = SampleFilm.sounds(seconds: soundSeconds ?? seconds)
        return rig
    }

    private func report(_ name: String, _ rig: SampleRig) {
        let late = rig.shown.map(\.late).max() ?? 0
        print(String(format: "%@: %d pictures, latest %.1f ms late, sound %.1f ms behind the clock at most and %.1f ms ahead, %d pictures held, sound fed %.2f s ahead", name,
                     rig.shown.count, late * 1000, rig.largestLead * 1000, rig.largestLag * 1000, rig.mostPicturesHeld, rig.mostSoundAhead))
    }

    private func assertContiguous(_ played: [Int], file: StaticString = #filePath, line: UInt = #line) {
        let breaks = zip(played, played.dropFirst()).filter { $1 != $0 + 1 }
        XCTAssertTrue(breaks.isEmpty, "sound jumps: \(breaks.prefix(4))", file: file, line: line)
    }

    private func assertSynced(_ rig: SampleRig, within tolerance: Double, frames: ClosedRange<Int>? = nil, file: StaticString = #filePath, line: UInt = #line) {
        assertContiguous(rig.device.played, file: file, line: line)
        XCTAssertEqual(rig.shown.map(\.number), Array(frames ?? 0 ... Int(rig.seconds * 30)), file: file, line: line)
        XCTAssertLessThan(max(rig.largestLead, rig.largestLag), tolerance, file: file, line: line)
    }

    func testAFilmWithoutASoundOutputPlaysAtItsSpeedAndShowsEveryPictureOnce() {
        let rig = film(3, audio: { _ in UnavailableAudio() })
        rig.start()
        rig.run(for: 3.2)
        XCTAssertEqual(rig.shown.map(\.number), Array(0 ..< 90))
        XCTAssertEqual(rig.seconds, 3.2, accuracy: 0.001)
        XCTAssertLessThan(rig.shown.map(\.late).max() ?? 1, 0.0051)
        XCTAssertEqual(rig.sounds.next, rig.sounds.samples.count)
        report("silent", rig)
    }

    func testSoundAndPicturesStayTogetherForAMinute() {
        for drift in [-0.003, 0, 0.003] {
            let rig = film(60)
            rig.device.drift = drift
            rig.start()
            rig.run(for: 60.5)
            XCTAssertEqual(rig.shown.map(\.number), Array(0 ..< 1800))
            assertContiguous(rig.device.played)
            XCTAssertEqual(rig.device.played.count, 60 * SampleFilm.rate)
            XCTAssertLessThan(rig.largestLead, 0.03)
            XCTAssertLessThan(rig.largestLag, 0.03)
            XCTAssertLessThan(rig.shown.map(\.late).max() ?? 1, 0.012)
            XCTAssertLessThanOrEqual(rig.mostPicturesHeld, 8)
            report("minute, device \(drift * 100) % off", rig)
        }
    }

    func testAChangedRateFromHalfToDoubleKeepsSoundAndPictures() {
        let rig = film(8)
        rig.start()
        rig.run(for: 1)
        for rate: Float in [2, 0.5, 1.5] {
            rig.player.setRate(rate, atSeconds: nil)
            XCTAssertEqual(rig.player.rate, rate)
            rig.run(for: 1)
        }
        XCTAssertEqual(rig.seconds, 5, accuracy: 0.05)
        assertSynced(rig, within: 0.05)
        report("rates 1, 2, 0.5, 1.5", rig)
    }

    func testAPauseHoldsTheTimeAndNothingIsLostAfterIt() {
        let rig = film(4)
        rig.start()
        rig.run(for: 1)
        rig.player.setRate(0, atSeconds: nil)
        rig.drain()
        let paused = rig.seconds, played = rig.device.played.count
        rig.run(for: 1)
        XCTAssertEqual(rig.seconds, paused)
        XCTAssertEqual(rig.device.played.count, played)
        XCTAssertEqual(rig.output?.isRunning, false)
        rig.player.setRate(1, atSeconds: nil)
        rig.run(for: 1)
        XCTAssertEqual(rig.seconds, paused + 1, accuracy: 0.02)
        assertSynced(rig, within: 0.03)
        report("pause", rig)
    }

    func testSeekingForwardAndBackStartsExactlyThere() {
        let rig = film(10)
        rig.start()
        rig.run(for: 1)
        for target in [6.0, 2.0, 8.0, 0.0] {
            rig.seek(to: target, rate: 0)
            rig.run(for: 0.2)
            XCTAssertEqual(rig.seconds, target)
            XCTAssertEqual(rig.level, Int(target * 30))
            rig.device.played = []
            rig.player.setRate(1, atSeconds: nil)
            rig.run(for: 1)
            XCTAssertEqual(rig.seconds, target + 1, accuracy: 0.02)
            XCTAssertEqual(rig.device.played.first, Int(target) * SampleFilm.rate)
            assertContiguous(rig.device.played)
            XCTAssertEqual(rig.shown.map(\.number), Array(Int(target * 30) ... Int(rig.seconds * 30)))
        }
        XCTAssertLessThan(max(rig.largestLead, rig.largestLag), 0.03)
    }

    func testWhatARequestStillRunningAtASeekEnqueuesIsDropped() {
        let rig = film(10)
        rig.start()
        rig.run(for: 0.5)
        for video in [true, false] {
            let queue: any PlatformSampleQueue = video ? rig.player.videoQueue : rig.queue!
            let entered = DispatchSemaphore(value: 0), seeked = DispatchSemaphore(value: 0)
            var isDone = false, wasReady = true
            queue.stopRequestingMediaData()
            queue.flush()
            rig.drain()
            queue.requestMediaDataWhenReady(on: rig.data) { [weak queue] in
                guard let queue, !isDone else { return }
                isDone = true
                entered.signal()
                seeked.wait()
                wasReady = queue.isReadyForMoreMediaData
                queue.enqueue(video ? SampleFilm.picture(270) : SampleFilm.sound(from: 9 * SampleFilm.rate))
            }
            XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
            rig.watchesBackwards = false
            rig.seek(to: 2, rate: 1) { seeked.signal() }
            rig.watchesBackwards = true
            XCTAssertFalse(wasReady)
            rig.device.played = []
            rig.run(for: 1)
            XCTAssertEqual(rig.level, Int(rig.seconds * 30))
            XCTAssertEqual(rig.device.played.first, 2 * SampleFilm.rate)
            assertContiguous(rig.device.played)
        }
    }

    func testAStallShowsOnlyPicturesDueAtTheEndOfBufferedSound() throws {
        for (count, wanted, pause) in [(4410, 4410, 0.01), (4400, 4410, 0.01), (4400, 4400, 0.01), (4400, 4400, 0.12)] {
            let rig = SampleRig()
            rig.device.prefill = 0
            rig.pictures.samples = [SampleFilm.picture(3)]
            rig.sounds.samples = [SampleFilm.sound(from: 0, count: count)]
            rig.start()
            let output = try XCTUnwrap(rig.output)
            _ = output.render(frames: wanted)
            rig.time.now = 0.099
            try XCTUnwrap(rig.timers.last).block()
            XCTAssertEqual(rig.sound.clock.rate, 1)
            XCTAssertNil(rig.level)
            rig.time.now = 0.1
            if wanted == 4410 { _ = output.render(frames: wanted) }
            XCTAssertEqual(rig.sound.clock.rate, 0)
            XCTAssertEqual(rig.level, count == 4410 ? 3 : nil)
            XCTAssertEqual(rig.seconds, Double(count) / Double(SampleFilm.rate), accuracy: 1e-9)
            rig.run(for: pause)
            XCTAssertTrue(rig.timers.isEmpty)
            rig.queue?.enqueue(SampleFilm.sound(from: count))
            _ = output.render(frames: SampleFilm.chunk)
            rig.run(for: 0.01)
            XCTAssertEqual(rig.level, 3)
        }
    }

    func testAShortLackOfSoundHoldsTheTimeAndSkipsNothing() {
        let rig = film(5, soundSeconds: 0)
        rig.start()
        rig.run(for: 0.15)
        XCTAssertEqual(rig.level, 0)
        XCTAssertTrue(rig.timers.isEmpty)
        rig.sounds.samples = SampleFilm.sounds(seconds: 1)
        rig.request()
        rig.run(for: 1.15)
        XCTAssertEqual(rig.seconds, 1, accuracy: 0.03)
        rig.sounds.samples += SampleFilm.sounds(seconds: 5, from: 1)
        rig.request()
        rig.run(for: 1)
        XCTAssertEqual(rig.seconds, 2, accuracy: 0.05)
        assertSynced(rig, within: 0.03)
        report("150 ms without sound", rig)
    }

    func testALongLackOfSoundDoesNotStopTheFilmAndLateSoundIsDropped() {
        let rig = film(5, soundSeconds: 1)
        rig.start()
        rig.run(for: 2.5)
        XCTAssertGreaterThan(rig.seconds, 2)
        XCTAssertEqual(rig.shown.map(\.number), Array(0 ... Int(rig.seconds * 30)))
        rig.sounds.samples += SampleFilm.sounds(seconds: 5, from: 1)
        rig.device.played = []
        let resumed = rig.seconds
        rig.request()
        rig.run(for: 1)
        XCTAssertEqual(Double(rig.device.played.first ?? 0) / Double(SampleFilm.rate), resumed, accuracy: 0.05)
        assertContiguous(rig.device.played)
        XCTAssertEqual(rig.seconds, resumed + 1, accuracy: 0.05)
        XCTAssertLessThan(max(rig.largestLead, rig.largestLag), 0.05)
        report("1.5 s without sound", rig)
    }

    func testANewQualityThatOverlapsTheOldOneRepeatsNeitherPicturesNorSound() {
        let rig = SampleRig()
        rig.pictures.samples = SampleFilm.pictures(seconds: 2) + SampleFilm.pictures(seconds: 4, from: 1.5, width: 4)
        rig.sounds.samples = SampleFilm.sounds(seconds: 2) + SampleFilm.sounds(seconds: 4, from: 1.5)
        rig.start()
        rig.run(for: 4.1)
        XCTAssertEqual((rig.display.contents as? LoomPixelImage)?.width, 4)
        XCTAssertEqual(rig.device.played.count, 4 * SampleFilm.rate)
        assertSynced(rig, within: 0.03, frames: 0 ... 119)
        report("quality switch", rig)
    }

    func testSoundThatEndsBeforeThePicturesDoesNotStopTheFilm() {
        let rig = film(3, soundSeconds: 1)
        rig.start()
        rig.run(for: 3.5)
        XCTAssertEqual(rig.shown.map(\.number), Array(0 ..< 90))
        XCTAssertGreaterThan(rig.seconds, 3)
        XCTAssertEqual(rig.device.played.count, SampleFilm.rate)
        report("sound shorter by 2 s", rig)
    }

    func testSoundTakenAwayAndGivenBackWhilePlaying() throws {
        let rig = film(5)
        rig.start()
        rig.run(for: 1)
        let first = try XCTUnwrap(rig.queue), output = try XCTUnwrap(rig.output)
        first.stopRequestingMediaData()
        rig.player.detachAudio(first)
        rig.queue = nil
        rig.run(for: 1)
        XCTAssertTrue(output.isClosed)
        XCTAssertFalse(first.isReadyForMoreMediaData)
        XCTAssertEqual(rig.seconds, 2, accuracy: 0.03)
        rig.device.drop()
        rig.device.played = []
        rig.queue = rig.player.attachAudio(muted: true, volume: 0.5)
        rig.sounds.next = 0
        rig.request()
        rig.run(for: 1)
        XCTAssertEqual(rig.output?.gain, 0)
        rig.queue?.isMuted = false
        rig.drain()
        XCTAssertEqual(rig.output?.gain, 0.5)
        XCTAssertEqual(Double(rig.device.played.first ?? 0) / Double(SampleFilm.rate), 2, accuracy: 0.05)
        assertContiguous(rig.device.played)
        XCTAssertEqual(rig.seconds, 3, accuracy: 0.05)
        XCTAssertEqual(rig.shown.map(\.number), Array(0 ... Int(rig.seconds * 30)))
    }

    func testAnOutputThatCannotStartLeavesTheFilmPlayingAndIsTriedAgain() {
        for refuses in [true, false] {
            let rig = film(5)
            if refuses { rig.audio.starts = false } else { rig.audio.opens = false }
            rig.start()
            rig.run(for: 2)
            XCTAssertEqual(rig.seconds, 2, accuracy: 0.01)
            XCTAssertEqual(rig.shown.map(\.number), Array(0 ... Int(rig.seconds * 30)))
            XCTAssertNil(rig.output)
            XCTAssertLessThan(rig.sounds.next * SampleFilm.chunk, Int(3.2 * Double(SampleFilm.rate)))
            XCTAssertGreaterThan(rig.sounds.next * SampleFilm.chunk, Int(2.8 * Double(SampleFilm.rate)))
            (rig.audio.starts, rig.audio.opens) = (true, true)
            rig.run(for: 2)
            XCTAssertEqual(rig.output?.isRunning, true)
            XCTAssertEqual(rig.seconds, 4, accuracy: 0.05)
            assertContiguous(rig.device.played)
            XCTAssertGreaterThan(rig.device.played.count, SampleFilm.rate / 2)
            XCTAssertLessThan(max(rig.largestLead, rig.largestLag), 0.05)
        }
    }

    func testAnOutputLostWhilePlayingIsReplaced() throws {
        let rig = film(8)
        rig.start()
        rig.run(for: 1)
        let lost = try XCTUnwrap(rig.output)
        lost.stop()
        rig.device.drop()
        rig.run(for: 2)
        XCTAssertTrue(lost.isClosed)
        XCTAssertFalse(rig.output === lost)
        XCTAssertEqual(rig.output?.isRunning, true)
        XCTAssertEqual(rig.seconds, 3, accuracy: 0.05)
        let replaced = try XCTUnwrap(rig.output)
        rig.audio.changeDefaultOutput()
        rig.device.drop()
        rig.run(for: 1)
        XCTAssertTrue(replaced.isClosed)
        XCTAssertEqual(rig.output?.isRunning, true)
        XCTAssertEqual(rig.seconds, 4, accuracy: 0.05)
        XCTAssertEqual(rig.shown.map(\.number), Array(0 ... Int(rig.seconds * 30)))
    }

    func testAnOutputThatStopsAskingForSoundDoesNotStopTheFilm() {
        let rig = film(5)
        rig.start()
        rig.run(for: 1)
        rig.device.prefill = 0
        rig.device.drop()
        rig.run(for: 2)
        XCTAssertGreaterThan(rig.seconds, 2.6)
        XCTAssertEqual(rig.shown.map(\.number), Array(0 ... Int(rig.seconds * 30)))
        rig.device.prefill = 4410
        rig.device.played = []
        rig.run(for: 1)
        assertContiguous(rig.device.played)
        XCTAssertGreaterThan(rig.device.played.count, SampleFilm.rate / 2)
    }

    func testTheSeekPictureIsReportedOnceItIsOnTheScreen() throws {
        let rig = SampleRig()
        rig.player.setRate(0, atSeconds: 2)
        let display = try XCTUnwrap(rig.player.seekFrameDisplay)
        XCTAssertFalse(display.isReadyForDisplay())
        XCTAssertNil(display.displayedFrame().id)
        let id = try XCTUnwrap(display.enqueue(SampleFilm.picture(6)))
        XCTAssertNil(display.enqueue(SampleFilm.picture(3)))
        XCTAssertNil(display.enqueue(SampleFilm.sound(from: 0)))
        rig.drain()
        XCTAssertEqual(display.displayedFrame().id, id)
        XCTAssertTrue(display.isReadyForDisplay())
        XCTAssertEqual(rig.level, 6)
        let seek = try XCTUnwrap(display.enqueue(try XCTUnwrap(PortableSampleBuffers.shared.sampleForImmediateDisplay(SampleFilm.picture(90)))))
        rig.drain()
        XCTAssertEqual(display.displayedFrame().id, seek)
        XCTAssertEqual(rig.level, 90)
        rig.player.shutdown()
        XCTAssertNil(display.enqueue(SampleFilm.picture(120)))
    }

    func testNothingIsCalledAfterShutdown() {
        let states: [(String, (SampleRig) -> Void)] = [
            ("playing", { _ in }),
            ("paused", { $0.player.setRate(0, atSeconds: nil) }),
            ("waiting for sound", { $0.sounds.held = true; $0.run(for: 1.2) }),
            ("refused output", { $0.audio.starts = false; $0.output?.stop(); $0.run(for: 0.1) }),
            ("lost output", { $0.output?.stop() }),
            ("without sound", { rig in rig.queue.map { rig.player.detachAudio($0) }; rig.queue = nil }),
            ("after a seek", { $0.seek(to: 2, rate: 1) }),
        ]
        for (name, reach) in states {
            let rig = film(5)
            rig.start()
            rig.run(for: 0.5)
            reach(rig)
            rig.request()
            rig.player.shutdown()
            rig.drain()
            let calls = (rig.pictures.calls, rig.sounds.calls), time = rig.seconds
            rig.request()
            rig.player.setRate(1, atSeconds: 3)
            rig.run(for: 1)
            XCTAssertEqual(rig.pictures.calls, calls.0, name)
            XCTAssertEqual(rig.sounds.calls, calls.1, name)
            XCTAssertEqual(rig.seconds, time, name)
            XCTAssertNil(rig.output, name)
            XCTAssertNil(rig.player.attachAudio(muted: false, volume: 1), name)
            XCTAssertFalse(rig.player.videoQueue.isReadyForMoreMediaData, name)
        }
    }

    func testDroppingThePlayerRightAfterStartingClosesTheOutput() {
        let audio = HeadlessAudio(), display = LoomEffects.videoLayer(), data = DispatchQueue(label: "sample.dropped")
        let buffers = SampleFilm.pictures(seconds: 1)
        for _ in 0 ..< 100 {
            weak var dropped: PortableSampleSynchronizer?
            weak var video: PortableSampleVideoQueue?
            let speaker = DispatchQueue(label: "sample.dropped.sound")
            do {
                let player = PortableSampleSynchronizer(videoDisplay: display, sound: PortableSoundClock(audio: audio, queue: speaker))
                dropped = player
                video = player.video
                player.setRate(1, atSeconds: 0)
                XCTAssertNotNil(player.attachAudio(muted: false, volume: 1))
                player.videoQueue.requestMediaDataWhenReady(on: data) { [queue = player.videoQueue] in queue.enqueue(buffers[0]) }
            }
            XCTAssertNil(dropped)
            speaker.sync {}
            data.sync {}
            XCTAssertTrue(audio.outputs.allSatisfy(\.isClosed))
            let done = expectation(description: "main queue")
            DispatchQueue.main.async { done.fulfill() }
            wait(for: [done], timeout: 5)
            XCTAssertNil(video)
        }
    }

    func testThreadsThatRenderFeedSeekAndShutDownAHundredTimes() {
        let pictures = SampleFilm.pictures(seconds: 1), sounds = SampleFilm.sounds(seconds: 1)
        for round in 0 ..< 100 {
            let audio = HeadlessAudio(), lock = NSLock()
            let speaker = DispatchQueue(label: "sample.threads.sound")
            let player = PortableSampleSynchronizer(videoDisplay: LoomEffects.videoLayer(), sound: PortableSoundClock(audio: audio, queue: speaker, interval: 0.001))
            let data = DispatchQueue(label: "sample.threads.data"), device = DispatchQueue(label: "sample.threads.device")
            var isStopped = false, callsAfterStop = 0, next = 0, picture = 0
            func feed(_ queue: any PlatformSampleQueue, _ samples: [MediaDecodeSampleBuffer], _ position: @escaping () -> Int) {
                queue.requestMediaDataWhenReady(on: data) { [weak queue] in
                    guard let queue else { return }
                    if lock.withLock({ isStopped }) { callsAfterStop += 1 }
                    for _ in 0 ..< 64 where queue.isReadyForMoreMediaData { queue.enqueue(samples[position() % samples.count]) }
                }
            }
            player.setRate(1, atSeconds: 0)
            let sound = player.attachAudio(muted: false, volume: 1)!
            feed(sound, sounds) { next += 1; return next }
            feed(player.videoQueue, pictures) { picture += 1; return picture }
            speaker.sync {}
            let output = audio.outputs.last
            let rendered = DispatchGroup()
            device.async(group: rendered) { for _ in 0 ..< 200 { _ = output?.render(frames: 441) } }
            for step in 0 ..< 20 {
                switch (step + round) % 7 {
                case 0: player.setRate(0, atSeconds: nil)
                case 1: sound.flush()
                case 2: player.setRate(2, atSeconds: Double(step) / 40)
                case 3: player.videoQueue.flush()
                case 4: player.setRate(0.5, atSeconds: nil)
                case 5: sound.volume = 0.5
                default: _ = player.currentTimeSeconds
                }
            }
            if round % 3 == 0 { player.detachAudio(sound) }
            speaker.sync {}
            player.shutdown()
            data.sync {}
            lock.withLock { isStopped = true }
            speaker.sync {}
            rendered.wait()
            data.sync {}
            XCTAssertEqual(callsAfterStop, 0)
            XCTAssertTrue(audio.outputs.allSatisfy(\.isClosed))
        }
    }
}
