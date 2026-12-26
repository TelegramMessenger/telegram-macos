import Foundation
@testable import PlatformServices
import XCTest

final class PortableMediaPlayerTests: XCTestCase {
    private final class Surface: PlatformVideoSurface {
        var frame: PlatformVideoFrame?
        var fills = true
        func show(_ frame: PlatformVideoFrame) { self.frame = frame }
        func clear() { frame = nil }
        func setAspectFill(_ fill: Bool) { fills = fill }
    }

    private final class Movie: PlatformMoviePlayback {
        let url: URL
        let screen: PlatformVideoSurface
        let send: (PlatformMoviePlaybackEvent) -> Void
        private let clock: Clock
        private var position = 0.0, startedAt: Double?, end: PlatformObservation?
        private(set) var duration = 0.0
        private(set) var seeks: [Double] = []
        private(set) var isClosed = false
        private(set) var volume: Float = 1
        var completions: [(Bool) -> Void] = []
        var seeksAtOnce = true

        init(_ url: URL, _ screen: PlatformVideoSurface, _ clock: Clock, _ send: @escaping (PlatformMoviePlaybackEvent) -> Void) { (self.url, self.screen, self.clock, self.send) = (url, screen, clock, send) }

        var isRunning: Bool { startedAt != nil }
        var time: Double { min(duration, position + (startedAt.map { clock.time - $0 } ?? 0)) }

        func getReady(_ duration: Double = 10) {
            self.duration = duration
            send(.ready(duration: duration))
        }

        func play() {
            guard startedAt == nil else { return }
            startedAt = clock.time
            end = clock.schedule(duration - position) { [weak self] in
                self?.pause()
                self?.send(.ended)
            }
        }

        func pause() {
            (position, startedAt) = (time, nil)
            end?.cancel()
        }

        func seek(to seconds: Double, tolerance: Double, completion: @escaping (Bool) -> Void) {
            XCTAssertFalse(isRunning)
            seeks.append(seconds)
            position = seconds
            if seeksAtOnce { completion(true) } else { completions.append(completion) }
        }

        func setVolume(_ volume: Float) { self.volume = volume }
        func close() { isClosed = true }
    }

    private final class Clock {
        private(set) var time = 0.0
        private var plans: [(id: Int, due: Double, work: () -> Void)] = []
        private var last = 0

        var isIdle: Bool { plans.isEmpty }

        func schedule(_ delay: Double, _ work: @escaping () -> Void) -> PlatformObservation {
            last += 1
            let id = last
            plans.append((id, time + delay, work))
            return PlatformBlockObservation { [weak self] in self?.plans.removeAll { $0.id == id } }
        }

        func run(_ seconds: Double) {
            let end = time + seconds
            while let next = plans.min(by: { ($0.due, $0.id) < ($1.due, $1.id) }), next.due <= end + 1e-9 {
                plans.removeAll { $0.id == next.id }
                time = max(time, next.due)
                next.work()
            }
            time = end
        }
    }

    private final class Bench {
        let clock = Clock(), surface = Surface(), queue = DispatchQueue(label: "media-player-bench")
        var movies: [Movie] = []
        var refuses = false
        private(set) lazy var player: PortableMediaPlayer = make()
        var ends = 0
        var end: PlatformObservation?

        func make() -> PortableMediaPlayer {
            PortableMediaPlayer(surface: surface, queue: queue, open: { [unowned self] url, screen, _, send in
                guard !refuses else { return nil }
                movies.append(Movie(url, screen, clock, send))
                return movies[movies.count - 1]
            }, schedule: { [clock] in clock.schedule($0, $1) })
        }

        var movie: Movie { movies[movies.count - 1] }

        func load(_ name: String = "film", duration: Double? = 10) {
            if end == nil { end = player.observeDidPlayToEnd { [unowned self] in ends += 1 } }
            player.load(.url(URL(fileURLWithPath: "/\(name).mp4")))
            if let duration { movie.getReady(duration) }
        }

        func drain() { queue.sync {} }
    }

    private static let frame = PlatformVideoFrame(width: 2, height: 2, planes: [UInt8](repeating: 9, count: 6))

