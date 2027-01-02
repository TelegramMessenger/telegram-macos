import Foundation
import PlatformTestSupport
import XCTest
@testable import PlatformServices

private final class FakeMovie: PlatformMediaDecoding {
    var frames = 15
    var rate = 30
    var soundSeconds = 0.0
    var transform = AffineTransform()
    var isDamaged = false
    var failsAfter: Int?
    var draw: (Int) -> Void = { _ in }, leaveOut: (Int) -> Void = { _ in }
    let readers = Locked(0), reads = Locked(0)

    private final class Pictures: PlatformMediaPictureReader {
        let movie: FakeMovie
        var index = 0

        init(_ movie: FakeMovie) {
            self.movie = movie
            movie.readers.change { $0 += 1 }
        }

        deinit { movie.readers.change { $0 -= 1 } }

        func index(at time: PlatformVideoTime) -> Int { min(movie.frames - 1, Int(time.seconds * Double(movie.rate) + 0.001)) }

        func seek(to time: PlatformVideoTime) -> Bool {
            index = index(at: time)
            return true
        }

        func read() -> PlatformMediaRead<PlatformMediaPicture> {
            if let failsAfter = movie.failsAfter, index >= failsAfter { return .failed }
            guard index < movie.frames, let frame = PlatformVideoFrame(width: 2, height: 2, planes: [UInt8(index), 0, 0, 0, 128, 128]),
                  let time = PlatformVideoTime(ticks: Int64(index), timescale: Int32(movie.rate)) else { return .ended }
            index += 1
            movie.reads.change { $0 += 1 }
            movie.draw(index)
            return .next(PlatformMediaPicture(frame: frame, time: time))
        }

        func read(notBefore time: PlatformVideoTime) -> PlatformMediaRead<PlatformMediaPicture> {
            let next = max(index, index(at: time))
            movie.leaveOut(next - index)
            index = next
            return read()
        }
    }

    private final class Sounds: PlatformMediaSoundReader {
        let total: Int
        let readers: Locked<Int>
        var position = 0

        init(_ movie: FakeMovie) {
            (total, readers) = (Int(movie.soundSeconds * 48000), movie.readers)
            readers.change { $0 += 1 }
        }

        deinit { readers.change { $0 -= 1 } }

        func seek(to time: PlatformVideoTime) -> Bool {
            position = min(total, Int(time.seconds * 48000))
            return true
        }

        func read() -> PlatformMediaRead<PlatformMediaSound> {
            guard position < total, let time = PlatformVideoTime(ticks: Int64(position), timescale: 48000) else { return .ended }
            let count = min(1024, total - position)
            position += count
            return .next(PlatformMediaSound(samples: [Float](repeating: 0.5, count: count * 2), time: time))
        }
    }

    func contents(of url: URL) -> PlatformMediaContents? {
        guard !isDamaged, let start = PlatformVideoTime(ticks: 0, timescale: Int32(rate)),
              let duration = PlatformVideoTime(ticks: Int64(frames), timescale: Int32(rate)) else { return nil }
        let picture = PlatformMediaContents.Picture(start: start, duration: duration, size: CGSize(width: 2, height: 2), transform: transform, frameRate: 30)
        let sound = soundSeconds > 0 ? PlatformMediaContents.Sound(start: start, duration: duration, sampleRate: 48000, channels: 2) : nil
        return PlatformMediaContents(duration: duration, picture: picture, sounds: sound.map { [$0] } ?? [])
    }

    func openPictures(of url: URL) -> PlatformMediaPictureReader? { Pictures(self) }
    func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { Sounds(self) }
}

private final class Screen: PlatformVideoSurface {
    let shown = Locked<[Int]>([])
    let times = Locked<[TimeInterval]>([])
    let turn = Locked(PlatformVideoFrame.Turn.none)
    let isSeen = Locked(true), hidden = Locked(0)
    var now = { PlatformClock.now }
    var isShown: Bool {
        if !isSeen.value { hidden.change { $0 += 1 } }
        return isSeen.value
    }

    func show(_ frame: PlatformVideoFrame) {
        times.change { $0.append(now()) }
        shown.change { $0.append(Int(frame.planes[0])) }
        turn.change { $0 = frame.look.turn }
    }

    func clear() { shown.change { $0.append(-1) } }
}

