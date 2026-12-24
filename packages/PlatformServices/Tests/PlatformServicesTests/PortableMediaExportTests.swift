import Foundation
@testable import PlatformServices
import XCTest

final class PortableMediaExportTests: XCTestCase {
    private let movies = FixtureMovies()
    private var writer: FixtureMovieWriter?
    private var prepare: (FixtureMovieWriter) -> Void = { _ in }

    private func editing() -> PortableMediaEditing {
        .fixture(movies) { [unowned self] url, format in
            let writer = FixtureMovieWriter(format)
            self.prepare(writer)
            self.writer = writer
            _ = FileManager.default.createFile(atPath: url.path, contents: Data([1]))
            return writer
        }
    }

    private func target() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("portable-export-\(UUID().uuidString).mp4")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func finish(_ start: (@escaping (Bool) -> Void) -> PlatformCancellable) -> Bool {
        let done = expectation(description: "export")
        var result = false
        let work = start {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        work.cancel()
        return result
    }

    private func film() -> URL {
        movies.movies["film"] = FixtureMovies.Movie(frames: 6, sounds: [(48000, 2, 0.6, { index, _ in Float(index) / 32768 })])
        return FixtureMovies.url("film")
    }

    func testTranscodeWritesFramesSoundAndFormat() throws {
        let editing = editing(), url = target()
        let source = try XCTUnwrap(editing.trimmedVideo(url: film(), start: 0.1, end: 0.5, includeAudio: true))
        prepare = { $0.refusals = 3 }
        XCTAssertTrue(finish { editing.transcode(source, to: url, videoBitRate: 900_000, audio: PlatformAACEncoderConfiguration(outputSampleRate: 48000, outputChannels: 2, bitRate: 96000), completion: $0) })
        let writer = try XCTUnwrap(writer)
        XCTAssertEqual(writer.frames.map(\.level), [1, 2, 3, 4].map(FixtureMovies.level))
        for (index, frame) in writer.frames.enumerated() { XCTAssertEqual(frame.time, Double(index) / 10, accuracy: 1e-9) }
        XCTAssertEqual([writer.format.width, writer.format.height, writer.format.soundRate, writer.format.soundChannels, writer.format.videoBitRate, writer.format.soundBitRate], [8, 4, 48000, 2, 900_000, 96000])
        XCTAssertEqual(writer.sound.count, 19200 * 4)
        XCTAssertEqual(writer.soundBeforeFrame, [0, 4800, 9600, 14400].map { $0 * 4 })
        XCTAssertEqual(Array(writer.sound[0 ..< 6]), [192, 18, 192, 18, 193, 18])
        XCTAssertEqual(try XCTUnwrap(writer.end), 0.4, accuracy: 1e-9)
        XCTAssertFalse(finish { editing.transcode(source, to: url, videoBitRate: 900_000, audio: PlatformAACEncoderConfiguration(outputSampleRate: 48000, outputChannels: 2, bitRate: 96000), completion: $0) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testExportTakesTheRange() throws {
        let editing = editing()
        XCTAssertTrue(finish { editing.export(.url(film()), to: target(), fileType: .mp4, timeRange: PlatformMediaRange(start: 0.25, duration: 0.2), optimizeForNetwork: true, completion: $0) })
        let writer = try XCTUnwrap(writer)
        XCTAssertEqual(writer.frames.map(\.level), [2, 3, 4].map(FixtureMovies.level))
        for (time, expected) in zip(writer.frames.map(\.time), [0, 0.05, 0.15]) { XCTAssertEqual(time, expected, accuracy: 1e-9) }
        XCTAssertEqual(writer.sound.count, 9600 * 4)
        XCTAssertEqual(try XCTUnwrap(writer.end), 0.2, accuracy: 1e-9)
    }

    func testFailuresAndCancelsRemoveTheFile() throws {
        let editing = editing(), url = film()
        prepare = { $0.failsAt = 2 }
        let failed = target()
        XCTAssertFalse(finish { editing.export(.url(url), to: failed, fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
        XCTAssertEqual(writer?.isCancelled, true)

        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), cancelled = target()
        prepare = { writer in
            writer.onFrame = { [weak writer] in
                guard writer?.frames.count == 1 else { return }
                started.signal()
                resume.wait()
            }
        }
        XCTAssertFalse(finish { completion in
            let work = editing.export(.url(url), to: cancelled, fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: completion)
            XCTAssertEqual(started.wait(timeout: .now() + 20), .success)
            work.cancel()
            resume.signal()
            return work
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelled.path))
        XCTAssertEqual(writer?.frames.count, 1)
        XCTAssertFalse(finish { editing.export(.url(FixtureMovies.url("missing")), to: target(), fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) })
    }

    func testStillVideoRepeatsThePicture() throws {
        let editing = editing(), image = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 16))))
        XCTAssertTrue(finish { editing.writeStillVideo(image: image, size: CGSize(width: 6, height: 4), duration: 0.34, fps: 10, to: target(), completion: $0) })
        let writer = try XCTUnwrap(writer)
        XCTAssertEqual(writer.frames.map(\.level), [235, 235, 235, 235])
        XCTAssertEqual([writer.format.width, writer.format.height], [6, 4])
        XCTAssertNil(writer.format.soundRate)
        XCTAssertEqual(try XCTUnwrap(writer.end), 0.34, accuracy: 1e-6)
        XCTAssertFalse(finish { editing.writeStillVideo(image: image, size: CGSize(width: 0, height: 4), duration: 1, fps: 10, to: target(), completion: $0) })
    }

    func testMovieAddsUpFrameLengths() throws {
        let editing = editing(), url = target(), size = CGSize(width: 2, height: 2)
        func picture(_ level: UInt8, _ seconds: Double) -> PlatformMovieFrame? {
            PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data((0 ..< 4).flatMap { _ in [level, level, level, 255] }))).map { PlatformMovieFrame(image: $0, seconds: seconds) }
        }
        let lengths = [0.05, 0, 0.2]
        XCTAssertEqual(editing.writeMovie(frames: 3, size: size, to: url, isCancelled: { false }) { picture(255, lengths[$0]) }, .finished)
        let writer = try XCTUnwrap(writer)
        for (time, expected) in zip(writer.frames.map(\.time), [0, 0.05, 0.15]) { XCTAssertEqual(time, expected, accuracy: 1 / 600.0) }
        XCTAssertEqual(try XCTUnwrap(writer.end), 0.35, accuracy: 1 / 600.0)
        XCTAssertEqual(writer.format.videoBitRate, 512_000)
        XCTAssertEqual(editing.writeMovie(frames: 3, size: size, to: url, isCancelled: { false }) { $0 == 1 ? nil : picture(1, 0.1) }, .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(editing.writeMovie(frames: 3, size: size, to: url, isCancelled: { true }) { _ in picture(1, 0.1) }, .cancelled)
        XCTAssertEqual(editing.writeMovie(frames: 0, size: size, to: url, isCancelled: { false }) { _ in nil }, .failed)
    }
}
