import Foundation
@testable import PlatformServices
import PlatformTestSupport
import XCTest

final class PortableMediaPlayerTests: XCTestCase {
    final class Bench {
        let clock = StandInClock(), screen = StandInScreen(), closed = Locked(0), movies: FixtureMovies
        private(set) var ends = 0
        private(set) lazy var player = make()
        let sounds = Locked<[PortableSoundClock]>([])
        private let audio: PlatformAudio, held = Locked<(reached: DispatchSemaphore, released: DispatchSemaphore)?>(nil)
        private var end: PlatformObservation?

        init(_ movies: FixtureMovies = FixtureMovies(), audio: PlatformAudio = UnavailableAudio()) {
            (self.movies, self.audio) = (movies, audio)
            movies.closed = { [closed] in closed.change { $0 += 1 } }
            movies.read = { [held] _ in
                var read: (reached: DispatchSemaphore, released: DispatchSemaphore)?
                held.change { (read, $0) = ($0, nil) }
                read?.reached.signal()
                read?.released.wait()
            }
            end = player.observeDidPlayToEnd { [weak self] in self?.ends += 1 }
        }

        func make() -> PortableMediaPlayer {
            PortableMediaPlayer(surface: screen, decoder: movies, pictures: HeadlessPictures(), makeSound: { [clock, audio, sounds] in
                let sound = PortableSoundClock(audio: audio, now: { clock.now })
                sounds.add(sound)
                return sound
            }, schedule: clock.schedule)
        }

        var isRunning: Bool { (sounds.value.last?.clock.rate ?? 0) > 0 }
        var isClosed: Bool { movies.opened.value > 0 && movies.opened.value == closed.value }
        var levels: [UInt8] { screen.shown.map { $0.planes[0] } }

        func load(_ name: String = "film", frames: Int = 10, size: (width: Int, height: Int) = (8, 4), sound: Bool = false) {
            movies.movies[name] = FixtureMovies.Movie(frames: frames, step: (1, 1), size: size, sounds: sound ? [(48000, 1, Double(frames), { _, _ in 0.5 })] : [])
            player.load(.url(FixtureMovies.url(name)))
        }

        func start(line: UInt = #line) {
            player.play()
            wait(line: line) { isRunning }
        }

        func seek(to seconds: Double, line: UInt = #line) {
            var done: Bool?
            player.seek(to: seconds, tolerance: 0) { done = $0 }
            wait(line: line) { done != nil }
            XCTAssertEqual(done, true, line: line)
        }

        func wait(line: UInt = #line, _ condition: () -> Bool) {
            until { condition() }
            XCTAssertTrue(condition(), line: line)
        }

        func holdTheNextRead() -> (reached: DispatchSemaphore, released: DispatchSemaphore) {
            let read = (reached: DispatchSemaphore(value: 0), released: DispatchSemaphore(value: 0))
            held.change { $0 = read }
            return read
        }

        func drain() {
            var isDone = false
            DispatchQueue.main.async { isDone = true }
            until { isDone }
        }
    }

    private func level(_ index: Int) -> UInt8 { FixtureMovies.level(index) }

    func testAFilmPlaysToItsEndAndSaysSoOnce() {
        let bench = Bench()
        XCTAssertFalse(bench.player.isLoaded)
        XCTAssertEqual(bench.player.currentTime, 0)
        bench.load()
        XCTAssertTrue(bench.player.isLoaded && !bench.player.isPlaying)
        bench.start()
        XCTAssertTrue(bench.player.isPlaying)
        bench.clock.run(4)
        XCTAssertEqual(bench.player.currentTime, 4, accuracy: 1e-9)
        bench.player.pause()
        bench.clock.run(3)
        XCTAssertEqual(bench.player.currentTime, 4, accuracy: 1e-9)
        bench.player.play()
        bench.clock.run(7)
        bench.wait { bench.ends == 1 }
        XCTAssertEqual(bench.player.currentTime, 10, accuracy: 1e-9)
        XCTAssertFalse(bench.player.isPlaying)
        bench.player.play()
        XCTAssertFalse(bench.player.isPlaying)
        bench.clock.run(1)
        bench.drain()
        XCTAssertEqual(bench.ends, 1)
        XCTAssertTrue(bench.clock.timers.isEmpty)
    }