private final class Speaker {
    let audio = HeadlessAudio()
    let heard = Locked(0)
    let gain = Locked<Float>(0)
    private let timer = PlatformTimer(queue: DispatchQueue(label: "test.speaker"))

    init() {
        timer.onFire = { [audio, heard, gain] in
            guard let output = audio.outputs.last, output.isRunning else { return }
            _ = output.render(frames: 480)
            heard.change { $0 += output.filled / 4 }
            gain.change { $0 = output.gain }
        }
        timer.schedule(after: 0, repeating: 0.01)
    }
}

private final class Run {
    let screen = Screen()
    let speaker = Speaker()
    let events = Locked<[PlatformMoviePlaybackEvent]>([])
    let playback: PortableMoviePlayback

    init(_ movie: FakeMovie, audio: PlatformAudio? = nil, now: @escaping () -> Double = { PlatformClock.now }) {
        screen.now = now
        playback = PortableMoviePlayback(movie, URL(fileURLWithPath: "/film"), screen, DispatchQueue(label: "test.events"),
                                         sound: PortableSoundClock(audio: audio ?? speaker.audio, now: now)) { [events] event in events.change { $0.append(event) } }
    }

    @discardableResult func play() -> TimeInterval {
        until { events.value.count == 1 }
        let start = Date()
        playback.play()
        until { events.value.count == 2 }
        return Date().timeIntervalSince(start)
    }
}

private func until(_ seconds: Double = 5, _ condition: () -> Bool) {
    let end = Date(timeIntervalSinceNow: seconds)
    while !condition(), Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002)) }
}

