import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
@testable import MediaPlayerVideo
import PlatformServices
import XCTest

final class PortableSampleVideoLayerTests: XCTestCase {
    private final class Clock: PlatformMediaClock {
        var seconds = 0.0
        var rate = 1.0
        var nativeClock: AnyObject { self }
        func setRate(_ rate: Double) -> Bool { self.rate = rate; return true }
        func setTime(_ seconds: Double) { self.seconds = seconds }
        func setRate(_ rate: Double, anchoredAt seconds: Double) -> Bool { (self.rate, self.seconds) = (rate, seconds); return true }
    }

    private let layer = LoomEffects.videoLayer(), clock = Clock()

    private func sample(_ level: UInt8, at frame: Int64) throws -> MediaDecodeSampleBuffer {
        let buffer = try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 2, height: 1, bytes: [level, 0, 0, 255, 0, level, 0, 255]))
        return MediaDecodeSampleBuffer(.video(buffer), position: MediaTime(value: frame, timescale: 10), duration: MediaTime(value: 1, timescale: 10))
    }

    private func settle() {
        PortableSampleVideoLayer.decoding.sync {}
        let done = expectation(description: "decoded")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    private var level: UInt8? { (layer.contents as? LoomPixelImage)?.pixels.first }

    private func shown() -> [Int] {
        guard let image = layer.contents as? LoomPixelImage else { return [] }
        return [image.width, image.height, Int(image.pixels[0]), Int(image.pixels[4])]
    }

    func testPicturesFollowTheClockAndLatePicturesAreSkipped() throws {
        let rig = SampleRig()
        rig.player.videoQueue.enqueue(try sample(30, at: 4))
        var turns: [(delay: Double, fire: () -> Void)] = []
        let video = PortableSampleVideoLayer(layer) { turns.append(($0, $1)) }
        for (index, level) in [UInt8(10), 12, 15, 20, 30].enumerated() { video.enqueue(try sample(level, at: Int64(index))) }
        rig.drain()
        XCTAssertNil(level)
        clock.rate = 0
        video.clock = clock
        XCTAssertEqual(level, 10)
        XCTAssertEqual(try XCTUnwrap(turns.last).delay, 0.1, accuracy: 0.001)
        XCTAssertTrue(clock.setRate(1, anchoredAt: 0.1))
        try XCTUnwrap(turns.popLast()).fire()
        XCTAssertEqual(try XCTUnwrap(turns.popLast()).delay, 0.1, accuracy: 0.001)
        let playback = rig.sound.clock
        video.clock = playback
        playback.setTime(0.3)
        XCTAssertEqual(level, 20)
        XCTAssertEqual([rig.timers.count, turns.count], [0, 0])
        rig.sound.setRate(1, atSeconds: nil)
        XCTAssertEqual([rig.timers.count, turns.count], [1, 1])
        XCTAssertTrue(playback.setRate(2))
        XCTAssertEqual(try XCTUnwrap(turns.popLast()).delay, 0.05, accuracy: 0.001)
        XCTAssertTrue(playback.setRate(0))
        try XCTUnwrap(turns.popLast()).fire()
        XCTAssertTrue(turns.isEmpty)
        XCTAssertTrue(playback.setRate(1, anchoredAt: 0.3))
        rig.time.now = try XCTUnwrap(turns.last).delay
        turns.last?.fire()
        XCTAssertEqual(level, 30)
        video.flush()
        XCTAssertEqual(level, 30)
        video.flushAndRemoveImage()
        XCTAssertNil(level)
    }

    func testAHiddenPictureIsNeverShownAndAnImmediateOneDoesNotWait() throws {
        let video = PortableSampleVideoLayer(layer) { _, _ in }
        var readiness: [Bool] = []
        let observer = video.observeDisplayReadiness { readiness.append(video.isReadyForDisplay) }
        defer { observer.cancel() }
        video.clock = clock
        let hidden = try sample(40, at: 0), immediate = try sample(50, at: 90)
        video.mark(hidden, display: .hidden, resetsDecoder: true)
        video.mark(immediate, display: .immediate, resetsDecoder: false)
        video.enqueue(hidden)
        settle()
        XCTAssertNil(level)
        XCTAssertTrue(readiness.isEmpty)
        video.enqueue(immediate)
        settle()
        XCTAssertEqual(level, 50)
        XCTAssertEqual(readiness, [true])
        video.flushAndRemoveImage()
        XCTAssertEqual(readiness, [true, false])
    }

    func testAnImmediatePictureNeedsNoClockAndMayComeFromAnotherQueue() throws {
        let video = PortableSampleVideoLayer(layer) { _, _ in }, queue = DispatchQueue(label: "test.samples")
        let waiting = try sample(60, at: 0), immediate = try sample(70, at: 1)
        queue.sync {
            video.mark(immediate, display: .immediate, resetsDecoder: false)
            video.enqueue(immediate)
            video.enqueue(waiting)
        }
        settle()
        XCTAssertEqual(level, 70)
        queue.sync { video.flushAndRemoveImage() }
        settle()
        XCTAssertNil(level)
        XCTAssertTrue(video.isReadyForMoreMediaData)
    }

    func testAFullQueueAsksForMoreOnceItHasRoom() throws {
        let video = PortableSampleVideoLayer(layer) { _, _ in }
        for index in 0 ..< PortableSampleVideoLayer.capacity { video.enqueue(try sample(1, at: Int64(index))) }
        XCTAssertFalse(video.isReadyForMoreMediaData)
        var asked = 0
        video.requestMediaDataWhenReady(on: .main) { asked += 1 }
        settle()
        XCTAssertEqual(asked, 0)
        video.clock = clock
        settle()
        XCTAssertTrue(video.isReadyForMoreMediaData)
        XCTAssertGreaterThan(asked, 0)
        video.stopRequestingMediaData()
        asked = 0
        video.advance()
        settle()
        XCTAssertEqual(asked, 0)
    }

    private func whileNothingConverts(_ body: () throws -> Void) rethrows {
        PortableSampleVideoLayer.decoding.suspend()
        defer { PortableSampleVideoLayer.decoding.resume() }
        try body()
    }

    func testAHiddenWindowConvertsNothingAndReturnsWithTheRightPicture() throws {
        let window = LoomPlatformWindow(size: CGSize(width: 2, height: 1))
        let clock = PortableMediaClock(now: { 0 })
        var presented: [Int64] = []
        var readiness: [Bool] = []
        var turns: [() -> Void] = []
        let video = PortableSampleVideoLayer(layer) { turns.append($1) }
        let observer = video.observeDisplayReadiness { readiness.append(video.isReadyForDisplay) }
        defer { observer.cancel() }
        video.presented = { presented.append($0.position.value) }
        window.root.addSubview(LoomLayerView(layer))
        XCTAssertTrue(clock.setRate(1))
        video.clock = clock
        video.enqueue(try sample(10, at: 0))
        settle()
        window.isVisible = false
        layer.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 2))
        try whileNothingConverts {
            weak var skipped: MediaDecodeSampleBuffer?
            for (level, frame) in [(UInt8(20), Int64(1)), (30, 2), (40, 5), (50, 3)] {
                if frame == 3 { video.flush() }
                clock.setTime(Double(frame) / 10)
                let sample = try sample(level, at: frame)
                if frame == 2 { skipped = sample }
                video.enqueue(sample)
            }
            video.enqueue(try sample(60, at: 4))
            XCTAssertNil(skipped)
            XCTAssertEqual(presented, [0, 1, 2, 5, 3])
            XCTAssertFalse(turns.isEmpty)
            turns = []
            XCTAssertTrue(clock.setRate(0))
            window.isVisible = true
            XCTAssertEqual(shown(), [1, 2, 0, 10])
        }
        settle()
        XCTAssertEqual(shown(), [1, 2, 0, 50])
        XCTAssertTrue(turns.isEmpty)
        XCTAssertTrue(clock.setRate(1, anchoredAt: 0.4))
        XCTAssertEqual(shown(), [1, 2, 0, 60])
        window.isVisible = false
        XCTAssertEqual(readiness, [true])
        video.flushAndRemoveImage()
        for level in [UInt8(70), 80] { video.enqueue(try sample(level, at: 4)) }
        settle()
        XCTAssertEqual(shown(), [1, 2, 0, 70])
        XCTAssertEqual(readiness, [true, false, true])
        window.isVisible = true
        XCTAssertEqual(shown(), [1, 2, 0, 80])
    }

    func testALatePictureStaysOutOfAPlayerThatHasGoneOn() throws {
        let window = LoomPlatformWindow(size: CGSize(width: 2, height: 1))
        let video = PortableSampleVideoLayer(layer) { _, _ in }
        window.root.addSubview(LoomLayerView(layer))
        video.clock = clock
        let ways: [(name: String, goesOn: () -> Void, stands: UInt8?, back: UInt8?)] = [
            ("hidden again", { window.isVisible = false }, 10, 20),
            ("jumped", video.flush, 10, 10),
            ("closed", video.flushAndRemoveImage, nil, nil)
        ]
        for (name, goesOn, stands, back) in ways {
            video.enqueue(try sample(10, at: 0))
            settle()
            window.isVisible = false
            video.enqueue(try sample(20, at: 0))
            whileNothingConverts {
                window.isVisible = true
                XCTAssertEqual(level, 10, name)
                goesOn()
            }
            settle()
            XCTAssertEqual(level, stands, name)
            window.isVisible = true
            XCTAssertEqual(level, back, name)
            video.enqueue(try sample(30, at: 0))
            settle()
            XCTAssertEqual(level, 30, name)
        }
    }

    func testEachPictureIsConvertedOnceHoweverOftenTheWindowReturns() throws {
        var looks = 0
        let window = LoomPlatformWindow(size: CGSize(width: 2, height: 1))
        let video = PortableSampleVideoLayer(layer) { _, _ in looks += 1 }
        window.root.addSubview(LoomLayerView(layer))
        video.clock = clock
        video.enqueue(try sample(10, at: 0))
        settle()
        try whileNothingConverts {
            video.enqueue(try sample(20, at: 0))
            window.isVisible = false
            video.enqueue(try sample(30, at: 1))
            for isVisible in [true, false, true] { window.isVisible = isVisible }
            looks = 0
        }
        settle()
        XCTAssertEqual(level, 20)
        XCTAssertEqual(looks, 1)
    }

    func testARotatedVideoTurnsItsPixels() throws {
        let row = try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 2, height: 1, bytes: [1, 0, 0, 255, 2, 0, 0, 255]))
        XCTAssertEqual([1, 2, 3, -1, 4].map { row.bgra(turns: $0)[0] }, [1, 2, 2, 2, 1])
        layer.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 2))
        XCTAssertEqual(layer.quarterTurns, 1)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 2))
        XCTAssertEqual(layer.quarterTurns, 3)
    }

    func testTheLayerIsNotKeptByItsFilm() {
        weak var kept: LoomVideoLayer?
        do {
            let layer = LoomEffects.videoLayer()
            kept = layer
            _ = PortableSampleVideoLayer(layer) { _, _ in }
        }
        XCTAssertNil(kept)
    }

    func testEveryPixelOfATurnedPictureComesFromItsPlace() throws {
        for (width, height) in [(1, 1), (5, 3), (33, 65), (1031, 769)] {
            let pixels = (0 ..< width * height * 4).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) }
            let buffer = try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: width, height: height, bytes: pixels))
            for turns in 0 ... 3 {
                let turned = buffer.bgra(processors: 4, turns: turns), columns = turns % 2 == 1 ? height : width
                var wrong = turned.count == pixels.count ? 0 : 1
                for row in 0 ..< width * height / columns {
                    for column in 0 ..< columns {
                        let (x, y) = [(column, row), (row, height - 1 - column), (width - 1 - column, height - 1 - row), (width - 1 - row, column)][turns]
                        let from = (y * width + x) * 4, to = (row * columns + column) * 4
                        if (0 ..< 4).contains(where: { turned[to + $0] != pixels[from + $0] }) { wrong += 1 }
                    }
                }
                XCTAssertEqual(wrong, 0, "\(width)x\(height) by \(turns)")
            }
        }
    }

    func testAFilmFollowsTheTurnOfItsLayerBeforeAndAfterItIsDecoded() throws {
        layer.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 2))
        let video = PortableSampleVideoLayer(layer) { _, _ in }
        video.clock = clock
        video.enqueue(try sample(80, at: 0))
        settle()
        XCTAssertEqual(shown(), [1, 2, 80, 0])
        layer.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 2))
        XCTAssertEqual(shown(), [1, 2, 0, 80])
        video.enqueue(try sample(90, at: 1))
        layer.setAffineTransform(CGAffineTransform(rotationAngle: .pi))
        XCTAssertEqual(shown(), [2, 1, 0, 80])
        settle()
        clock.seconds = 0.1
        video.advance()
        XCTAssertEqual(shown(), [2, 1, 0, 90])
        layer.setAffineTransform(.identity)
        XCTAssertEqual(shown(), [2, 1, 90, 0])
    }
}
