import Foundation
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import VideoTrimming
#if os(macOS)
import PlatformMac
#endif

final class VideoTrimTimelineTests: XCTestCase {
    private final class TestPlayer {}
    private final class Box<T> {
        var value: T
        init(_ value: T) {
            self.value = value
        }
    }

    private func makeTimeline(trimStart: Double = 0, trimEnd: Double = 10) -> VideoTrimTimeline {
        let timeline = VideoTrimTimeline(id: "scrubber")
        timeline.setWidth(400)
        timeline.update(duration: 10, trimStart: trimStart, trimEnd: trimEnd, position: trimStart)
        return timeline
    }

    private func latest(_ timeline: VideoTrimTimeline) -> (record: LoomRecord, disposable: Disposable, box: Box<Value>) {
        let box = Box<Value>(.null)
        let disposable = timeline.state.start(next: { box.value = $0 })
        return (record(box), disposable, box)
    }

    private func record(_ box: Box<Value>) -> LoomRecord {
        guard case let .record(record) = box.value else { XCTFail("the timeline publishes a record"); return LoomRecord() }
        return record
    }

    private func playhead(_ record: LoomRecord) -> LoomRecord { record.nested("playhead") }

    private func generation(_ timeline: VideoTrimTimeline) -> Int {
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        return Int(state.record.nested("thumbs").value("generation") ?? 0)
    }