    func testAFilmThatIsStillOpeningStartsWhenItIsReady() {
        let bench = Bench()
        bench.load()
        bench.player.seek(to: 3, tolerance: 0, completion: nil)
        bench.player.play()
        XCTAssertTrue(bench.player.isPlaying && !bench.isRunning)
        XCTAssertEqual(bench.player.currentTime, 3)
        bench.clock.run(5)
        XCTAssertEqual(bench.player.currentTime, 3)
        bench.wait { bench.isRunning }
        XCTAssertEqual(bench.levels, [level(0), level(3)])
        bench.clock.run(1)
        XCTAssertEqual(bench.player.currentTime, 4, accuracy: 1e-9)
    }

    func testTheForwardEndStopsTheFilmExactlyThere() {
        let bench = Bench()
        bench.load()
        bench.player.setForwardEndTime(2.5)
        bench.start()
        bench.clock.run(2.4)
        XCTAssertTrue(bench.player.isPlaying)
        bench.clock.run(1)
        XCTAssertFalse(bench.player.isPlaying || bench.isRunning)
        XCTAssertEqual(bench.player.currentTime, 2.5)
        XCTAssertEqual(bench.ends, 1)
        bench.player.setForwardEndTime(nil)
        bench.player.play()
        bench.clock.run(1)
        XCTAssertEqual(bench.player.currentTime, 3.5, accuracy: 1e-9)
        bench.player.setForwardEndTime(1)
        XCTAssertEqual(bench.ends, 1)
        bench.clock.run(0)
        XCTAssertFalse(bench.player.isPlaying)
        XCTAssertEqual(bench.ends, 2)
        bench.player.setForwardEndTime(20)
        bench.player.seek(to: 9, tolerance: 0, completion: nil)
        bench.start()
        bench.clock.run(5)
        bench.wait { bench.ends == 3 }
        XCTAssertEqual(bench.player.currentTime, 10)
    }

    func testASeekIsTheTimeAtOnceAndTheFilmPlaysOnAfterIt() {
        let bench = Bench()
        bench.load()
        bench.start()
        bench.clock.run(1)
        var answers: [Bool] = []
        bench.player.seek(to: 6, tolerance: 0) { answers.append($0) }
        XCTAssertEqual(bench.player.currentTime, 6)
        XCTAssertTrue(bench.player.isPlaying && !bench.isRunning)
        bench.clock.run(1)
        XCTAssertEqual(bench.player.currentTime, 6)
        XCTAssertEqual(answers, [])
        bench.wait { bench.isRunning }
        XCTAssertEqual(answers, [true])
        bench.clock.run(1)
        XCTAssertEqual(bench.player.currentTime, 7, accuracy: 1e-9)
        bench.player.seek(to: -4, tolerance: 0, completion: nil)
        XCTAssertEqual(bench.player.currentTime, 0)
        bench.player.seek(to: 99, tolerance: 0, completion: nil)
        XCTAssertEqual(bench.player.currentTime, 10)
        bench.wait { bench.ends == 1 }
        XCTAssertEqual(bench.player.currentTime, 10)
        XCTAssertEqual(bench.levels.last, level(9))
    }

    func testASeekRightAtTheEndPlaysOnFromThere() {
        let bench = Bench(), limit = Date().addingTimeInterval(5)
        bench.load()
        bench.start()
        bench.clock.run(11)
        while bench.isRunning, Date() < limit { Thread.sleep(forTimeInterval: 0.01) }
        Thread.sleep(forTimeInterval: 0.05)
        bench.seek(to: 2)
        XCTAssertTrue(bench.player.isPlaying && bench.isRunning)
        XCTAssertEqual(bench.player.currentTime, 2)
        XCTAssertEqual(bench.ends, 0)
    }

    func testOnlyTheNewestOfManySeeksReachesTheFilm() {
        let bench = Bench()
        bench.load()
        bench.start()
        bench.player.pause()
        var answers: [Int: Bool] = [:]
        for index in 1 ... 9 { bench.player.seek(to: Double(index), tolerance: 0) { answers[index] = $0 } }
        XCTAssertEqual(bench.player.currentTime, 9)
        bench.wait { answers[9] != nil }
        XCTAssertEqual(answers, [1: false, 2: false, 3: false, 4: false, 5: false, 6: false, 7: false, 8: false, 9: true])
        XCTAssertEqual(bench.levels, [level(0), level(1), level(9)])
    }