    func testAFilmPlaysToItsEndAndSaysSoOnce() {
        let bench = Bench()
        XCTAssertFalse(bench.player.isLoaded)
        XCTAssertEqual(bench.player.currentTime, 0)
        bench.load()
        XCTAssertTrue(bench.player.isLoaded)
        XCTAssertFalse(bench.player.isPlaying)
        XCTAssertEqual(bench.movie.url.lastPathComponent, "film.mp4")
        bench.player.play()
        XCTAssertTrue(bench.player.isPlaying && bench.movie.isRunning)
        bench.clock.run(4)
        XCTAssertEqual(bench.player.currentTime, 4, accuracy: 1e-9)
        bench.player.pause()
        bench.clock.run(3)
        XCTAssertEqual(bench.player.currentTime, 4, accuracy: 1e-9)
        bench.player.play()
        bench.clock.run(7)
        XCTAssertEqual(bench.player.currentTime, 10, accuracy: 1e-9)
        XCTAssertFalse(bench.player.isPlaying)
        XCTAssertEqual(bench.ends, 1)
        bench.player.play()
        XCTAssertFalse(bench.player.isPlaying)
        bench.clock.run(1)
        XCTAssertEqual(bench.ends, 1)
        XCTAssertTrue(bench.clock.isIdle)
    }

    func testAFilmThatIsStillOpeningStartsWhenItIsReady() {
        let bench = Bench()
        bench.load(duration: nil)
        bench.player.seek(to: 3, tolerance: 0, completion: nil)
        bench.player.play()
        XCTAssertTrue(bench.player.isPlaying)
        XCTAssertFalse(bench.movie.isRunning)
        XCTAssertEqual(bench.movie.seeks, [])
        XCTAssertEqual(bench.player.currentTime, 3)
        bench.clock.run(5)
        XCTAssertEqual(bench.player.currentTime, 3)
        bench.movie.getReady()
        XCTAssertEqual(bench.movie.seeks, [3])
        XCTAssertTrue(bench.movie.isRunning)
        bench.clock.run(1)
        XCTAssertEqual(bench.player.currentTime, 4, accuracy: 1e-9)
    }

    func testTheForwardEndStopsTheFilmExactlyThere() {
        let bench = Bench()
        bench.load()
        bench.player.setForwardEndTime(2.5)
        bench.player.play()
        bench.clock.run(2.4)
        XCTAssertTrue(bench.player.isPlaying)
        bench.clock.run(1)
        XCTAssertFalse(bench.player.isPlaying || bench.movie.isRunning)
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
        bench.player.play()
        bench.clock.run(5)
        XCTAssertEqual(bench.ends, 3)
        XCTAssertEqual(bench.player.currentTime, 10)
    }

    func testASeekIsTheTimeAtOnceAndTheFilmPlaysOnAfterIt() {
        let bench = Bench()
        bench.load()
        bench.player.play()
        bench.clock.run(1)
        bench.movie.seeksAtOnce = false
        var answers: [Bool] = []
        bench.player.seek(to: 6, tolerance: 0) { answers.append($0) }
        XCTAssertEqual(bench.player.currentTime, 6)
        XCTAssertTrue(bench.player.isPlaying)
        XCTAssertFalse(bench.movie.isRunning)
        bench.clock.run(1)
        XCTAssertEqual(bench.player.currentTime, 6)
        XCTAssertEqual(answers, [])
        bench.movie.completions[0](true)
        XCTAssertEqual(answers, [true])
        XCTAssertTrue(bench.movie.isRunning)
        bench.clock.run(1)
        XCTAssertEqual(bench.player.currentTime, 7, accuracy: 1e-9)
        bench.player.seek(to: -4, tolerance: 0, completion: nil)
        XCTAssertEqual(bench.player.currentTime, 0)
        bench.player.seek(to: 99, tolerance: 0, completion: nil)
        bench.movie.completions[1](true)
        XCTAssertEqual(bench.movie.seeks, [6, 0, 10])
    }