    func testInitialRecordDescribesTheStripGeometry() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        XCTAssertEqual(state.record["w"]?.asDouble, 400)
        XCTAssertEqual(state.record["h"]?.asDouble, 48)
        XCTAssertEqual(state.record["stripY"]?.asDouble, 4)
        XCTAssertEqual(state.record["stripH"]?.asDouble, 40)
        XCTAssertEqual(state.record["frame"]?.isTruthy, true)
        XCTAssertEqual(state.record["canTrim"]?.isTruthy, true)
        XCTAssertEqual(state.record["color"]?.asString, "#ffffff")
        let head = playhead(state.record)
        XCTAssertEqual(head.value("x"), 11)
        XCTAssertEqual(head.value("h"), 48)
        XCTAssertEqual(head.value("moving"), 0)
    }

    func testPlayPublishesOneLinearRunUntilTheEndOfTheTrim() {
        let timeline = makeTimeline(trimStart: 2, trimEnd: 8)
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.play(from: 2)
        let head = playhead(record(state.box))
        XCTAssertEqual(head.value("moving"), 1)
        XCTAssertEqual(head.value("from"), 86)
        XCTAssertEqual(head.value("x"), 311)
        XCTAssertEqual(head.value("duration"), 6)
        XCTAssertGreaterThan(head.value("run") ?? 0, 0)
    }

    func testEachPlayStartsANewRunAndAPositionStopsIt() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.play(from: 0)
        let first = playhead(record(state.box)).value("run") ?? 0
        timeline.play(from: 0)
        let second = playhead(record(state.box)).value("run") ?? 0
        XCTAssertGreaterThan(second, first)
        timeline.setPosition(5)
        let still = playhead(record(state.box))
        XCTAssertEqual(still.value("moving"), 0)
        XCTAssertEqual(still.value("x"), 199)
        XCTAssertEqual(still.value("duration"), 0)
    }

    func testPlayAtTheEndOfTheTrimDoesNotRun() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.play(from: 10)
        XCTAssertEqual(playhead(record(state.box)).value("moving"), 0)
    }

    func testPressSeeksThroughTheCallbacks() {
        let timeline = makeTimeline()
        var events: [String] = []
        timeline.onBeginSeeking = { events.append("begin") }
        timeline.onSeek = { events.append("seek \(Int($0 * 100))") }
        timeline.onEndSeeking = { events.append("end") }
        timeline.press(x: 200)
        XCTAssertEqual(timeline.position, 5, accuracy: 0.0001)
        timeline.move(dx: 40)
        timeline.release(x: 240)
        XCTAssertEqual(events, ["begin", "seek 500", "seek 606", "end"])
    }

    func testPressDuringPlaybackStopsTheRun() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.play(from: 0)
        timeline.press(x: 200)
        let head = playhead(record(state.box))
        XCTAssertEqual(head.value("moving"), 0)
        XCTAssertEqual(head.value("x"), 199)
    }

    func testStepUsesThePlayingPositionAfterTheHold() {
        let timeline = makeTimeline(trimStart: 2, trimEnd: 8)
        let now = clocked(timeline)
        var seeks: [Double] = []
        timeline.onSeek = { seeks.append($0) }
        for forward in [true, false] {
            timeline.play(from: 2, after: 1)
            now.value += 4
            XCTAssertEqual(timeline.position, 5)
            timeline.step(forward: forward)
            XCTAssertFalse(timeline.isRunning)
        }
        XCTAssertEqual(seeks, [5.25, 4.75])
    }

    func testDraggingTheMovingStoryPlayheadSeeksInsteadOfTrimming() {
        let timeline = makeTimeline(trimStart: 2, trimEnd: 8)
        let now = clocked(timeline)
        timeline.usesStoryTrimming = true
        var seeks: [Double] = []
        timeline.onSeek = { seeks.append($0) }
        timeline.onBeginTrimming = { XCTFail("Dragging the playhead should not move the trim range") }
        timeline.play(from: 2)
        now.value += 3
        timeline.press(x: 200)
        timeline.move(dx: 37.6)
        timeline.release(x: 237.6)
        XCTAssertEqual(seeks, [5, 6])
        XCTAssertFalse(timeline.isInteracting)
    }

    func testTrimDragHidesThePlayheadAndColoursTheFrame() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        var trims: [String] = []
        timeline.onTrim = { start, end, isRight in trims.append("\(Int(start * 100)) \(Int(end * 100)) \(isRight)") }
        timeline.press(x: 6)
        XCTAssertEqual(record(state.box)["color"]?.asString, "#f8d74a")
        XCTAssertEqual(playhead(record(state.box)).value("hidden"), 1)
        timeline.move(dx: 100)
        XCTAssertEqual(trims.count, 1)
        XCTAssertEqual(trims.first, "265 1000 false")
        timeline.release(x: 106)
        XCTAssertEqual(playhead(record(state.box)).value("hidden"), 0)
    }

    func testWidthChangeKeepsAnActiveRunFromItsEstimatedPosition() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.play(from: 0)
        let first = playhead(record(state.box)).value("run") ?? 0
        timeline.setWidth(300)
        let head = playhead(record(state.box))
        XCTAssertEqual(record(state.box)["w"]?.asDouble, 300)
        XCTAssertEqual(head.value("moving"), 1)
        XCTAssertGreaterThan(head.value("run") ?? 0, first)
    }

    func testCollapsedAndDisabledFlagsReachTheRecord() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.isCollapsedTrack = true
        XCTAssertEqual(record(state.box)["collapsed"]?.isTruthy, true)
        XCTAssertEqual(record(state.box)["frame"]?.isTruthy, false)
        XCTAssertEqual(record(state.box)["stripH"]?.asDouble, 44)
        timeline.isCollapsedTrack = false
        timeline.isEnabled = false
        XCTAssertEqual(record(state.box)["enabled"]?.isTruthy, false)
        XCTAssertEqual(record(state.box)["canTrim"]?.isTruthy, false)
    }

    func testSelectingACollapsedTrack() {
        let timeline = makeTimeline()
        var selected = 0
        timeline.onSelectTrack = { selected += 1 }
        timeline.activate()
        XCTAssertEqual(selected, 0)
        timeline.isCollapsedTrack = true
        timeline.activate()
        XCTAssertEqual(selected, 1)
    }

    func testEmptyThumbnailRequestCanRetryAndSuccessfulRequestsAreReused() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        var calls = 0
        func request(scale: CGFloat) {
            timeline.requestThumbnails(displaySize: CGSize(width: 16, height: 9), scale: scale) { size, count in
                XCTAssertEqual(size, CGSize(width: 72, height: 40))
                XCTAssertEqual(count, 6)
                calls += 1
                return .single(calls == 1 ? [] : [.empty])
            }
        }
        request(scale: 1)
        request(scale: 1)
        request(scale: 1)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(record(state.box).nested("thumbs").value("count"), 1)
        request(scale: 2)
        XCTAssertEqual(calls, 3)
        timeline.cancelThumbnails()
        request(scale: 2)
        XCTAssertEqual(calls, 4)
    }

    func testReplacingAThumbnailRequestDuringStartKeepsTheNewSubscription() {
        let timeline = makeTimeline()
        let display = CGSize(width: 16, height: 9)
        var disposed: [Int] = []
        timeline.requestThumbnails(displaySize: display, scale: 1) { _, _ in
            Signal { subscriber in
                subscriber.putNext([.empty])
                timeline.requestThumbnails(displaySize: display, scale: 2) { _, _ in
                    Signal { _ in ActionDisposable { disposed.append(2) } }
                }
                return ActionDisposable { disposed.append(1) }
            }
        }
        XCTAssertEqual(disposed, [1])
        timeline.cancelThumbnails()
        XCTAssertEqual(disposed, [1, 2])
    }

    #if os(macOS)
    override class func setUp() { MacPlatform.install() }
    #endif

    private func image(_ side: Int = 2, height: Int? = nil) -> LoomPixelImage {
        let rows = height ?? side
        let pixels = [UInt8](repeating: 0, count: side * rows * 4)
        return LoomBitmap.image(pixels, width: side, height: rows, bytesPerRow: side * 4, space: LoomRasterSpace.sRGB)!
    }

    func testThumbnailsGetANewGenerationPerSetAndKeepStableKeys() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.setThumbnails([image(), image(), image()], width: 71)
        var thumbs = record(state.box).nested("thumbs")
        XCTAssertEqual(thumbs.value("count"), 3)
        XCTAssertEqual(thumbs.value("width"), 71)
        let first = thumbs.value("generation") ?? 0
        timeline.setThumbnails([image(), image()])
        thumbs = record(state.box).nested("thumbs")
        XCTAssertEqual(thumbs.value("count"), 2)
        XCTAssertEqual(thumbs.value("width"), 200)
        XCTAssertGreaterThan(thumbs.value("generation") ?? 0, first)
    }

    func testInitialThumbnailDeliveryCanRefreshTheSameSlot() {
        let timeline = makeTimeline()
        timeline.setThumbnails([image()])
        var widths: [Int] = []
        let cancel = timeline.observeThumbnail(generation: generation(timeline), index: 0) { image in
            widths.append(image?.width ?? 0)
            if widths.count == 1 { timeline.applyThumbnails([.empty], width: nil, replacing: false) }
        }
        cancel()
        XCTAssertEqual(widths, [2, 1])
    }

    func testReplacingTheStripDuringDeliveryKeepsEveryNewThumbnail() {
        let timeline = makeTimeline()
        timeline.setThumbnails([image(), image(3)])
        let first = generation(timeline)
        var widths: [Int] = []
        let cancelSecond = timeline.observeThumbnail(generation: first, index: 1) { widths.append($0?.width ?? 0) }
        let cancel = timeline.observeThumbnail(generation: first, index: 0) { frame in
            if frame == .empty { timeline.setThumbnails([self.image(5), self.image(7)]) }
        }
        timeline.applyThumbnails([.empty, .empty], width: nil, replacing: false)
        cancel()
        cancelSecond()
        let stop = timeline.observeThumbnail(generation: generation(timeline), index: 1) { widths.append($0?.width ?? 0) }
        stop()
        XCTAssertEqual(widths, [3, 7])
    }

    func testBindingDeliversThumbnailsByKeyAndIgnoresStaleGenerations() {
        let timeline = makeTimeline()
        let binding = VideoTrimLoomBinding(timelines: [timeline])
        let first = image(2)
        timeline.setThumbnails([first, image(3)], width: 71)
        let generation = generation(timeline)
        var delivered: [LoomPixelImage?] = []
        let request = binding.loadImage("videoTrim:scrubber:\(generation):0", size: CGSize(width: 40, height: 40), scale: 2) { image, _ in
            delivered.append(image)
        }
        XCTAssertNotNil(request)
        XCTAssertEqual(delivered.count, 1)
        #if os(macOS)
        XCTAssertTrue(delivered[0] === first)
        #else
        XCTAssertEqual(delivered[0]?.width, first.width)
        #endif
        let stale = binding.loadImage("videoTrim:scrubber:\(generation - 1):0", size: CGSize(width: 40, height: 40), scale: 2) { image, _ in
            delivered.append(image)
        }
        XCTAssertNotNil(stale)
        XCTAssertEqual(delivered.count, 1)
        request?.cancel()
        stale?.cancel()
    }

    func testBindingCropsEachImageToTheRequestedAspect() throws {
        let timeline = makeTimeline()
        let binding = VideoTrimLoomBinding(timelines: [timeline])
        timeline.setThumbnails([image(8, height: 4)], width: 71)
        let generation = generation(timeline)
        var delivered: [LoomPixelImage?] = []
        let request = binding.loadImage("videoTrim:scrubber:\(generation):0", size: CGSize(width: 10, height: 10), scale: 2) { image, _ in
            delivered.append(image)
        }
        let cropped = try XCTUnwrap(delivered.first ?? nil)
        XCTAssertEqual(cropped.width, 4)
        XCTAssertEqual(cropped.height, 4)
        XCTAssertTrue(binding.appliesTransforms("videoTrim:scrubber:1:0"))
        request?.cancel()
    }

    func testBindingParsesAnAdjoiningRectangle() {
        let rect = VideoTrimLoomBinding.rect(.list([.double(1), .int(2), .double(30), .double(4)]))
        XCTAssertEqual(rect, CGRect(x: 1, y: 2, width: 30, height: 4))
        XCTAssertNil(VideoTrimLoomBinding.rect(.null))
        XCTAssertNil(VideoTrimLoomBinding.rect(.list([.double(1)])))
    }

    func testBindingHandlesOnlyItsPrefix() {
        let binding = VideoTrimLoomBinding(timelines: [makeTimeline()])
        XCTAssertTrue(binding.handles("videoTrim:scrubber:1:0"))
        XCTAssertFalse(binding.handles("canvas:close"))
        var delivered: [LoomPixelImage?] = []
        XCTAssertNil(binding.loadImage("videoTrim:unknown:1:0", size: .zero, scale: 1) { image, _ in delivered.append(image) })
        XCTAssertEqual(delivered.count, 1)
        XCTAssertNil(delivered[0])
    }

    func testPlayingStatusStartsTheRunFromThePlayerTime() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        var time = 3.0
        let sync = VideoTrimPlaybackSync(player: TestPlayer(), timeline: timeline, time: { time }, isActive: { true })
        sync.handle(.playing)
        var head = playhead(record(state.box))
        XCTAssertEqual(head.value("moving"), 1)
        XCTAssertEqual(head.value("from"), 123)
        time = 6
        sync.handle(.waitingToPlayAtSpecifiedRate)
        head = playhead(record(state.box))
        XCTAssertEqual(head.value("moving"), 0)
        XCTAssertEqual(head.value("x"), 236)
        sync.handle(.playing)
        sync.handle(.paused)
        XCTAssertEqual(playhead(record(state.box)).value("moving"), 0)
    }

    private final class Film: PlatformMoviePlayback, PlatformVideoSurface {
        var send: ((PlatformMoviePlaybackEvent) -> Void)?
        var time = 0.0
        func play() {}
        func pause() {}
        func seek(to seconds: Double, tolerance: Double, completion: @escaping (Bool) -> Void) {
            time = seconds
            completion(true)
        }
        func setVolume(_ volume: Float) {}
        func close() {}
        func show(_ frame: PlatformVideoFrame) {}
        func clear() {}
        func setAspectFill(_ fill: Bool) {}
    }

    func testThePlayheadRunsWhileThePortablePlayerPlays() {
        let platform = Platform.current
        Platform.install(Platform.headless())
        defer { Platform.install(platform) }
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        let film = Film()
        let player = PortableMediaPlayer(surface: film, open: { _, _, _, send in
            film.send = send
            return film
        })
        let sync = VideoTrimPlaybackSync(player: player.underlyingPlayer, timeline: timeline, time: { film.time }, isActive: { true })
        func head() -> LoomRecord {
            let delivered = expectation(description: "the main queue delivers the play state")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 5)
            return playhead(record(state.box))
        }
        player.load(.url(URL(fileURLWithPath: "/film.mp4")))
        player.play()
        XCTAssertEqual(head().value("moving"), 0)
        film.send?(.ready(duration: 10))
        XCTAssertEqual(head().value("moving"), 1)
        film.time = 3
        player.pause()
        let rest = head()
        XCTAssertEqual(rest.value("moving"), 0)
        XCTAssertEqual(rest.value("x"), 123)
        player.play()
        let run = head()
        XCTAssertEqual(run.value("moving"), 1)
        XCTAssertEqual(run.value("from"), 123)
        withExtendedLifetime(sync) {}
    }

    func testStatusChangesAreIgnoredWhileInteractingOrInactive() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        var active = true
        let sync = VideoTrimPlaybackSync(player: TestPlayer(), timeline: timeline, time: { 4 }, isActive: { active })
        timeline.press(x: 200)
        sync.handle(.playing)
        XCTAssertEqual(playhead(record(state.box)).value("moving"), 0)
        timeline.release(x: 200)
        active = false
        sync.handle(.playing)
        XCTAssertEqual(playhead(record(state.box)).value("moving"), 0)
        XCTAssertEqual(timeline.position, 5, accuracy: 0.0001)
    }

    func testValueIsANumberOfSeconds() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.setPosition(3.26)
        XCTAssertEqual(record(state.box)["value"]?.asDouble, 3.3)
    }

    func testRequestedWidthComesFromTheDocument() {
        let timeline = VideoTrimTimeline(id: "scrubber")
        var changes = 0
        timeline.onWidthChange = { changes += 1 }
        timeline.setWidth(300)
        timeline.setWidth(300)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(timeline.stripWidth, 300)
    }

    func testDelayedRunHoldsAtTheStartBeforeMoving() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.play(from: 0, until: 5, after: 2)
        let head = playhead(record(state.box))
        XCTAssertEqual(head.value("moving"), 1)
        XCTAssertEqual(head.value("from"), 11)
        XCTAssertEqual(head.value("x"), 199)
        XCTAssertEqual(head.value("duration"), 7)
        XCTAssertEqual(head.value("hold") ?? 0, 2.0 / 7.0, accuracy: 0.0001)
    }

    func testRunStopsAtTheRequestedEndInsteadOfTheTrimEnd() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        timeline.play(from: 2, until: 6)
        let head = playhead(record(state.box))
        XCTAssertEqual(head.value("duration"), 4)
        XCTAssertEqual(head.value("hold"), 0)
        XCTAssertEqual(head.value("x"), 236)
    }

    func testPositionIsEstimatedWhileRunning() {
        let timeline = makeTimeline()
        XCTAssertFalse(timeline.isRunning)
        timeline.play(from: 2)
        XCTAssertTrue(timeline.isRunning)
        XCTAssertGreaterThanOrEqual(timeline.position, 2)
        XCTAssertLessThan(timeline.position, 2.5)
        timeline.setPosition(4)
        XCTAssertFalse(timeline.isRunning)
        XCTAssertEqual(timeline.position, 4)
    }

    func testLayoutCarriesHeightAndTheAdjoiningTrack() {
        let timeline = makeTimeline()
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        var widthChanges = 0
        timeline.onWidthChange = { widthChanges += 1 }
        timeline.setPosition(5)
        timeline.setLayout(width: 300, height: 48, adjoining: CGRect(x: 100, y: -26, width: 100, height: 28))
        let head = playhead(record(state.box))
        XCTAssertEqual(head.value("y"), -26)
        XCTAssertEqual(head.value("h"), 74)
        XCTAssertEqual(widthChanges, 1)
        timeline.isCollapsedTrack = true
        timeline.setLayout(width: 300, height: 28, adjoining: nil)
        XCTAssertEqual(record(state.box)["h"]?.asDouble, 28)
        XCTAssertEqual(record(state.box)["stripH"]?.asDouble, 24)
        XCTAssertEqual(record(state.box)["stripY"]?.asDouble, 2)
        XCTAssertEqual(playhead(record(state.box)).value("h"), 28)
        XCTAssertEqual(widthChanges, 1)
    }

    private func clocked(_ timeline: VideoTrimTimeline) -> Box<Double> {
        let now = Box<Double>(100)
        timeline.clock = { now.value }
        return now
    }

    func testCrossingDelaysOfARunStartingBeforeTheAdjoiningTrack() {
        let timeline = makeTimeline()
        _ = clocked(timeline)
        timeline.setLayout(width: 400, height: 48, adjoining: CGRect(x: 100, y: -26, width: 100, height: 28))
        timeline.play(from: 0)
        let delays = timeline.adjoiningCrossingDelays
        XCTAssertEqual(delays.count, 2)
        XCTAssertEqual(delays[0], 2.3404, accuracy: 0.001)
        XCTAssertEqual(delays[1], 5, accuracy: 0.001)
    }

    func testCrossingDelaysOfARunStartingInsideOrAfterTheAdjoiningTrack() {
        let timeline = makeTimeline()
        _ = clocked(timeline)
        timeline.setLayout(width: 400, height: 48, adjoining: CGRect(x: 100, y: -26, width: 100, height: 28))
        timeline.play(from: 3)
        XCTAssertEqual(timeline.adjoiningCrossingDelays.count, 1)
        XCTAssertEqual(timeline.adjoiningCrossingDelays[0], 2, accuracy: 0.001)
        timeline.play(from: 6)
        XCTAssertTrue(timeline.adjoiningCrossingDelays.isEmpty)
    }

    func testCrossingDelaysAccountForTheHoldAndElapsedTime() {
        let timeline = makeTimeline()
        let now = clocked(timeline)
        timeline.setLayout(width: 400, height: 48, adjoining: CGRect(x: 100, y: -26, width: 100, height: 28))
        timeline.play(from: 0, until: 10, after: 1)
        XCTAssertEqual(timeline.adjoiningCrossingDelays[0], 3.3404, accuracy: 0.001)
        now.value = 101
        XCTAssertEqual(timeline.adjoiningCrossingDelays[0], 2.3404, accuracy: 0.001)
        XCTAssertEqual(timeline.adjoiningCrossingDelays[1], 5, accuracy: 0.001)
    }

    func testPlayheadSpansTheAdjoiningTrackOnlyWhileItIsInsideItsRange() {
        let timeline = makeTimeline()
        let now = clocked(timeline)
        let state = latest(timeline)
        defer { state.disposable.dispose() }
        let adjoining = CGRect(x: 100, y: -26, width: 100, height: 28)
        timeline.setLayout(width: 400, height: 48, adjoining: adjoining)
        timeline.play(from: 0)
        var head = playhead(record(state.box))
        XCTAssertEqual(head.value("h"), 48)
        XCTAssertEqual(head.value("y"), 0)
        now.value = 103
        timeline.setLayout(width: 400, height: 48, adjoining: adjoining)
        head = playhead(record(state.box))
        XCTAssertEqual(head.value("h"), 74)
        XCTAssertEqual(head.value("y"), -26)
        XCTAssertEqual(head.value("moving"), 1)
        now.value = 106
        timeline.setLayout(width: 400, height: 48, adjoining: adjoining)
        head = playhead(record(state.box))
        XCTAssertEqual(head.value("h"), 48)
        XCTAssertEqual(head.value("y"), 0)
    }
}

private extension LoomRecord {
    func value(_ key: String) -> Double? { self[key]?.asDouble }

    func nested(_ key: String) -> LoomRecord {
        guard case let .record(inner)? = self[key] else { XCTFail("Missing record \(key)"); return LoomRecord() }
        return inner
    }
}
