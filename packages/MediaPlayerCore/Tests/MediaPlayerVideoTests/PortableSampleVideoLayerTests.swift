#if !canImport(AppKit)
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
    private var waits: [Double] = []

    private func sample(_ level: UInt8, at frame: Int64) throws -> MediaDecodeSampleBuffer {
        let buffer = try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 2, height: 1, bytes: [level, 0, 0, 255, 0, level, 0, 255]))
        return MediaDecodeSampleBuffer(.video(buffer), position: MediaTime(value: frame, timescale: 10), duration: MediaTime(value: 1, timescale: 10))
    }

    private func settle() {
        let done = expectation(description: "decoded")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    private var level: UInt8? { (layer.contents as? LoomPixelImage)?.pixels.first }

    func testPicturesFollowTheClockAndLatePicturesAreSkipped() throws {
        let video = PortableSampleVideoLayer(layer) { [self] wait, _ in waits.append(wait) }
        for (index, level) in [UInt8(10), 20, 30].enumerated() { video.enqueue(try sample(level, at: Int64(index))) }
        settle()
        XCTAssertNil(level)
        video.clock = clock
        XCTAssertEqual(level, 10)
        XCTAssertEqual(try XCTUnwrap(waits.last), 0.1, accuracy: 0.001)
        clock.seconds = 0.25
        video.advance()
        XCTAssertEqual(level, 30)
        video.flush()
        XCTAssertEqual(level, 30)
        video.flushAndRemoveImage()
        XCTAssertNil(level)
    }

    func testAHiddenPictureIsNeverShownAndAnImmediateOneDoesNotWait() throws {
        let video = PortableSampleVideoLayer(layer) { _, _ in }
        video.clock = clock
        let hidden = try sample(40, at: 0), immediate = try sample(50, at: 90)
        video.mark(hidden, display: .hidden, resetsDecoder: true)
        video.mark(immediate, display: .immediate, resetsDecoder: false)
        video.enqueue(hidden)
        settle()
        XCTAssertNil(level)
        video.enqueue(immediate)
        settle()
        XCTAssertEqual(level, 50)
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

    func testARotatedVideoTurnsItsPixels() throws {
        let row: [UInt8] = [1, 0, 0, 255, 2, 0, 0, 255]
        let quarter = PortableSampleVideoLayer.turned(row, width: 2, height: 1, by: 1)
        XCTAssertEqual([quarter.width, quarter.height], [1, 2])
        XCTAssertEqual([quarter.pixels[0], quarter.pixels[4]], [1, 2])
        XCTAssertEqual(PortableSampleVideoLayer.turned(row, width: 2, height: 1, by: 2).pixels[0], 2)
        XCTAssertEqual(PortableSampleVideoLayer.turned(row, width: 2, height: 1, by: 3).pixels[0], 2)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 2))
        XCTAssertEqual(layer.quarterTurns, 1)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 2))
        XCTAssertEqual(layer.quarterTurns, 3)
    }
}
#endif