    func testOnlyTheNewestOfManySeeksReachesTheFilm() {
        let bench = Bench()
        bench.load()
        bench.movie.seeksAtOnce = false
        var answers: [Int: Bool] = [:]
        for index in 1 ... 9 { bench.player.seek(to: Double(index), tolerance: 0) { answers[index] = $0 } }
        XCTAssertEqual(bench.movie.seeks, [1])
        XCTAssertEqual(bench.player.currentTime, 9)
        bench.drain()
        XCTAssertEqual(answers, [2: false, 3: false, 4: false, 5: false, 6: false, 7: false, 8: false])
        bench.movie.completions[0](true)
        XCTAssertEqual(bench.movie.seeks, [1, 9])
        XCTAssertEqual(answers[1], false)
        XCTAssertNil(answers[9])
        bench.movie.completions[1](true)
        XCTAssertEqual(answers[9], true)
        XCTAssertEqual(answers.count, 9)
    }

    func testAnotherFilmTakesThePlaceOfTheFirst() throws {
        let bench = Bench(), frame = try XCTUnwrap(Self.frame)
        bench.load("first")
        let first = bench.movie
        first.screen.show(frame)
        XCTAssertEqual(bench.surface.frame, frame)
        bench.player.setForwardEndTime(2)
        bench.player.updateVolume(0.5)
        first.seeksAtOnce = false
        var answers: [Bool] = []
        bench.player.seek(to: 1, tolerance: 0) { answers.append($0) }
        bench.player.play()
        bench.load("second")
        bench.drain()
        XCTAssertEqual(answers, [false])
        XCTAssertTrue(first.isClosed)
        XCTAssertNil(bench.surface.frame)
        first.screen.show(frame)
        first.completions[0](true)
        first.send(.ended)
        first.send(.failed)
        XCTAssertNil(bench.surface.frame)
        XCTAssertTrue(bench.player.isPlaying && bench.movie.isRunning)
        XCTAssertEqual(bench.movie.volume, 1)
        bench.clock.run(3)
        XCTAssertEqual(bench.player.currentTime, 3, accuracy: 1e-9)
        bench.player.clear()
        XCTAssertFalse(bench.player.isLoaded || bench.player.isPlaying)
        XCTAssertTrue(bench.movie.isClosed)
        XCTAssertEqual(bench.ends, 0)
        XCTAssertTrue(bench.clock.isIdle)
    }

    func testObserversHearTheTimeWhileItPlaysAndAfterAJump() {
        let bench = Bench()
        bench.load()
        var times: [Double] = [], fast = 0
        let slow = bench.player.observePeriodicTime(interval: 0.5) { times.append(($0 * 10).rounded() / 10) }
        let quick = bench.player.observePeriodicTime(interval: 0) { _ in fast += 1 }
        bench.clock.run(2)
        XCTAssertEqual(times, [])
        bench.player.play()
        bench.clock.run(1.2)
        XCTAssertEqual(times, [0, 0.5, 1])
        XCTAssertEqual(Double(fast), 145, accuracy: 2)
        bench.player.seek(to: 5, tolerance: 0, completion: nil)
        XCTAssertEqual(times, [0, 0.5, 1, 5])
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
        XCTAssertTrue(bench.clock.isIdle)
    }

    func testEveryChangeOfThePlayStateIsReportedOnce() throws {
        let bench = Bench()
        var states: [PlatformPlaybackStatus] = []
        func take() -> [PlatformPlaybackStatus] {
            bench.drain()
            defer { states = [] }
            return states
        }
        let observation = try XCTUnwrap(MemoryMediaControls().observePlayback(bench.player.underlyingPlayer) { states.append($0) })
        bench.load(duration: nil)
        bench.player.play()
        bench.player.play()
        XCTAssertEqual(take(), [.waitingToPlayAtSpecifiedRate])
        bench.movie.getReady()
        XCTAssertEqual(take(), [.playing])
        bench.clock.run(1)
        bench.player.seek(to: 5, tolerance: 0, completion: nil)
        XCTAssertEqual(take(), [.waitingToPlayAtSpecifiedRate, .playing])
        bench.movie.seeksAtOnce = false
        bench.player.seek(to: 6, tolerance: 0, completion: nil)
        bench.player.seek(to: 7, tolerance: 0, completion: nil)
        XCTAssertEqual(take(), [.waitingToPlayAtSpecifiedRate])
        bench.movie.completions[0](true)
        XCTAssertEqual(take(), [])
        bench.movie.completions[1](true)
        XCTAssertEqual(take(), [.playing])
        bench.player.pause()
        bench.player.pause()
        bench.player.seek(to: 8, tolerance: 0, completion: nil)
        bench.movie.completions[2](true)
        XCTAssertEqual(take(), [.paused])
        bench.player.play()
        bench.clock.run(5)
        XCTAssertEqual(bench.ends, 1)
        XCTAssertEqual(take(), [.playing, .paused])
        bench.load("second")
        bench.player.play()
        bench.load("third", duration: nil)
        bench.movie.send(.failed)
        XCTAssertEqual(take(), [.playing, .waitingToPlayAtSpecifiedRate, .paused])
        observation.cancel()
        bench.load("fourth")
        bench.player.play()
        XCTAssertEqual(take(), [])
    }