    func testAnotherFilmTakesThePlaceOfTheFirst() {
        let bench = Bench()
        bench.load("first")
        bench.start()
        bench.player.setForwardEndTime(2)
        var reads = 0
        repeat {
            reads = bench.movies.pictureReads.value
            until(0.1) { false }
        } while reads != bench.movies.pictureReads.value
        let read = bench.holdTheNextRead()
        var answers: [Bool] = []
        bench.player.seek(to: 7, tolerance: 0) { answers.append($0) }
        XCTAssertEqual(read.reached.wait(timeout: .now() + 5), .success)
        let shown = bench.screen.shown.count
        bench.load("second", size: (16, 8))
        XCTAssertEqual(bench.screen.clears, 1)
        read.released.signal()
        bench.wait { bench.isRunning }
        XCTAssertEqual(answers, [false])
        bench.wait { bench.closed.value == 1 }
        XCTAssertEqual(Set(bench.screen.shown.prefix(shown).map(\.width)), [8])
        XCTAssertEqual(Set(bench.screen.shown.dropFirst(shown).map(\.width)), [16])
        bench.clock.run(3)
        XCTAssertTrue(bench.player.isPlaying)
        XCTAssertEqual(bench.player.currentTime, 3, accuracy: 1e-9)
        bench.player.clear()
        XCTAssertFalse(bench.player.isLoaded || bench.player.isPlaying)
        bench.wait { bench.isClosed }
        XCTAssertEqual(bench.ends, 0)
        XCTAssertTrue(bench.clock.timers.isEmpty)
    }

    func testAReplacedFilmStopsAtOnceWhileItsPictureIsStillRead() {
        let bench = Bench()
        bench.load("first")
        bench.start()
        let read = bench.holdTheNextRead()
        bench.clock.run(2)
        XCTAssertEqual(read.reached.wait(timeout: .now() + 5), .success)
        bench.load("second")
        XCTAssertEqual(bench.sounds.value.first?.clock.rate, 0)
        read.released.signal()
        bench.wait { bench.isRunning && bench.closed.value == 1 }
    }

    func testAPictureThatComesAfterItsFilmIsNotShown() {
        let bench = Bench()
        bench.load()
        bench.wait { !bench.screen.shown.isEmpty }
        let shown = StandInScreen(), screen = PortableMediaPlayer.Screen(shown), picture = bench.screen.shown[0]
        screen.show(picture)
        XCTAssertEqual(shown.frame, picture)
        screen.close()
        screen.show(picture)
        screen.close()
        XCTAssertNil(shown.frame)
        XCTAssertEqual([shown.shown.count, shown.clears], [1, 1])
    }

    func testObserversHearTheTimeWhileItPlaysAndAfterAJump() {
        let bench = Bench()
        bench.load()
        var times: [Double] = [], fast = 0
        let slow = bench.player.observePeriodicTime(interval: 0.5) { times.append(($0 * 10).rounded() / 10) }
        let quick = bench.player.observePeriodicTime(interval: 0) { _ in fast += 1 }
        bench.clock.run(2)
        XCTAssertEqual(times, [])
        bench.start()
        bench.clock.run(1.2)
        XCTAssertEqual(times, [0, 0.5, 1])
        XCTAssertEqual(Double(fast), 145, accuracy: 2)
        bench.seek(to: 5)
        bench.wait { times == [0, 0.5, 1, 5] }
        bench.clock.run(0.6)
        bench.player.pause()
        XCTAssertEqual(times, [0, 0.5, 1, 5, 5.5, 5.6])
        bench.clock.run(5)
        XCTAssertEqual(times.count, 6)
        slow.cancel()
        bench.player.play()
        bench.clock.run(1)
        XCTAssertEqual(times.count, 6)
        quick.cancel()
        bench.player.pause()
        XCTAssertTrue(bench.clock.timers.isEmpty)
    }

