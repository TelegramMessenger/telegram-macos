import Foundation
@testable import PlatformServices
import XCTest

final class PortableMediaExportTests: MovieExportTestCase {
    private var writer: FixtureMovieWriter? { writers.last }
    private func editing() -> PortableMediaEditing { .fixture(movies, openMovie: openMovie) }

    private func film() -> URL {
        movies.movies["film"] = FixtureMovies.Movie(frames: 6, sounds: [(48000, 2, 0.6, { index, _ in Float(index) / 32768 })])
        return FixtureMovies.url("film")
    }

    func testTranscodeWritesFramesSoundAndFormat() throws {
        let editing = editing(), url = target()
        let source = try XCTUnwrap(editing.trimmedVideo(url: film(), start: 0.1, end: 0.5, includeAudio: true))
        prepare = { $0.refusals = 3 }
        XCTAssertTrue(movieFinished { editing.transcode(source, to: url, videoBitRate: 900_000, audio: PlatformAACEncoderConfiguration(outputSampleRate: 48000, outputChannels: 2, bitRate: 96000), completion: $0) })
        let writer = try XCTUnwrap(writer)
        XCTAssertEqual(writer.frames.map(\.level), [1, 2, 3, 4].map(FixtureMovies.level))
        for (index, frame) in writer.frames.enumerated() { XCTAssertEqual(frame.time, Double(index) / 10, accuracy: 1e-9) }
        XCTAssertEqual([writer.format.width, writer.format.height, writer.format.soundRate, writer.format.soundChannels, writer.format.videoKilobits, writer.format.audioKilobits], [8, 4, 48000, 2, 900, 96])
        XCTAssertEqual(writer.sound.count, 19200 * 4)
        XCTAssertEqual(writer.soundBeforeFrame, [0, 4800, 9600, 14400].map { $0 * 4 })
        XCTAssertEqual(Array(writer.sound[0 ..< 6]), [192, 18, 192, 18, 193, 18])
        XCTAssertEqual(try XCTUnwrap(writer.end), 0.4, accuracy: 1e-9)
        XCTAssertFalse(movieFinished { editing.transcode(source, to: url, videoBitRate: 900_000, audio: PlatformAACEncoderConfiguration(outputSampleRate: 48000, outputChannels: 2, bitRate: 96000), completion: $0) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testExportTakesTheRange() throws {
        let editing = editing()
        XCTAssertTrue(movieFinished { editing.export(.url(film()), to: target(), fileType: .mp4, timeRange: PlatformMediaRange(start: 0.25, duration: 0.2), optimizeForNetwork: true, completion: $0) })
        let writer = try XCTUnwrap(writer)
        XCTAssertEqual(writer.frames.map(\.level), [2, 3, 4].map(FixtureMovies.level))
        for (time, expected) in zip(writer.frames.map(\.time), [0, 0.05, 0.15]) { XCTAssertEqual(time, expected, accuracy: 1e-9) }
        XCTAssertEqual(writer.sound.count, 9600 * 4)
        XCTAssertEqual(try XCTUnwrap(writer.end), 0.2, accuracy: 1e-9)
    }

    func testFailuresAndCancelsRemoveTheFile() throws {
        let editing = editing(), url = film()
        movies.refusesSound = true
        let silent = target()
        XCTAssertFalse(movieFinished { editing.export(.url(url), to: silent, fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: silent.path))
        let source = try XCTUnwrap(editing.trimmedVideo(url: url, start: 0, end: 0.5, includeAudio: true))
        let reader = try XCTUnwrap(editing.makeSampleReader(for: source, audioChannels: 2))
        XCTAssertTrue(reader.start())
        XCTAssertNil(reader.nextSample(.audio))
        XCTAssertTrue(reader.failed)
        movies.refusesSound = false
        prepare = { $0.failsAt = 2 }
        let failed = target()
        XCTAssertFalse(movieFinished { editing.export(.url(url), to: failed, fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
        XCTAssertEqual(writer?.isCancelled, true)

        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), cancelled = target()
        prepare = { $0.holdFirstFrame(started, resume) }
        XCTAssertFalse(movieFinished { completion in
            let work = editing.export(.url(url), to: cancelled, fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: completion)
            XCTAssertEqual(started.wait(timeout: .now() + 20), .success)
            work.cancel()
            resume.signal()
            return work
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelled.path))
        XCTAssertEqual(writer?.frames.count, 1)
        XCTAssertFalse(movieFinished { editing.export(.url(FixtureMovies.url("missing")), to: target(), fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) })
    }

    func testAnEmptyOrBrokenSoundTrackCannotBeExportedAsSilence() throws {
        let editing = editing(), url = film()
        for empty in [true, false] {
            let start = movies.soundReads.value
            movies.stopSound = { count in empty ? .ended : count == start + 2 ? .failed : nil }
            let output = target()
            XCTAssertFalse(movieFinished { editing.export(.url(url), to: output, fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) })
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            XCTAssertEqual(writer?.isCancelled, true)
            XCTAssertEqual(movies.soundReads.value - start, empty ? 1 : 2)
        }
        for seconds in [0.0, 0.5] {
            let time = try XCTUnwrap(PlatformVideoTime(seconds: seconds, timescale: 48000)), start = movies.soundReads.value
            movies.stopSound = { $0 == start + 1 ? .next(.init(samples: [1, 1], time: time)) : .ended }
            let range = PlatformMediaRange(start: 0.1, end: 0.5), output = target()
            XCTAssertFalse(movieFinished { editing.export(.url(url), to: output, fileType: .mp4, timeRange: range, optimizeForNetwork: true, completion: $0) })
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
    }

    func testCancelledReadersReleaseBothTracksBeforeDeinit() throws {
        let editing = editing(), clip = try XCTUnwrap(editing.trimmedVideo(url: film(), start: 0, end: 0.5, includeAudio: true))
        var closed = 0
        movies.closed = { closed += 1 }
        let reader = try XCTUnwrap(editing.makeSampleReader(for: clip, audioChannels: 2))
        XCTAssertTrue(reader.start())
        for track in [PlatformMediaTrack.video, .audio] { XCTAssertNotNil(reader.nextSample(track)) }
        reader.cancel()
        withExtendedLifetime(reader) { XCTAssertEqual(closed, 2) }
    }

    func testAnExportLeavesAFileThatArrivedWhileItWasWriting() throws {
        let clip = film(), data = Data([1, 2, 3])
        for (index, (isStaged, succeeds, length)) in [(false, true, 1), (false, false, 1), (true, true, 1), (true, false, 1), (true, true, 0), (true, false, 0)].enumerated() {
            bytes = { _ in length }
            let output = target()
            var staged: URL?
            let editing = PortableMediaEditing.fixture(movies) { url, format in
                staged = url
                let writer = self.openMovie(url, format) as? FixtureMovieWriter
                writer?.failsAt = succeeds ? .max : 2
                writer?.onFrame = { XCTAssertNotNil(try? data.write(to: isStaged ? url : output, options: .atomic)) }
                return writer
            }
            XCTAssertFalse(movieFinished { editing.export(.url(clip), to: output, fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) }, "\(index)")
            XCTAssertEqual(PlatformFiles.exists(output), !isStaged, "\(index)")
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(isStaged ? staged : output)), data, "\(index)")
        }
    }

    func testCancellingWhileOpeningTheMovieStopsBeforeTheWriter() throws {
        let editing = editing(), url = film(), reading = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        XCTAssertNil(editing.trimmedVideo(url: url, start: 0, end: 1, includeAudio: true) { true })
        movies.described = { contents in
            reading.signal()
            XCTAssertEqual(resume.wait(timeout: .now() + 3), .success)
            return contents
        }
        XCTAssertFalse(movieFinished { completion in
            let work = editing.export(.url(url), to: target(), fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: completion)
            XCTAssertEqual(reading.wait(timeout: .now() + 3), .success)
            work.cancel()
            XCTAssertEqual(movies.exports.value.first?.isCancelled(), true)
            resume.signal()
            return work
        })
        XCTAssertNil(writer)
    }

    private func pictures(_ width: Int, _ height: Int, _ megabytes: Int = 0, failsAfter: Int = .max) throws -> MediaPictures {
        movies.movies["\(width)"] = FixtureMovies.Movie(frames: 3, size: (width, height), exportBytes: megabytes << 20, failsAfter: failsAfter)
        return try XCTUnwrap(MediaPictures(try XCTUnwrap(PortableMediaComposition.resolve(.url(FixtureMovies.url("\(width)")), decoder: movies)), movies, HeadlessPictures()))
    }

    private func isFree(_ film: MediaPictures) -> Bool {
        var asked = 0
        return MediaExportPlace.wait(for: film) {
            asked += 1
            return asked > 1
        } != nil
    }

    func testFilmsAreWrittenInTheOrderTheyCame() throws {
        let small = try pictures(640, 480), large = try pictures(3840, 2160, 284), lock = NSLock(), line = DispatchGroup()
        var held = MediaExportPlace.wait(for: small, isCancelled: { false }), written: [Int] = [], isStopped = false
        XCTAssertNil(MediaExportPlace.wait(for: large, until: .now() + 0.05, isCancelled: { false }))
        for (number, film) in [large, large, small].enumerated() {
            let isInLine = DispatchSemaphore(value: 0)
            DispatchQueue(label: "film \(number)").async(group: line) {
                let place = MediaExportPlace.wait(for: film) {
                    isInLine.signal()
                    return number == 0 && lock.withLock { isStopped }
                }
                withExtendedLifetime(place) { lock.withLock { if place != nil { written.append(number) } } }
            }
            XCTAssertEqual(isInLine.wait(timeout: .now() + 10), .success)
        }
        lock.withLock { isStopped = true }
        held = nil
        XCTAssertEqual(line.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(written, [1, 2])
    }

    func testAnEditedFilmTakesOneTurnForItsStillAndItsExportAndKeepsItsPlaceUntilItIsWritten() throws {
        let editing = PortableMediaEditing.fixture(movies), film = try pictures(2560, 1440, 193), source = PlatformMediaSource.composition(film.composition), size = CGSize(width: 8, height: 8)
        var export = film.composition.with(.plain), running = MediaExportPlace.wait(for: film) { false }, asked = 0
        XCTAssertNil(editing.frame(of: source, at: 0, maximumSize: size, tolerance: .infinity, for: export) {
            asked += 1
            return asked > 1
        })
        XCTAssertEqual(movies.opened.value, 0)
        withExtendedLifetime(running) { running = nil }
        for isExported in [false, true] {
            export = film.composition.with(.plain)
            XCTAssertTrue(isFree(film))
            XCTAssertNotNil(editing.frame(of: source, at: 0, maximumSize: size, tolerance: .infinity, for: export) { false })
            XCTAssertFalse(isFree(film))
            guard isExported else { continue }
            let reader = try XCTUnwrap(editing.makeSampleReader(for: export, audioChannels: 2))
            XCTAssertTrue(reader.start())
            for isLast in [false, false, false, true] { XCTAssertEqual(reader.nextSample(.video) == nil, isLast) }
            XCTAssertFalse(isFree(film))
            reader.cancel()
            XCTAssertTrue(isFree(film))
        }
        let broken = try XCTUnwrap(editing.makeSampleReader(for: try pictures(2560, 1440, 193, failsAfter: 0).composition, audioChannels: 2))
        let before = movies.opened.value
        XCTAssertTrue(broken.start())
        XCTAssertEqual(movies.opened.value, before)
        XCTAssertFalse(isFree(film))
        XCTAssertNil(broken.nextSample(.video))
        XCTAssertTrue(broken.failed)
        XCTAssertTrue(isFree(film))
        XCTAssertNil(editing.frame(of: .composition(try pictures(2560, 1440, 193, failsAfter: 0).composition), at: 0, maximumSize: size, tolerance: .infinity, for: export) { false })
        withExtendedLifetime(export) { XCTAssertTrue(isFree(film)) }
    }

    func testFilmsAreWrittenAtOnceIfTheHelperHasRoomForThem() throws {
        let small = (1280, 720, 41), medium = (1920, 1080, 109), large = (2560, 1440, 193), deepSmall = (1280, 720, 130), deepMedium = (1920, 1080, 296)
        for (index, (held, count, next, expected)) in [(small, 3, small, true), (small, 4, small, false), (medium, 1, medium, true), (medium, 2, medium, false), (large, 1, small, true), (large, 1, medium, false),
                                                       (deepSmall, 1, deepSmall, true), (deepMedium, 1, deepMedium, false), ((3840, 2160, 391), 1, (640, 480, 16), false), ((3840, 2160, 284), 1, small, false)].enumerated() {
            let first = try pictures(held.0, held.1, held.2), places = (0 ..< count).map { _ in MediaExportPlace.wait(for: first, isCancelled: { false }) }
            try withExtendedLifetime(places) { XCTAssertEqual(isFree(try pictures(next.0, next.1, next.2)), expected, "\(index)") }
        }
    }

    func testOnlyExportsAndStillsAskForTheirOwnRoom() throws {
        let editing = editing(), film = try pictures(640, 480), source = PlatformMediaSource.composition(film.composition), size = CGSize(width: 8, height: 8)
        editing.makeCompositionPlayer()?.load(source)
        XCTAssertEqual(movies.exports.value.count, 0)
        XCTAssertNil(editing.frame(of: source, at: 0, maximumSize: size, tolerance: 0, for: nil) { true })
        XCTAssertEqual(movies.pictureReads.value, 0)
        XCTAssertNotNil(editing.frame(of: source, at: 0, maximumSize: size, tolerance: 0, for: nil) { false })
        XCTAssertTrue(movieFinished { done in editing.generateThumbnails(of: source, size: size, times: [0]) { done($2 != nil) } })
        XCTAssertTrue(movieFinished { editing.export(source, to: target(), fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) })
        try XCTUnwrap(editing.makeSampleReader(for: film.composition, audioChannels: 2)).cancel()
        XCTAssertEqual(movies.exports.value.map { [$0.isCancelled() ? 1 : 0, $0.size.width] }, [[1, 0], [0, 0], [1, 0], [1, 640], [1, 640]])
    }

    func testAFilmThatIsExportedHasItsPlaceUntilItIsWritten() throws {
        let editing = editing(), film = try pictures(2560, 1440, 193)
        prepare = { $0.onFrame = { [unowned self] in XCTAssertFalse(self.isFree(film)) } }
        XCTAssertTrue(movieFinished { editing.export(.url(FixtureMovies.url("2560")), to: target(), fileType: .mp4, timeRange: nil, optimizeForNetwork: true, completion: $0) })
        XCTAssertEqual(writer?.frames.count, 3)
        XCTAssertTrue(isFree(film))
    }

    func testStillVideoRepeatsThePicture() throws {
        let editing = editing(), image = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 16))))
        XCTAssertTrue(movieFinished { editing.writeStillVideo(image: image, size: CGSize(width: 6, height: 4), duration: 0.34, fps: 10, to: target(), completion: $0) })
        let writer = try XCTUnwrap(writer)
        XCTAssertEqual(writer.frames.map(\.level), [235, 235, 235, 235])
        XCTAssertEqual([writer.format.width, writer.format.height], [6, 4])
        XCTAssertNil(writer.format.soundRate)
        XCTAssertEqual(try XCTUnwrap(writer.end), 0.34, accuracy: 1e-6)
        XCTAssertFalse(movieFinished { editing.writeStillVideo(image: image, size: CGSize(width: 0, height: 4), duration: 1, fps: 10, to: target(), completion: $0) })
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
        XCTAssertEqual(writer.format.videoKilobits, 512)
        XCTAssertEqual(editing.writeMovie(frames: 3, size: size, to: url, isCancelled: { false }) { $0 == 1 ? nil : picture(1, 0.1) }, .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(editing.writeMovie(frames: 3, size: size, to: url, isCancelled: { true }) { _ in picture(1, 0.1) }, .cancelled)
        XCTAssertEqual(editing.writeMovie(frames: 0, size: size, to: url, isCancelled: { false }) { _ in nil }, .failed)
    }
}