    func testAPlayStateObserverHearsNothingFromBeforeItsStart() {
        let bench = Bench()
        var states: [PlatformPlaybackStatus] = []
        bench.load()
        bench.player.play()
        bench.queue.suspend()
        bench.player.pause()
        let observation = bench.player.observePlayback { states.append($0) }
        bench.queue.resume()
        bench.drain()
        XCTAssertEqual(states, [])
        bench.player.play()
        bench.drain()
        XCTAssertEqual(states, [.playing])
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
        bench.player.play()
        bench.clock.run(8)
        XCTAssertEqual(count, 3)
        XCTAssertFalse(bench.player.isLoaded)
        XCTAssertTrue(bench.clock.isIdle)
    }

    func testAnObserverThatIsCancelledByAnotherHearsNothingMore() {
        let bench = Bench()
        bench.load()
        var others = 0, token: PlatformObservation?, end: PlatformObservation?
        let first = bench.player.observePeriodicTime(interval: 20) { _ in token?.cancel() }
        token = bench.player.observePeriodicTime(interval: 20) { _ in others += 1 }
        let firstEnd = bench.player.observeDidPlayToEnd { end?.cancel() }
        end = bench.player.observeDidPlayToEnd { others += 1 }
        bench.player.play()
        bench.clock.run(11)
        XCTAssertEqual(others, 0)
        XCTAssertEqual(bench.ends, 1)
        first.cancel()
        firstEnd.cancel()
    }

    func testAFilmThatIsReplacedAtItsEndDoesNotEndTheNext() {
        let bench = Bench()
        bench.load("first")
        let token = bench.player.observePeriodicTime(interval: 20) { [player = bench.player] time in
            if time == 10 { player.load(.url(URL(fileURLWithPath: "/second.mp4"))) }
        }
        bench.player.play()
        bench.clock.run(11)
        XCTAssertEqual(bench.movies.count, 2)
        XCTAssertEqual(bench.ends, 0)
        token.cancel()
    }

    func testTheVolumeIsMadeOfTheMixTheVolumeAndMute() {
        let bench = Bench()
        bench.player.volume = 0.5
        bench.load(duration: nil)
        XCTAssertEqual(bench.movie.volume, 0.5)
        bench.player.updateVolume(0.5)
        XCTAssertEqual(bench.movie.volume, 0.25)
        bench.player.updateAudioVolumes(muted: false, trackVolumes: [1: 0.8])
        XCTAssertEqual(bench.movie.volume, 0.4, accuracy: 1e-6)
        bench.player.updateAudioVolumes(muted: true, trackVolumes: [1: 0.8])
        XCTAssertEqual(bench.movie.volume, 0)
        bench.player.updateAudioVolumes(muted: false, trackVolumes: [:])
        bench.player.isMuted = true
        XCTAssertEqual(bench.movie.volume, 0)
        bench.player.isMuted = false
        XCTAssertEqual(bench.movie.volume, 0.5)
        for (volume, expected) in [(Float(7), Float(1)), (-1, 0), (.nan, 0)] {
            bench.player.volume = volume
            XCTAssertEqual(bench.movie.volume, expected)
        }
    }