    func testEveryChangeOfThePlayStateIsReportedOnce() throws {
        let bench = Bench()
        var states: [PlatformPlaybackStatus] = []
        func take(_ expected: [PlatformPlaybackStatus], line: UInt = #line) {
            until { states.count >= expected.count }
            bench.drain()
            XCTAssertEqual(states, expected, line: line)
            states = []
        }
        let observation = try XCTUnwrap(MemoryMediaControls().observePlayback(bench.player.underlyingPlayer) { states.append($0) })
        bench.load()
        bench.player.play()
        bench.player.play()
        take([.waitingToPlayAtSpecifiedRate, .playing])
        bench.clock.run(1)
        bench.player.seek(to: 5, tolerance: 0, completion: nil)
        take([.waitingToPlayAtSpecifiedRate, .playing])
        bench.player.seek(to: 6, tolerance: 0, completion: nil)
        bench.player.seek(to: 7, tolerance: 0, completion: nil)
        take([.waitingToPlayAtSpecifiedRate, .playing])
        bench.player.pause()
        bench.player.pause()
        bench.seek(to: 8)
        take([.paused])
        bench.player.play()
        bench.clock.run(5)
        take([.playing, .paused])
        XCTAssertEqual(bench.ends, 1)
        bench.load("second")
        bench.player.play()
        take([.waitingToPlayAtSpecifiedRate, .playing])
        bench.player.load(.url(FixtureMovies.url("missing")))
        take([.waitingToPlayAtSpecifiedRate, .paused])
        observation.cancel()
        bench.load("fourth")
        bench.start()
        take([])
    }

    func testAPlayStateObserverHearsNothingFromBeforeItsStart() {
        let bench = Bench()
        var states: [PlatformPlaybackStatus] = [], earlier: [PlatformPlaybackStatus] = []
        let first = bench.player.observePlayback { earlier.append($0) }
        bench.load()
        bench.start()
        bench.player.pause()
        let observation = bench.player.observePlayback { states.append($0) }
        bench.drain()
        XCTAssertEqual(states, [])
        bench.player.play()
        bench.drain()
        XCTAssertEqual(states, [.playing])
        XCTAssertEqual(earlier, [.waitingToPlayAtSpecifiedRate, .playing, .paused, .playing])
        first.cancel()
        observation.cancel()
    }

    func testAPlayStateObserverThatIsCancelledByAnotherHearsNothingMore() {
        let bench = Bench()
        var others = 0, token: PlatformObservation?
        let first = bench.player.observePlayback { _ in token?.cancel() }
        token = bench.player.observePlayback { _ in others += 1 }
        bench.load()
        bench.player.play()
        bench.player.pause()
        bench.drain()
        XCTAssertEqual(others, 0)
        first.cancel()
        XCTAssertNil(MemoryMediaControls().observePlayback(NSObject()) { _ in })
    }

    func testAnObserverCanEndItselfAndThePlayer() {
        let bench = Bench()
        bench.load()
        var token: PlatformObservation?, count = 0
        token = bench.player.observePeriodicTime(interval: 1) { [player = bench.player] time in
            count += 1
            if time > 1.5 {
                token?.cancel()
                player.clear()
            }
        }
        bench.start()
        bench.clock.run(8)
        XCTAssertEqual(count, 3)
        XCTAssertFalse(bench.player.isLoaded)
        XCTAssertTrue(bench.clock.timers.isEmpty)
    }

    func testAnObserverThatIsCancelledByAnotherHearsNothingMore() {
        let bench = Bench()
        bench.load()
        var others = 0, token: PlatformObservation?, end: PlatformObservation?
        let first = bench.player.observePeriodicTime(interval: 20) { _ in token?.cancel() }
        token = bench.player.observePeriodicTime(interval: 20) { _ in others += 1 }
        let firstEnd = bench.player.observeDidPlayToEnd { end?.cancel() }
        end = bench.player.observeDidPlayToEnd { others += 1 }
        bench.start()
        bench.clock.run(11)
        bench.wait { bench.ends == 1 }
        XCTAssertEqual(others, 0)
        first.cancel()
        firstEnd.cancel()
    }

