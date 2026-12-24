import Foundation
@testable import PlatformServices
import XCTest

final class PortableCameraRecorderTests: XCTestCase {
    private func running(audio: Bool = false) -> StoryCameraBench {
        let bench = StoryCameraBench()
        bench.configure()
        bench.start()
        if audio { bench.addAudio() }
        return bench
    }

    private func sum(_ bytes: ArraySlice<UInt8>) -> Int { bytes.reduce(0) { $0 + Int($1) } }

    func testATakeStartsWithItsFirstFrameAndLastsUntilItsLastOneIsOver() throws {
        let bench = running()
        bench.frame()
        bench.record()
        XCTAssertEqual(bench.starts, 0)
        XCTAssertTrue(bench.writers.isEmpty)
        for _ in 0 ..< 10 { bench.frame(after: 40) }
        XCTAssertEqual(bench.starts, 1)
        XCTAssertEqual(bench.writer.format, PlatformMovieFormat(try XCTUnwrap(bench.surface.frame)))
        bench.stop()
        bench.drain()
        XCTAssertEqual(bench.writer.times, (0 ..< 10).map { Double($0) * 0.04 })
        XCTAssertEqual(try XCTUnwrap(bench.writer.end), 0.4, accuracy: 1e-9)
        XCTAssertEqual(bench.results.map(\.url), [bench.writer.url])
        XCTAssertEqual(bench.results[0].seconds, 0.4, accuracy: 1e-9)
        XCTAssertTrue(bench.exists(bench.writer))
        XCTAssertEqual(bench.writer.url.pathExtension, "mp4")
        bench.frame(after: 40)
        XCTAssertEqual(bench.writer.times.count, 10)
        bench.record()
        bench.frame(after: 40)
        XCTAssertEqual(bench.writers.count, 2)
        XCTAssertEqual(bench.writer.times, [0])
    }

    func testATakeEndsAtItsLimit() {
        let bench = running()
        bench.record(0.5)
        for _ in 0 ..< 6 { bench.frame(after: 100) }
        bench.drain()
        XCTAssertEqual(bench.writer.times.count, 5)
        XCTAssertEqual(bench.writer.end, 0.5)
        XCTAssertEqual(bench.results.map(\.seconds), [0.5])
        for limit in [0, -1, .nan] { bench.record(limit) }
        XCTAssertEqual(bench.results.dropFirst().map(\.url), [nil, nil, nil])
        bench.record(.infinity)
        bench.frame()
        XCTAssertEqual(bench.writers.count, 2)
    }

    func testATapStillGivesAFifthOfASecond() {
        let bench = running()
        bench.record()
        bench.frame()
        bench.stop()
        bench.stop()
        XCTAssertTrue(bench.results.isEmpty)
        for _ in 0 ..< 3 { bench.frame(after: 80) }
        bench.drain()
        XCTAssertEqual(bench.writer.end, 0.2)
        XCTAssertEqual(bench.results.map(\.seconds), [0.2])

        bench.record()
        bench.stop()
        bench.runDelayed(0.35)
        XCTAssertEqual(bench.results.count, 1)
        bench.frame()
        bench.frame(after: 50)
        bench.frame(after: 250)
        bench.drain()
        XCTAssertEqual(bench.results.map(\.seconds), [0.2, 0.2])

        bench.record()
        bench.frame()
        bench.stop()
        bench.runDelayed(0.35)
        bench.drain()
        XCTAssertEqual(bench.results.count, 3)
        XCTAssertEqual(bench.results[2].seconds, 1.0 / 30, accuracy: 1e-6)
    }

    func testWithoutAPictureTheTakeEndsAfterFiveSeconds() {
        let bench = running()
        bench.record()
        bench.runDelayed(5)
        XCTAssertEqual(bench.results.map(\.url), [nil])
        bench.record()
        bench.frame()
        bench.runDelayed(5)
        XCTAssertEqual(bench.results.count, 1)
        bench.queue.sync { bench.camera.stopRunning() }
        bench.drain()
        XCTAssertNotNil(bench.results[1].url)
        bench.record()
        XCTAssertEqual(bench.results.count, 3)
        XCTAssertNil(bench.results[2].url)
    }

    func testSoundHasNoHolesAndStartsWithThePicture() {
        let bench = running(audio: true)
        bench.hear(seconds: 0.3)
        bench.record()
        bench.frame(after: 4)
        XCTAssertEqual(bench.writer.format.soundRate, 48000)
        bench.time -= 4_000_000
        bench.hear(seconds: 0.2)
        XCTAssertEqual(bench.writer.sound.count, (9600 - 192) * 2)
        XCTAssertGreaterThan(sum(bench.writer.sound.prefix(200)), 0)
        bench.time += 20_000_000
        bench.hear(seconds: 0.1)
        XCTAssertEqual(bench.writer.sound.count, (14400 - 192) * 2)
        bench.time += 100_000_000
        bench.hear(seconds: 0.1)
        XCTAssertEqual(bench.writer.sound.count, (24960 - 192) * 2)
        XCTAssertEqual(sum(bench.writer.sound[(14400 - 192) * 2 ..< (20160 - 192) * 2]), 0)
        bench.stop()
        XCTAssertEqual(bench.microphone?.isStopped, false)
    }

    func testAMicrophoneThatStartsLateLeavesSilence() {
        let bench = running(audio: true)
        bench.record()
        bench.frame()
        bench.time += 30_000_000
        bench.hear(seconds: 0.01)
        XCTAssertEqual(bench.writer.sound.count, 1920 * 2)
        XCTAssertEqual(sum(bench.writer.sound.prefix(1440 * 2)), 0)
        XCTAssertGreaterThan(sum(bench.writer.sound.suffix(480 * 2)), 0)
    }

