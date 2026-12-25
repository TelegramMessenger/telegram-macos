import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsMediaControlsTests: XCTestCase {
    private class RecordedHost {
        var calls: [String] = []
        var state: WindowsMediaState?
        var accepts = true
        var clearCount = 0
        var onApply: (() -> Void)?
        var handler: ((WindowsMediaEvent) -> Void)?

        func apply(_ state: WindowsMediaState, changes: WindowsMediaChanges) -> Bool {
            let names: [(WindowsMediaChanges, String)] = [(.playback, "playback"), (.display, "display"), (.buttons, "buttons"), (.timeline, "timeline")]
            calls.append(names.filter { changes.contains($0.0) }.map(\.1).joined(separator: " "))
            self.state = state
            let action = onApply
            onApply = nil
            action?()
            return accepts
        }

        func clear() {
            calls.append("clear")
            clearCount += 1
        }

        func observe(_ handler: @escaping (WindowsMediaEvent) -> Void) -> PlatformObservation {
            self.handler = handler
            return PlatformBlockObservation { [weak self] in self?.handler = nil }
        }

        func takeCalls() -> [String] {
            defer { calls = [] }
            return calls
        }
    }

    private final class LegacyHost: RecordedHost, WindowsMediaHost {}

    private final class ArtworkHost: RecordedHost, WindowsMediaHost {
        let supportsArtwork = true
        var artwork: [Data?] = []

        func apply(_ state: WindowsMediaState, artwork: Data?, changes: WindowsMediaChanges) -> Bool {
            self.artwork.append(artwork)
            return apply(state, changes: changes)
        }
    }

    private let everything = "playback display buttons timeline"
    private let host = LegacyHost()
    private var clock = 100.0
    private var timers: [Int: (at: Double, action: () -> Void)] = [:]
    private var lastTimer = 0
    private var controls: WindowsMediaControls!
    private var observation: PlatformObservation?
    private var received: [PlatformMediaCommand] = []

    override func setUp() {
        super.setUp()
        controls = WindowsMediaControls(host: host, now: { [unowned self] in self.clock }, schedule: { [unowned self] delay, action in
            self.lastTimer += 1
            let id = self.lastTimer
            self.timers[id] = (self.clock + delay, action)
            return PlatformBlockObservation { [weak self] in self?.timers[id] = nil }
        })
        observation = controls.observeCommands { [unowned self] in
            self.received.append($0)
            return true
        }
    }

    override func tearDown() {
        controls = nil
        super.tearDown()
    }

    private func publish(_ title: String = "Song", artist: String? = "Artist", kind: PlatformNowPlaying.Kind = .audio, state: PlatformNowPlaying.State = .playing, duration: Double = 60, elapsed: Double = 0, rate: Double = 1, artwork: PlatformImage? = nil) {
        controls.publish(PlatformNowPlaying(title: title, artist: artist, kind: kind, state: state, duration: duration, elapsed: elapsed, rate: rate, artwork: artwork))
    }

    private func image(_ color: [UInt8], width: Int = 1, height: Int = 1) throws -> PlatformImage {
        let pixels = Data((0 ..< width * height).flatMap { _ in color })
        return try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: pixels)))
    }

    private func send(_ event: WindowsMediaEvent) -> [PlatformMediaCommand] {
        received = []
        host.handler?(event)
        return received
    }

    private func wait(_ seconds: Double) {
        let end = clock + seconds
        while let (id, timer) = timers.filter({ $0.value.at <= end }).min(by: { $0.value.at < $1.value.at }) {
            clock = timer.at
            timers[id] = nil
            timer.action()
        }
        clock = end
    }

    func testTheFirstItemShowsEverything() throws {
        controls.setAvailable([.nextTrack, .seek])
        XCTAssertEqual(host.takeCalls(), [])
        publish("So\0ng", elapsed: 1.5, rate: 2)
        XCTAssertEqual(host.takeCalls(), [everything])
        let state = try XCTUnwrap(host.state)
        XCTAssertEqual(state.status.rawValue, 3)
        XCTAssertEqual(state.rate, 2)
        XCTAssertEqual([state.display.title, state.display.artist], ["Song", "Artist"])
        XCTAssertEqual(state.display.type.rawValue, 1)
        XCTAssertEqual([state.isNextEnabled, state.isPreviousEnabled], [true, false])
        XCTAssertEqual([state.timeline.position, state.timeline.end, state.timeline.minimumSeek, state.timeline.maximumSeek], [15_000_000, 600_000_000, 0, 600_000_000])
        publish("Clip", artist: nil, kind: .video, state: .stopped, rate: 0)
        XCTAssertEqual(host.state?.display.type.rawValue, 2)
        XCTAssertEqual(host.state?.display.artist, "")
        XCTAssertEqual(host.state?.status.rawValue, 2)
    }

    func testOnlyTheChangedPartsAreSent() {
        publish()
        _ = host.takeCalls()
        publish()
        controls.setAvailable([])
        XCTAssertEqual(host.takeCalls(), [])
        controls.setAvailable([.nextTrack, .previousTrack])
        controls.setAvailable([.nextTrack, .previousTrack, .seek])
        publish("Next")
        publish("Next", state: .paused, rate: 0)
        XCTAssertEqual(host.takeCalls(), ["buttons", "timeline", "display timeline", "playback timeline"])
        XCTAssertEqual(host.state?.status.rawValue, 4)
        XCTAssertEqual(host.state?.rate, 1)
    }

    func testTheTimelineIsRefreshedWhilePlaying() {
        publish(duration: 12, rate: 1)
        _ = host.takeCalls()
        wait(4.9)
        XCTAssertEqual(host.takeCalls(), [])
        wait(0.2)
        XCTAssertEqual(host.takeCalls(), ["timeline"])
        XCTAssertEqual(host.state?.timeline.position, 50_000_000)
        wait(60)
        XCTAssertEqual(host.takeCalls(), ["timeline", "timeline"])
        XCTAssertEqual(host.state?.timeline.position, 120_000_000)
        XCTAssertTrue(timers.isEmpty)
    }

    func testAButtonChangeDoesNotPutOffTheRefresh() {
        publish()
        wait(4)
        controls.setAvailable(.nextTrack)
        _ = host.takeCalls()
        wait(1)
        XCTAssertEqual(host.takeCalls(), ["timeline"])
        XCTAssertEqual(timers.count, 1)
    }

    func testNothingIsRefreshedWhilePausedBufferingOrWithoutALength() {
        for (state, duration, rate) in [(.paused, 60, 0), (.playing, 60, 0), (.playing, .infinity, 1)] as [(PlatformNowPlaying.State, Double, Double)] {
            publish(state: state, duration: duration, elapsed: 10, rate: rate)
            XCTAssertTrue(timers.isEmpty, "\(state) \(duration)")
        }
        publish()
        XCTAssertEqual(timers.count, 1)
        controls.publish(nil)
        XCTAssertTrue(timers.isEmpty)
    }

    func testTheTimelineStaysAtTheEndUntilReplay() {
        for duration in [0.0, 60.0] {
            publish(duration: duration, elapsed: duration)
            _ = host.takeCalls()
            wait(1)
            publish(duration: duration, elapsed: duration)
            XCTAssertEqual(host.takeCalls(), [])
            wait(1)
            controls.setAvailable([.nextTrack])
            XCTAssertEqual(host.takeCalls(), ["buttons"])
            XCTAssertTrue(timers.isEmpty)
            controls.setAvailable([])
        }
        publish(elapsed: 0)
        XCTAssertEqual(host.takeCalls(), ["buttons", "timeline"])
        XCTAssertEqual(timers.count, 1)
    }

    func testReplayingAShortTrackRestartsTimelineUpdates() {
        publish(duration: 0.4, elapsed: 0.4)
        XCTAssertTrue(timers.isEmpty)
        _ = host.takeCalls()
        publish(duration: 0.4, elapsed: 0)
        XCTAssertEqual(host.takeCalls(), ["timeline"])
        XCTAssertEqual(host.state?.timeline.position, 0)
        XCTAssertEqual(timers.count, 1)
        wait(5)
        XCTAssertEqual(host.state?.timeline.position, 4_000_000)
        XCTAssertTrue(timers.isEmpty)
    }

    func testFrequentPositionUpdatesKeepTheScheduledRefreshAndLatestPosition() {
        publish(duration: 180)
        for tick in 1...1200 {
            let time = Double(tick) * 0.05
            wait(100 + time - clock)
            publish(duration: 180, elapsed: time + 0.05)
        }
        XCTAssertEqual(lastTimer, 13)
        XCTAssertEqual(timers.count, 1)
        XCTAssertEqual(host.state?.timeline.position, 600_500_000)
        publish(state: .paused, duration: 180, elapsed: 60.05, rate: 0)
        XCTAssertTrue(timers.isEmpty)
        XCTAssertEqual(host.state?.status, .paused)
    }

    func testClearingDuringScheduleCancelsTheLateObservation() {
        var active: Set<Int> = [], nextID = 0
        var control: WindowsMediaControls!
        control = WindowsMediaControls(host: host, now: { 100 }, schedule: { _, _ in
            nextID += 1
            let id = nextID
            active.insert(id)
            if id == 1 { control.publish(nil) }
            return PlatformBlockObservation { _ = active.remove(id) }
        })
        control.publish(PlatformNowPlaying(title: "Clip", kind: .audio, state: .playing, duration: 60, elapsed: 0, rate: 1))
        XCTAssertEqual(host.takeCalls(), [everything, "clear"])
        XCTAssertTrue(active.isEmpty)
        control = nil
    }

    func testReplacingDuringScheduleKeepsOnlyTheNewObservation() {
        var active: Set<Int> = [], nextID = 0
        var control: WindowsMediaControls!
        var time = 100.0
        control = WindowsMediaControls(host: host, now: { time }, schedule: { _, _ in
            nextID += 1
            let id = nextID
            active.insert(id)
            if id == 1 {
                time += 1
                control.publish(PlatformNowPlaying(title: "New", kind: .audio, state: .playing, duration: 60, elapsed: 20, rate: 1))
            }
            return PlatformBlockObservation { _ = active.remove(id) }
        })
        control.publish(PlatformNowPlaying(title: "Old", kind: .audio, state: .playing, duration: 60, elapsed: 0, rate: 1))
        XCTAssertEqual(active, [2])
        XCTAssertEqual(host.state?.display.title, "New")
        control.publish(nil)
        XCTAssertTrue(active.isEmpty)
        control = nil
    }

    func testCancelledCallbackDoesNotReplaceTheCurrentTimer() {
        publish()
        let stale = timers.values.first?.action
        XCTAssertNotNil(stale)
        clock += 1
        publish("New", elapsed: 10)
        XCTAssertEqual(lastTimer, 2)
        XCTAssertEqual(Set(timers.keys), [2])
        stale?()
        XCTAssertEqual(lastTimer, 2)
        XCTAssertEqual(Set(timers.keys), [2])
        XCTAssertEqual(host.state?.display.title, "New")
        wait(5)
        XCTAssertEqual(host.state?.timeline.position, 150_000_000)
    }

    func testOnlyJumpsMoveTheTimeline() {
        publish()
        _ = host.takeCalls()
        clock += 3
        publish(elapsed: 3.3)
        XCTAssertEqual(host.takeCalls(), [])
        publish(elapsed: 30)
        XCTAssertEqual(host.takeCalls(), ["timeline"])
        XCTAssertEqual(host.state?.timeline.position, 300_000_000)
        publish(elapsed: 30, rate: 0)
        clock += 4
        publish(elapsed: 30)
        XCTAssertEqual(host.takeCalls(), ["timeline", "timeline"])
        XCTAssertEqual(host.state?.timeline.position, 300_000_000)
    }

    func testButtonsBecomeCommands() {
        XCTAssertEqual(send(.button(0)), [])
        publish()
        XCTAssertEqual([0, 1, 2].flatMap { send(.button($0)) }, [.play, .pause, .pause])
        XCTAssertEqual([3, 4, 5, 6, 7, 8, 9, -1, 100].flatMap { send(.button($0)) }, [])
        controls.setAvailable([.nextTrack, .previousTrack])
        XCTAssertEqual([6, 7].flatMap { send(.button($0)) }, [.nextTrack, .previousTrack])
        observation?.cancel()
        XCTAssertEqual(send(.button(0)), [])
    }

    func testARequestedPositionMustBeInsideTheTrack() {
        publish(duration: 60)
        XCTAssertEqual(send(.positionRequested(10_000_000)), [])
        controls.setAvailable(.seek)
        XCTAssertEqual([0, 25_000_000, 600_000_000].flatMap { send(.positionRequested($0)) }, [.seek(0), .seek(2.5), .seek(60)])
        XCTAssertEqual([-1, 600_000_001, .min, .max].flatMap { send(.positionRequested($0)) }, [])
        publish(duration: .infinity)
        XCTAssertEqual(send(.positionRequested(0)), [])
        XCTAssertEqual(host.state?.timeline.end, 0)
    }

    func testAnUnseekableTrackHasNoSeekRange() {
        publish(elapsed: 10)
        XCTAssertEqual(host.state?.timeline.minimumSeek, 100_000_000)
        XCTAssertEqual(host.state?.timeline.maximumSeek, 100_000_000)
    }

    func testARefusedStateIsSentAgainInFull() {
        host.accepts = false
        publish()
        XCTAssertEqual(host.takeCalls(), [everything])
        XCTAssertEqual(send(.button(0)), [])
        XCTAssertTrue(timers.isEmpty)
        host.accepts = true
        publish()
        XCTAssertEqual(host.takeCalls(), [everything])
        XCTAssertEqual(send(.button(0)), [.play])
    }

    func testChangesDuringAnUpdateFollowIt() {
        host.onApply = { [unowned self] in self.publish("Next") }
        publish()
        XCTAssertEqual(host.takeCalls(), [everything, "display timeline"])
        XCTAssertEqual(host.state?.display.title, "Next")
        host.onApply = { [unowned self] in self.controls.publish(nil) }
        publish("Last")
        XCTAssertEqual(host.takeCalls(), ["display timeline", "clear"])
        XCTAssertEqual(send(.button(0)), [])
    }

    func testArtworkFollowsTheTrackWithoutTouchingItsTimeline() throws {
        let host = ArtworkHost()
        controls = WindowsMediaControls(host: host, now: { 0 }, schedule: { _, _ in PlatformBlockObservation {} })
        let red = try image([255, 0, 0, 255]), blue = try image([0, 0, 255, 255])
        let redPNG = PlatformPNG.encode(red, side: 512), bluePNG = PlatformPNG.encode(blue, side: 512)
        XCTAssertNotNil(redPNG)
        XCTAssertNotEqual(redPNG, bluePNG)

        publish()
        publish(artwork: red)
        publish(artwork: red)
        publish(state: .paused, artwork: red)
        publish(state: .paused, artwork: blue)
        publish("Next", state: .paused)
        publish("Last", state: .paused, artwork: red)

        XCTAssertEqual(host.takeCalls(), [everything, "display", "playback timeline", "display", "display timeline", "display timeline"])
        XCTAssertEqual(host.artwork, [nil, redPNG, nil, bluePNG, nil, redPNG])
    }

    func testLargeArtworkIsReducedAndKeepsItsProportions() throws {
        let host = ArtworkHost()
        controls = WindowsMediaControls(host: host, now: { 0 }, schedule: { _, _ in PlatformBlockObservation {} })
        try publish(artwork: image([10, 20, 30, 255], width: 1024, height: 256))
        let png = try XCTUnwrap(host.artwork.first ?? nil)
        XCTAssertEqual([UInt8](png[16 ..< 24]), [0, 0, 2, 0, 0, 0, 0, 128])
    }

    func testArtworkThatCannotBeReadLeavesTheTrack() {
        final class Unreadable: PlatformImageStorage {
            func pixels() -> PlatformPixels? { nil }
        }
        let host = ArtworkHost()
        controls = WindowsMediaControls(host: host)
        publish(artwork: PlatformImage(width: 8, height: 8, storage: Unreadable()))
        XCTAssertEqual(host.takeCalls(), [everything])
        XCTAssertEqual(host.artwork, [nil])
        XCTAssertEqual(host.state?.display.title, "Song")
    }

    func testArtworkReturnsWithTheControlsAndIsReleasedWithTheItem() throws {
        let host = ArtworkHost()
        controls = WindowsMediaControls(host: host)
        host.accepts = false
        weak var storage: PlatformImageStorage?
        let png: Data?
        do {
            let cover = try image([255, 0, 0, 255])
            storage = cover.storage
            png = PlatformPNG.encode(cover, side: 512)
            publish(artwork: cover)
        }
        host.accepts = true
        host.handler?(.controlsAvailable)
        XCTAssertEqual(host.takeCalls(), [everything, everything])
        XCTAssertNotNil(png)
        XCTAssertEqual(host.artwork, [png, png])
        XCTAssertNotNil(storage)
        controls.publish(nil)
        XCTAssertNil(storage)
    }

    func testAHostWithoutArtworkIsNotAskedToShowIt() throws {
        publish()
        try publish(artwork: image([255, 0, 0, 255]))
        publish()
        XCTAssertEqual(host.takeCalls(), [everything])
    }

    func testTheItemReturnsWithTheControls() {
        publish()
        _ = host.takeCalls()
        XCTAssertEqual(send(.controlsLost), [])
        XCTAssertEqual(send(.button(0)), [])
        host.handler?(.controlsAvailable)
        XCTAssertEqual(host.takeCalls(), [everything])
        host.onApply = { [unowned self] in self.host.handler?(.controlsLost) }
        publish("Next")
        XCTAssertEqual(host.takeCalls(), ["display timeline"])
        XCTAssertEqual(send(.button(0)), [])
        host.handler?(.controlsAvailable)
        XCTAssertEqual(host.takeCalls(), [everything])
        controls.publish(nil)
        controls.publish(nil)
        host.handler?(.controlsAvailable)
        XCTAssertEqual(host.takeCalls(), ["clear"])
    }

    func testLostControlsStayInactiveUntilTheHostReturns() {
        publish()
        _ = host.takeCalls()
        let staleRefresh = timers.values.first?.action
        XCTAssertNotNil(staleRefresh)
        host.handler?(.controlsLost)
        XCTAssertTrue(timers.isEmpty)
        staleRefresh?()
        publish("Next")
        controls.setAvailable([.nextTrack])
        wait(10)
        XCTAssertEqual(send(.button(0)), [])
        XCTAssertTrue(host.takeCalls().isEmpty)
        host.handler?(.controlsAvailable)
        XCTAssertEqual(host.takeCalls(), [everything])
        XCTAssertEqual(host.state?.display.title, "Next")
        XCTAssertEqual(host.state?.isNextEnabled, true)
        XCTAssertEqual(timers.count, 1)
    }

    func testReleasingTheControlsClearsTheItemAndTheTimer() {
        publish()
        controls = nil
        XCTAssertNil(host.handler)
        XCTAssertTrue(timers.isEmpty)
        XCTAssertEqual(host.clearCount, 1)
    }

    func testUpdatesFromSeveralThreadsEndWithTheLastItem() {
        let controls = WindowsMediaControls(host: host)
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            controls.publish(PlatformNowPlaying(title: "\(index)", kind: .audio, state: .playing, duration: 60, elapsed: 0, rate: 1))
            controls.setAvailable(index % 2 == 0 ? .nextTrack : .seek)
        }
        controls.publish(PlatformNowPlaying(title: "last", kind: .audio, state: .playing, duration: 60, elapsed: 0, rate: 1))
        XCTAssertEqual(host.state?.display.title, "last")
        controls.publish(nil)
        XCTAssertEqual(host.calls.last, "clear")
    }

    func testTheDefaultScheduleRunsAndCancels() {
        let ran = expectation(description: "ran")
        let kept = WindowsMediaControls.scheduleOnBackgroundQueue(0.01) { ran.fulfill() }
        WindowsMediaControls.scheduleOnBackgroundQueue(0.05) { XCTFail("cancelled") }.cancel()
        wait(for: [ran], timeout: 5)
        Thread.sleep(forTimeInterval: 0.1)
        kept.cancel()
    }
}