final class PortableMoviePlaybackTests: XCTestCase {
    func testOutOfSightTheTimeGoesOnWithoutAPictureAndTheNextOneIsRight() throws {
        let movie = FakeMovie()
        (movie.frames, movie.soundSeconds) = (60, 2)
        let run = Run(movie)
        until { !run.events.value.isEmpty }
        run.playback.play()
        until { run.playback.time > 0.1 }
        run.screen.isSeen.change { $0 = false }
        until { run.screen.hidden.value > 0 }
        let (reads, shown) = (movie.reads.value, run.screen.shown.value.count)
        until(0.5) { false }
        XCTAssertEqual([movie.reads.value, run.screen.shown.value.count], [reads, shown])
        let time = run.playback.time
        XCTAssertGreaterThan(time, 0.5)
        run.screen.isSeen.change { $0 = true }
        until { run.screen.shown.value.count > shown }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(run.screen.shown.value.dropFirst(shown).first), Int(time * 30))
        until { run.events.value.count > 1 }
        XCTAssertEqual([run.screen.shown.value.min(), run.screen.shown.value.last], [0, 59])
        XCTAssertEqual(run.events.value.last, .ended)
    }

    func testAPauseOutOfSightAndTheEndShowTheirPicture() {
        for ends in [false, true] {
            let run = Run(FakeMovie())
            until { !run.events.value.isEmpty }
            run.playback.play()
            run.screen.isSeen.change { $0 = false }
            until { run.playback.time > 0.2 }
            if ends { until { run.events.value.last == .ended } } else { run.playback.pause() }
            let count = run.screen.shown.value.count
            until { run.screen.shown.value.count > count }
            XCTAssertEqual(run.screen.shown.value.last, min(14, Int(run.playback.time * 30 + 0.03)))
        }
    }

    func testALoopOutOfSightDecodesNothing() {
        let movie = FakeMovie(), screen = Screen()
        let player = PortableLoopingVideoPlayer(url: URL(fileURLWithPath: "/film"), range: PlatformMediaRange(start: 0.1, duration: 0.2), surface: screen, decoder: movie)
        player.play()
        until { screen.shown.value.count > 3 }
        screen.isSeen.change { $0 = false }
        until { screen.hidden.value > 0 }
        until(0.15) { false }
        let reads = movie.reads.value
        until(1) { false }
        XCTAssertEqual(movie.reads.value, reads)
        screen.isSeen.change { $0 = true }
        let count = screen.shown.value.count
        until { screen.shown.value.count > count + 3 }
        XCTAssertGreaterThan(screen.shown.value.count, count + 3)
        player.invalidate()
    }

    func testShowsTheFirstPictureThenEveryPictureOnce() {
        let run = Run(FakeMovie())
        until { run.events.value.count == 1 }
        XCTAssertEqual(run.events.value, [.ready(duration: 0.5)])
        XCTAssertEqual(run.screen.shown.value, [0])
        XCTAssertEqual(run.playback.time, 0)
        XCTAssertGreaterThanOrEqual(run.play(), 0.49)
        XCTAssertEqual(run.events.value.last, .ended)
        XCTAssertEqual(run.screen.shown.value, Array(0 ..< 15))
        XCTAssertEqual(run.playback.time, 0.5)
    }

    func testShowsEveryPictureOfAFastFilmOnTime() {
        for soundSeconds in [0, 1.5] {
            let movie = FakeMovie()
            (movie.frames, movie.rate, movie.soundSeconds) = (90, 60, soundSeconds)
            let run = Run(movie)
            run.play()
            XCTAssertEqual(run.screen.shown.value, Array(0 ..< 90))
            let late = zip(run.screen.shown.value, run.screen.times.value).dropFirst(30).map { $1 - Double($0) / 60 }.sorted()
            XCTAssertLessThan(late[late.count * 9 / 10] - late[late.count / 10], 0.01, "with \(soundSeconds) s of sound")
        }
    }

    func testAFilmThatIsDrawnTooSlowlyAnswersAtOnceAndStaysOnTimeToItsEnd() throws {
        let movie = FakeMovie(), time = Locked(0.0), reached = DispatchSemaphore(value: 0), pressed = DispatchSemaphore(value: 0)
        movie.frames = 60
        movie.draw = { number in
            time.change { $0 += 0.06 }
            guard number == 2 else { return }
            reached.signal()
            pressed.wait()
        }
        let run = Run(movie) {
            time.change { $0 += 0.001 }
            return time.value
        }
        XCTAssertEqual(reached.wait(timeout: .now() + 5), .success)
        run.playback.play()
        run.playback.seek(to: 0.5, tolerance: 0) { _ in }
        pressed.signal()
        until { run.events.value.count == 2 }
        let shown = run.screen.shown.value, start = try XCTUnwrap(shown.firstIndex(of: 15)), reads = movie.reads.value
        XCTAssertLessThan(start, 5)
        let late = zip(shown, run.screen.times.value).dropFirst(start).map { $1 - Double($0) / 30 }
        XCTAssertLessThan(try XCTUnwrap(late.max()) - XCTUnwrap(late.min()), 0.2)
        run.playback.pause()
        until { run.screen.shown.value.last == 59 }
        XCTAssertEqual(run.screen.shown.value.last, 59)
        XCTAssertLessThan(movie.reads.value, reads + 5)
    }

    func testAFilmThatCannotCatchUpGoesOnPictureByPicture() {
        let movie = FakeMovie(), time = Locked(0.0)
        movie.frames = 250
        movie.draw = { _ in time.change { $0 += 0.06 } }
        movie.leaveOut = { count in time.change { $0 += 0.06 * Double(count) } }
        let run = Run(movie) {
            time.change { $0 += 0.001 }
            return time.value
        }
        run.play()
        XCTAssertEqual(run.events.value.last, .ended)
        XCTAssertGreaterThan(run.screen.shown.value.count, 60)
        XCTAssertLessThan(zip(run.screen.times.value.dropFirst(), run.screen.times.value).map { $0 - $1 }.max() ?? .infinity, 2)
    }

    func testPlaysSoundShorterThanThePicturesWithoutStoppingAtItsEnd() {
        let movie = FakeMovie()
        (movie.frames, movie.soundSeconds) = (30, 0.4)
        let run = Run(movie)
        run.playback.setVolume(0.25)
        XCTAssertLessThan(run.play(), 1.25)
        XCTAssertEqual(run.events.value.last, .ended)
        XCTAssertEqual(run.screen.shown.value.last, 29)
        XCTAssertEqual(Double(run.speaker.heard.value), 19200, accuracy: 960)
        XCTAssertEqual(run.speaker.gain.value, 0.25)
    }

    func testPlaysAtItsSpeedWhenThereIsNoSoundOutput() {
        let movie = FakeMovie()
        movie.soundSeconds = 0.5
        let run = Run(movie, audio: UnavailableAudio())
        let seconds = run.play()
        XCTAssertEqual(run.events.value.last, .ended)
        XCTAssertGreaterThanOrEqual(seconds, 0.49)
        XCTAssertLessThan(seconds, 1.25)
        XCTAssertEqual(run.screen.shown.value, Array(0 ..< 15))
    }

    func testTheFilmGoesOnWhenItsSoundOutputIsTakenAway() {
        let movie = FakeMovie()
        (movie.frames, movie.soundSeconds) = (60, 2)
        let run = Run(movie)
        until { !run.events.value.isEmpty }
        run.playback.play()
        until { run.playback.time > 0.3 }
        run.speaker.audio.outputs.last?.close()
        until { run.events.value.count > 1 }
        XCTAssertEqual(run.events.value.last, .ended)
        XCTAssertEqual(run.screen.shown.value, Array(0 ..< 60))
        XCTAssertGreaterThan(run.speaker.heard.value, 30000)
    }

    func testSeeksToThePictureAtThatTimeAndGoesOn() {
        let movie = FakeMovie()
        movie.soundSeconds = 0.5
        let run = Run(movie)
        until { run.events.value.count == 1 }
        let done = Locked<Bool?>(nil)
        run.playback.seek(to: 0.3, tolerance: 0) { success in done.change { $0 = success } }
        until { done.value != nil }
        XCTAssertEqual(done.value, true)
        XCTAssertEqual(run.screen.shown.value, [0, 9])
        XCTAssertEqual(run.playback.time, 0.3, accuracy: 0.001)
        run.play()
        XCTAssertEqual(run.screen.shown.value, [0] + Array(9 ..< 15))
    }

    func testLoopsThroughThePortablePlayerWithoutALostOrDoubledPicture() {
        let movie = FakeMovie()
        movie.frames = 8
        let screen = Screen()
        var looper: PortableLoopingVideoPlayer? = PortableLoopingVideoPlayer(url: URL(fileURLWithPath: "/film"), range: nil, surface: screen, decoder: movie)
        looper?.play()
        until { screen.shown.value.count >= 26 }
        XCTAssertEqual(Array(screen.shown.value.prefix(25)), [0] + Array(1 ..< 8) + Array(0 ..< 8) + Array(0 ..< 8) + [0])
        looper?.invalidate()
        looper = nil
        until { movie.readers.value == 0 }
        XCTAssertEqual(movie.readers.value, 0)
    }

    func testSaysOnceThatADamagedFilmFailed() {
        let damaged = FakeMovie()
        damaged.isDamaged = true
        let unopened = Run(damaged)
        until { !unopened.events.value.isEmpty }
        XCTAssertEqual(unopened.events.value, [.failed])

        for seeks in [false, true] {
            let broken = FakeMovie(), run = Run(broken), done = Locked<Bool?>(nil)
            until { !run.events.value.isEmpty }
            broken.failsAfter = 4
            if seeks { run.playback.seek(to: 0.3, tolerance: 0) { success in done.change { $0 = success } } } else { run.play() }
            until(0.2) { false }
            XCTAssertEqual(run.events.value, [.ready(duration: 0.5), .failed])
            XCTAssertEqual(run.screen.shown.value, Array(0 ..< run.screen.shown.value.count))
            XCTAssertEqual(done.value, seeks ? false : nil)
        }
    }

    func testClosedAtAnyMomentItShowsNothingMoreAndFreesItsReaders() {
        let movie = FakeMovie()
        (movie.frames, movie.soundSeconds) = (30, 1)
        for number in 0 ..< 100 {
            let run = Run(movie)
            if number % 2 == 0 { run.playback.play() }
            if number % 4 >= 2 { until { !run.events.value.isEmpty } }
            run.playback.close()
            let shown = run.screen.shown.value.count
            run.playback.play()
            run.playback.seek(to: 0.5, tolerance: 0) { _ in }
            if number % 10 == 0 {
                until(0.05) { false }
                XCTAssertLessThanOrEqual(run.screen.shown.value.count, shown + 1)
            }
        }
        until { movie.readers.value == 0 }
        XCTAssertEqual(movie.readers.value, 0)
    }

    func testTurnsThePicturesOfATurnedTrack() {
        for (angle, turn) in [(0.0, PlatformVideoFrame.Turn.none), (.pi / 2, .quarter), (.pi, .half), (-.pi / 2, .threeQuarters)] {
            let movie = FakeMovie()
            movie.transform = AffineTransform(rotationByRadians: CGFloat(angle))
            let run = Run(movie)
            until { !run.events.value.isEmpty }
            XCTAssertEqual(run.screen.turn.value, turn, "\(angle)")
        }
    }
}