    func testSoundEndsAtTheLimit() {
        let bench = running(audio: true)
        bench.record(0.105)
        bench.frame()
        bench.hear(seconds: 0.2)
        XCTAssertEqual(bench.writer.sound.count, 5040 * 2)
        bench.time += 1_000_000_000
        bench.hear(seconds: 0.01)
        XCTAssertEqual(bench.writer.sound.count, 5040 * 2)
    }

    func testATakeGoesOnWithoutALostMicrophone() {
        let bench = running(audio: true)
        bench.record()
        bench.frame()
        bench.hear(seconds: 0.05)
        bench.devices.sound.unplug("microphone")
        for _ in 0 ..< 3 { bench.frame(after: 100) }
        XCTAssertEqual(bench.writer.times.count, 4)
        XCTAssertEqual(bench.writer.sound.count, 2400 * 2)
        bench.frame(after: 100)
        XCTAssertEqual(bench.writer.sound.count, 7200 * 2)
        bench.time += 2_000_000_000
        bench.frame(after: 100)
        XCTAssertEqual(bench.writer.sound.count, (2_550 - 300) * 48 * 2)
        XCTAssertEqual(sum(bench.writer.sound.dropFirst(2400 * 2)), 0)
        bench.stop()
        bench.drain()
        XCTAssertNotNil(bench.results.first?.url)
        XCTAssertEqual(bench.writer.end, 2.65)
        XCTAssertEqual(bench.writer.sound.count, 2_650 * 48 * 2)
        bench.addAudio()
        bench.record()
        bench.frame(after: 40)
        XCTAssertNil(bench.writer.format.soundRate)
    }

    func testALostCameraKeepsWhatWasRecorded() {
        let bench = running()
        bench.record()
        bench.frame()
        bench.frame(after: 50)
        bench.sessions[0].session.removeDevice()
        bench.drain()
        XCTAssertEqual(bench.results.map(\.url), [bench.writer.url])
        XCTAssertEqual(bench.results[0].seconds, 0.1, accuracy: 1e-9)
    }

    func testFramesOfAnotherSizeEndTheTake() {
        let bench = StoryCameraBench([.init("front"), .init("back")])
        bench.configure()
        bench.start()
        bench.record()
        bench.frame()
        bench.frame(after: 40)
        bench.frameSize = (4, 4)
        bench.queue.sync { bench.camera.switchInput() }
        XCTAssertTrue(bench.results.isEmpty)
        bench.frame(after: 40)
        XCTAssertEqual(bench.writer.times, [0, 0.04])
        XCTAssertEqual(bench.results.map(\.url), [bench.writer.url])
        bench.record()
        bench.frame(after: 40)
        XCTAssertEqual(bench.writers.map(\.format.width), [8, 4])
    }

    func testOnlyTheNewestWaitingFrameIsWritten() {
        let bench = running()
        bench.record()
        bench.frame()
        bench.queue.suspend()
        for _ in 0 ..< 3 {
            bench.time += 40_000_000
            bench.sessions[0].session.tick(timestampNanoseconds: bench.time)
        }
        bench.queue.resume()
        bench.drain()
        XCTAssertEqual(bench.writer.times, [0, 0.12])
    }

    func testABusyWriterLosesFramesAndABrokenOneTheTake() {
        let bench = running(audio: true)
        bench.prepareWriter = { $0.frameAnswers = [.skipped, .written, .skipped, .written, .failed] }
        bench.record()
        bench.frame()
        XCTAssertEqual(bench.starts, 0)
        for _ in 0 ..< 3 { bench.frame(after: 40) }
        XCTAssertEqual(bench.starts, 1)
        XCTAssertEqual(bench.writer.times, [0, 0.08])
        bench.frame(after: 40)
        XCTAssertTrue(bench.writer.isCancelled)
        XCTAssertFalse(bench.exists(bench.writer))
        XCTAssertEqual(bench.results.map(\.url), [nil])

        bench.prepareWriter = { $0.soundAnswer = .failed }
        bench.record()
        bench.frame(after: 40)
        bench.hear(seconds: 0.01)
        XCTAssertTrue(bench.writer.isCancelled)
        XCTAssertEqual(bench.results.map(\.url), [nil, nil])

        bench.refusesFormats = true
        bench.record()
        bench.frame(after: 40)
        XCTAssertEqual(bench.results.map(\.url), [nil, nil, nil])
    }

    func testAFileThatCanNotBeFinishedIsRemoved() {
        let bench = running()
        bench.prepareWriter = { $0.completes = false }
        bench.record()
        bench.frame()
        bench.frame(after: 250)
        bench.stop()
        XCTAssertTrue(bench.results.isEmpty)
        bench.writer.completed?(false)
        bench.drain()
        XCTAssertEqual(bench.results.map(\.url), [nil])
        XCTAssertFalse(bench.exists(bench.writer))
        XCTAssertFalse(bench.writer.isCancelled)
    }

    func testCancellingRemovesTheFileWithoutAWord() {
        let bench = running()
        bench.record()
        bench.frame()
        XCTAssertTrue(bench.exists(bench.writer))
        bench.queue.sync { bench.recorder.cancel() }
        XCTAssertTrue(bench.writer.isCancelled)
        XCTAssertFalse(bench.exists(bench.writer))
        bench.runDelayed(5)
        XCTAssertTrue(bench.results.isEmpty)
    }

    func testAnotherSessionIsIgnored() {
        let bench = StoryCameraBench()
        bench.recorder.install(in: NSObject(), allowsAudio: true)
        XCTAssertFalse(bench.recorder.hasVideoConnection)
        bench.record()
        XCTAssertEqual(bench.results.map(\.url), [nil])
    }
}