    func testAFilmThatFailsStopsAndDoesNotStartAgain() {
        let bench = Bench()
        bench.load(duration: nil)
        var answers: [Bool] = []
        bench.player.seek(to: 1, tolerance: 0) { answers.append($0) }
        bench.player.play()
        bench.movie.send(.failed)
        XCTAssertEqual(answers, [false])
        XCTAssertTrue(bench.player.isLoaded)
        XCTAssertFalse(bench.player.isPlaying)
        bench.player.play()
        bench.player.seek(to: 2, tolerance: 0) { answers.append($0) }
        bench.drain()
        XCTAssertFalse(bench.player.isPlaying)
        XCTAssertEqual(answers, [false, false])
        XCTAssertEqual(bench.ends, 0)
    }

    func testAFileThatCannotBeOpenedLeavesAnEmptyPlayer() {
        let bench = Bench()
        bench.refuses = true
        bench.load(duration: nil)
        XCTAssertFalse(bench.player.isLoaded)
        var answers: [Bool] = []
        bench.player.seek(to: 1, tolerance: 0) { answers.append($0) }
        bench.player.setForwardEndTime(1)
        bench.drain()
        XCTAssertEqual(answers, [false])
        XCTAssertEqual(bench.player.currentTime, 0)
    }

    func testThePictureFillsOrFits() {
        let bench = Bench()
        XCTAssertTrue(bench.player.videoLayer === bench.surface)
        bench.player.setAspectFill(false)
        XCTAssertFalse(bench.surface.fills)
        bench.player.videoGravity = .resizeAspectFill
        XCTAssertTrue(bench.surface.fills)
    }

    func testAPlayerThatIsGoneClosesItsFilm() {
        let bench = Bench()
        weak var gone: PortableMediaPlayer?
        autoreleasing {
            let player = bench.make()
            player.load(.url(URL(fileURLWithPath: "/film.mp4")))
            bench.movie.getReady()
            _ = player.observePeriodicTime(interval: 0.1) { _ in }
            player.setForwardEndTime(5)
            player.play()
            gone = player
        }
        XCTAssertNil(gone)
        XCTAssertTrue(bench.movie.isClosed)
        bench.clock.run(20)
    }

    private func autoreleasing(_ work: () -> Void) { work() }

    func testALoopPlaysItsRangeAgainAndAgainWithoutSound() {
        let bench = Bench()
        var loop: PortableLoopingVideoPlayer? = PortableLoopingVideoPlayer(url: URL(fileURLWithPath: "/loop.mp4"), range: PlatformMediaRange(start: 2, duration: 1.5), player: bench.make())
        XCTAssertTrue(loop?.videoLayer === bench.surface)
        XCTAssertEqual(bench.movie.volume, 0)
        loop?.play()
        XCTAssertFalse(bench.movie.isRunning)
        bench.movie.getReady()
        XCTAssertTrue(bench.movie.isRunning)
        bench.clock.run(1)
        XCTAssertEqual(bench.movie.time, 3, accuracy: 1e-9)
        bench.clock.run(5)
        XCTAssertEqual(bench.movie.seeks, [2, 2, 2, 2, 2])
        XCTAssertEqual(bench.movie.time, 2, accuracy: 1e-6)
        loop?.pause()
        bench.clock.run(5)
        XCTAssertFalse(bench.movie.isRunning)
        loop?.play()
        XCTAssertTrue(bench.movie.isRunning)
        loop?.invalidate()
        XCTAssertTrue(bench.movie.isClosed)
        loop?.play()
        XCTAssertEqual(bench.movies.count, 1)
        loop = nil
        bench.clock.run(5)
        XCTAssertTrue(bench.clock.isIdle)
    }

    func testALoopWithoutARangePlaysTheWholeFilm() {
        for range in [nil, PlatformMediaRange(start: 3, duration: 0), PlatformMediaRange(start: 0, duration: .infinity)] {
            let bench = Bench(), loop = PortableLoopingVideoPlayer(url: URL(fileURLWithPath: "/loop.mp4"), range: range, player: bench.make())
            bench.movie.getReady(2)
            loop.play()
            bench.clock.run(7)
            XCTAssertEqual(bench.movie.seeks, [0, 0, 0])
            XCTAssertEqual(bench.movie.time, 1, accuracy: 1e-6)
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