    func testAFilmThatIsReplacedAtItsEndDoesNotEndTheNext() {
        let bench = Bench()
        bench.movies.movies["second"] = FixtureMovies.Movie(frames: 10, step: (1, 1))
        bench.load("first")
        var isReplaced = false
        let token = bench.player.observePeriodicTime(interval: 20) { [player = bench.player] time in
            guard time == 10 else { return }
            player.load(.url(FixtureMovies.url("second")))
            isReplaced = true
        }
        bench.start()
        bench.clock.run(11)
        bench.wait { isReplaced }
        bench.drain()
        XCTAssertEqual(bench.ends, 0)
        XCTAssertTrue(bench.player.isLoaded)
        token.cancel()
    }

    func testTheVolumeIsMadeOfTheMixTheVolumeAndMute() {
        let audio = HeadlessAudio(), bench = Bench(audio: audio)
        func heard(_ gain: Float, line: UInt = #line) { bench.wait(line: line) { audio.outputs.last.map { abs($0.gain - gain) < 1e-6 } == true } }
        bench.player.volume = 0.5
        bench.load(sound: true)
        bench.player.play()
        heard(0.5)
        bench.player.updateVolume(0.5)
        heard(0.25)
        bench.player.updateAudioVolumes(muted: false, trackVolumes: [2: 0.8])
        heard(0.5)
        bench.player.updateAudioVolumes(muted: true, trackVolumes: [3: 0.8])
        heard(0)
        bench.player.updateAudioVolumes(muted: false, trackVolumes: [:])
        heard(0.5)
        bench.player.isMuted = true
        heard(0)
        bench.player.isMuted = false
        heard(0.5)
        for (volume, expected) in [(Float(7), Float(1)), (-1, 0), (1, 1), (.nan, 0), (0.5, 0.5)] {
            bench.player.volume = volume
            heard(expected)
        }
        bench.player.updateVolume(0.5)
        heard(0.25)
        bench.load("second", sound: true)
        heard(0.5)
    }

    func testAFilmThatFailsStopsAndDoesNotStartAgain() {
        let bench = Bench()
        bench.player.load(.url(FixtureMovies.url("missing")))
        var answers: [Bool] = []
        bench.player.seek(to: 1, tolerance: 0) { answers.append($0) }
        bench.player.play()
        XCTAssertTrue(bench.player.isPlaying)
        bench.wait { answers == [false] }
        XCTAssertTrue(bench.player.isLoaded && !bench.player.isPlaying)
        bench.player.play()
        bench.player.seek(to: 2, tolerance: 0) { answers.append($0) }
        bench.drain()
        XCTAssertFalse(bench.player.isPlaying)
        XCTAssertEqual(answers, [false, false])
        XCTAssertEqual(bench.ends, 0)
    }

    func testAFilmThatCannotBePlayedLeavesAnEmptyPlayer() {
        final class Other: PlatformVideoComposition {
            let duration = 1.0, renderSize = CGSize(width: 2, height: 2), hasAudio = false
            func withAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) -> PlatformVideoComposition { self }
        }
        let bench = Bench()
        bench.load()
        bench.start()
        bench.player.load(.composition(Other()))
        XCTAssertFalse(bench.player.isLoaded || bench.player.isPlaying)
        var answers: [Bool] = []
        bench.player.seek(to: 1, tolerance: 0) { answers.append($0) }
        bench.player.setForwardEndTime(1)
        bench.drain()
        XCTAssertEqual(answers, [false])
        XCTAssertEqual(bench.player.currentTime, 0)
    }

    func testThePictureFillsOrFits() {
        let bench = Bench()
        XCTAssertTrue(bench.player.videoLayer === bench.screen)
        bench.player.setAspectFill(false)
        XCTAssertEqual(bench.screen.fills, false)
        bench.player.setAspectFill(true)
        XCTAssertEqual(bench.screen.fills, true)
    }

    func testAPlayerThatIsGoneClosesItsFilm() {
        let bench = Bench()
        bench.movies.movies["film"] = FixtureMovies.Movie(frames: 10, step: (1, 1))
        weak var gone: PortableMediaPlayer?
        var read: (reached: DispatchSemaphore, released: DispatchSemaphore)?
        autoreleasing {
            let player = bench.make()
            player.load(.url(FixtureMovies.url("film")))
            _ = player.observePeriodicTime(interval: 0.1) { _ in }
            player.setForwardEndTime(5)
            player.play()
            bench.wait { bench.isRunning }
            read = bench.holdTheNextRead()
            bench.clock.run(2)
            XCTAssertEqual(read?.reached.wait(timeout: .now() + 5), .success)
            gone = player
        }
        XCTAssertNil(gone)
        XCTAssertFalse(bench.isRunning)
        XCTAssertEqual(bench.screen.clears, 1)
        read?.released.signal()
        bench.wait { bench.isClosed }
        bench.clock.run(20)
    }

    private func autoreleasing(_ work: () -> Void) { work() }

    func testALoopPlaysItsRangeAgainAndAgainWithoutSound() {
        let audio = HeadlessAudio(), loud = Bench(audio: audio), bench = Bench(), url = FixtureMovies.url("film")
        loud.movies.movies["film"] = FixtureMovies.Movie(frames: 10, step: (1, 1), sounds: [(48000, 1, 10, { _, _ in 0.5 })])
        let silent = PortableLoopingVideoPlayer(url: url, range: nil, player: loud.player)
        silent.play()
        loud.wait { audio.outputs.last != nil }
        XCTAssertEqual(audio.outputs.last?.gain, 0)
        silent.invalidate()
        bench.movies.movies["film"] = FixtureMovies.Movie(frames: 10, step: (1, 1))
        var loop: PortableLoopingVideoPlayer? = PortableLoopingVideoPlayer(url: url, range: PlatformMediaRange(start: 2, duration: 1.5), player: bench.player)
        XCTAssertTrue(loop?.videoLayer === bench.screen)
        loop?.play()
        XCTAssertFalse(bench.isRunning)
        for round in 1 ... 4 {
            bench.wait { bench.isRunning }
            XCTAssertEqual(bench.player.currentTime, 2, accuracy: 1e-6)
            bench.clock.run(1)
            XCTAssertEqual(bench.player.currentTime, 3, accuracy: 1e-6)
            bench.clock.run(0.5)
            XCTAssertEqual(bench.ends, round)
        }
        loop?.pause()
        bench.clock.run(5)
        bench.drain()
        XCTAssertFalse(bench.isRunning)
        loop?.play()
        bench.wait { bench.isRunning }
        loop?.invalidate()
        bench.wait { bench.isClosed }
        loop?.play()
        XCTAssertFalse(bench.player.isLoaded || bench.player.isPlaying)
        loop = nil
        bench.clock.run(5)
        XCTAssertTrue(bench.clock.timers.isEmpty)
    }

    func testALoopWithoutARangePlaysTheWholeFilm() {
        for range in [nil, PlatformMediaRange(start: 3, duration: 0), PlatformMediaRange(start: 0, duration: .infinity)] {
            let bench = Bench()
            bench.movies.movies["film"] = FixtureMovies.Movie(frames: 2, step: (1, 1))
            let loop = PortableLoopingVideoPlayer(url: FixtureMovies.url("film"), range: range, player: bench.player)
            loop.play()
            for round in 1 ... 3 {
                bench.wait { bench.isRunning }
                XCTAssertEqual(bench.player.currentTime, 0, accuracy: 1e-6)
                bench.clock.run(1)
                XCTAssertEqual(bench.player.currentTime, 1, accuracy: 1e-6)
                bench.clock.run(1)
                bench.wait { bench.ends == round }
            }
        }
    }

    func testBothPlayersFollowTheSameRules() {
        typealias Rules = PlatformMediaPlaybackRules
        XCTAssertEqual([1.5, -0.1, .nan, .infinity].map(Rules.time), [1.5, 0, 0, 0])
        XCTAssertEqual([0.2, 0, -1, .nan, .infinity].map(Rules.tolerance), [0.2, 0, 0, 0, .infinity])
        XCTAssertEqual([0.5, 0.001, -1, .nan].map(Rules.interval), [0.5, 1.0 / 120, 1.0 / 120, 1])
        XCTAssertEqual([true, false].map(Rules.gravity), [.resizeAspectFill, .resizeAspect])
    }
}
