import Foundation
import IsolatedProcess
import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeEditingTests: MediaDecodeHelperTestCase {
    private final class Shot {
        let frame: PlatformVideoFrame?
        let samples: [Float]
        let time: Double

        init(_ frame: PlatformVideoFrame? = nil, _ samples: [Float] = [], _ time: PlatformVideoTime) { (self.frame, self.samples, self.time) = (frame, samples, time.seconds) }
    }

    private lazy var platform = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs))
    private lazy var service = platform.isolatedService(.mediaDecode)
    private lazy var source = MediaDecodeEditingSource(client: MediaDecodeClient { [service] in service })
    private lazy var films = PortableFilms(client: MediaDecodeClient { [service] in service }, encoders: MediaEncoders.movies { [service] in service }) { Screen { _ in } }.mediaEditing
    private lazy var editing = PortableMediaEditing(decoder: source, pictures: platform.pictures, samples: PlatformMediaSampleMaker(
        picture: { Shot($0, [], $1) }, sound: { samples, _, _, time in Shot(nil, samples, time) }), openMovie: { _, _ in nil })

    private func film() throws -> URL { try file(MediaDecodeProcessTests.film, "webm") }

    private func planes(_ index: Int) -> [UInt8] {
        let picture = MediaDecodeSessionTests.pictures[index]
        return picture.luma + stride(from: 0, to: picture.chroma.count, by: 2).map { picture.chroma[$0] } + stride(from: 1, to: picture.chroma.count, by: 2).map { picture.chroma[$0] }
    }

    private func next<Value>(_ read: PlatformMediaRead<Value>) throws -> Value {
        guard case let .next(value) = read else { throw MediaDecodeError.missingTrack }
        return value
    }

    private func shots(_ composition: PlatformVideoComposition?, _ kind: PlatformMediaTrack) throws -> [Shot] {
        let reader = try XCTUnwrap(editing.makeSampleReader(for: try XCTUnwrap(composition), audioChannels: 2))
        XCTAssertTrue(reader.start())
        var result: [Shot] = []
        while let shot = reader.nextSample(kind) as? Shot { result.append(shot) }
        XCTAssertFalse(reader.failed)
        return result
    }

    private func index(_ shot: Shot) -> Int? {
        shot.frame.map { frame in (0 ..< 10).min { abs(Int(frame.planes[0]) - Int(planes($0)[0])) < abs(Int(frame.planes[0]) - Int(planes($1)[0])) } } ?? nil
    }

    func testContentsNameEveryTrack() throws {
        let film = try XCTUnwrap(source.contents(of: film()))
        XCTAssertEqual(film.duration.seconds, 1, accuracy: 1e-6)
        XCTAssertEqual([film.picture?.start.seconds, film.picture?.duration.seconds, film.picture?.frameRate], [0, 1, 10])
        XCTAssertEqual(film.picture?.size, CGSize(width: 16, height: 16))
        XCTAssertTrue(film.sounds.isEmpty)
        let movie = try file(MediaDecodeProcessTests.movie, "mp4"), contents = try XCTUnwrap(source.contents(of: movie))
        XCTAssertEqual([contents.duration.seconds, contents.picture?.start.seconds, contents.picture?.duration.seconds], [6, 5, 1])
        XCTAssertEqual(contents.sounds.map { [$0.start.seconds, $0.duration.seconds, Double($0.sampleRate), Double($0.channels)] }, [[0, 1, 44100, 2]])
        XCTAssertEqual(contents.title, "Motion résumé")
        XCTAssertEqual(editing.inspect(url: movie)?.orientedSize, CGSize(width: 8, height: 32))
        XCTAssertNil(source.openSound(of: movie, index: 1))
    }

    func testFilesWithoutFilmsAreRefused() throws {
        XCTAssertNil(source.contents(of: URL(fileURLWithPath: "/missing.mp4")))
        XCTAssertNil(source.contents(of: try XCTUnwrap(URL(string: "https://example.com/film.mp4"))))
        XCTAssertNil(source.contents(of: try file(MediaDecodeProcessTests.film.prefix(40), "webm")))
        XCTAssertNil(source.openPictures(of: try file(Data(repeating: 7, count: 5000), "mp4")))
    }

    func testAChangedFileIsReadAgain() throws {
        let url = try film()
        XCTAssertNil(source.contents(of: url)?.title)
        try MediaDecodeProcessTests.movie.write(to: url)
        XCTAssertEqual(source.contents(of: url)?.title, "Motion résumé")
    }

    func testSeekStartsWithTheFrameOnScreen() throws {
        let reader = try XCTUnwrap(source.openPictures(of: film()))
        for (milliseconds, index) in [(0, 0), (99, 0), (100, 1), (450, 4), (420, 4), (999, 9), (30, 0), (5000, 9)] {
            XCTAssertTrue(reader.seek(to: try XCTUnwrap(PlatformVideoTime(ticks: Int64(milliseconds), timescale: 1000))))
            for shown in index ..< min(index + 3, 10) {
                let picture = try next(reader.read())
                XCTAssertEqual(picture.time.seconds, Double(shown) / 10, accuracy: 1e-9, "\(milliseconds) ms")
                XCTAssertEqual(picture.frame.planes, planes(shown), "\(milliseconds) ms")
            }
            if index == 9, case .next = reader.read() { XCTFail("a frame after the last one") }
        }
    }

    func testTenBitAndTransparentFilmsGivePlainFrames() throws {
        for data in [MediaDecodeProcessTests.tenBit, MediaDecodeProcessTests.transparent] {
            let reader = try XCTUnwrap(source.openPictures(of: file(data, "webm")))
            let frame = try next(reader.read()).frame
            XCTAssertEqual([frame.width, frame.height, frame.planes.count], [16, 16, 384])
        }
    }

    func testSoundIsExactFromAnySample() throws {
        let (wave, bytes) = MediaDecodeSessionTests.pcm(), url = try file(wave, "wav")
        let expected = stride(from: 0, to: bytes.count, by: 2).map { Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32768 }
        let reader = try XCTUnwrap(source.openSound(of: url, index: 0))
        for first in [0, 1, 4095, 7777, 300, 9999] {
            XCTAssertTrue(reader.seek(to: try XCTUnwrap(PlatformVideoTime(ticks: Int64(first), timescale: 44100))))
            var samples: [Float] = [], start: Int?
            while case let .next(sound) = reader.read() {
                if start == nil { start = Int((sound.time.seconds * 44100).rounded()) }
                samples += sound.samples
            }
            let from = try XCTUnwrap(start)
            XCTAssertLessThanOrEqual(from, first)
            XCTAssertEqual(samples, Array(expected.dropFirst(from * 2)))
        }
        XCTAssertNil(source.contents(of: url)?.picture)
        XCTAssertNil(source.openPictures(of: url))
    }

    func testAFilmIsTrimmedAndJoined() throws {
        let url = try film()
        let trimmed = try shots(editing.trimmedVideo(url: url, start: 0.35, end: 0.75, includeAudio: true), .video)
        XCTAssertEqual(trimmed.map { ($0.time * 100).rounded() }, [0, 5, 15, 25, 35])
        XCTAssertEqual(trimmed.map(index), [3, 4, 5, 6, 7])
        let builder = editing.makeCompositionBuilder()
        for (index, start) in [0.6, 0.1].enumerated() {
            XCTAssertNotNil(builder.insertVideo(from: url, range: PlatformMediaRange(start: start, duration: 0.2), at: Double(index) * 0.2, intoTrack: 1, preserveTransform: true))
        }
        XCTAssertEqual(try shots(builder.build(), .video).map(index), [6, 7, 1, 2])
    }

    func testFilmsWithAndWithoutSoundAreWrittenAtOnce() throws {
        let lock = NSLock(), sound = try file(MediaDecodeProcessTests.movie, "mp4"), sources = try Array(repeating: sound, count: 6) + ["plain-4k.mp4", "ten-bits-hd.mp4"].map { try file(Self.film($0), "mp4") }
        let targets = sources.indices.map { _ in output("mp4") }, isWritten = expectation(description: "every film")
        isWritten.expectedFulfillmentCount = sources.count
        var answers: [Bool] = []
        let exports = zip(sources, targets).map { film, target in
            films.export(.url(film), to: target, fileType: .mp4, timeRange: nil, optimizeForNetwork: true) { answer in
                lock.withLock { answers.append(answer) }
                isWritten.fulfill()
            }
        }
        withExtendedLifetime(exports) { wait(for: [isWritten], timeout: 60) }
        XCTAssertEqual(lock.withLock { answers }, sources.map { _ in true })
        XCTAssertEqual(try targets.map { try XCTUnwrap(source.contents(of: $0)).sounds.count }, try sources.map { try XCTUnwrap(source.contents(of: $0)).sounds.count })
    }

    func testA4KFilmWrittenIn1080pLeavesRoomForItsEncoderBesideOneThatPlays() throws {
        let size = CGSize(width: 1920, height: 1080), playing = try XCTUnwrap(source.openPictures(of: file(Self.film("upright.mp4"), "mp4")))
        for name in ["plain-4k.mp4", "hevc-4k.mp4", "vp9-4k.webm", "ten-bits-4k.mp4", "many-pictures-4k.mp4"] {
            let film = try file(Self.film(name), "mp4"), target = output("mp4"), isWritten = expectation(description: name)
            let smaller = films.makePictureComposition(of: .url(film), renderSize: size, frameDuration: nil, renderer: nil) { picture, _ in picture.resized(to: size) }
            let export = films.transcode(smaller, to: target, videoBitRate: 1_000_000, audio: .init(outputSampleRate: 44_100, outputChannels: 1, bitRate: 64_000)) { _ in isWritten.fulfill() }
            withExtendedLifetime((playing, export)) { wait(for: [isWritten], timeout: 60) }
            XCTAssertEqual(films.inspect(url: target)?.orientedSize, size, name)
        }
    }

    func testACutKeeps4KWhileAnotherFilmIsPlaying() throws {
        let film = try file(Self.film("many-pictures-4k.mp4"), "mp4"), target = output("mp4")
        let clip = try XCTUnwrap(films.trimmedVideo(url: film, start: 0.04, end: 0.92, includeAudio: true))
        let playing = try XCTUnwrap(source.openPictures(of: file(Self.film("large.mp4"), "mp4")))
        let ended = DispatchGroup()
        ended.enter()
        var saved: URL?
        let work = films.passthrough(clip, to: target) { file in
            saved = file
            ended.leave()
        }
        defer {
            work.cancel()
            XCTAssertEqual(ended.wait(timeout: .now() + 2), .success)
        }
        var frames = 0
        let deadline = DispatchTime.now() + 20
        while ended.wait(timeout: .now() + 0.1) == .timedOut {
            guard DispatchTime.now() < deadline else { return XCTFail("export is still waiting for playback") }
            let nextPicture = DispatchTime.now() + 2
            if frames % 20 == 0, frames > 0 { XCTAssertTrue(playing.seek(to: try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 30)))) }
            XCTAssertEqual(try next(playing.read()).time.seconds, Double(frames % 20) / 30, accuracy: 0.001)
            XCTAssertLessThan(DispatchTime.now(), nextPicture, "playback is waiting for the entire export")
            frames += 1
        }
        XCTAssertLessThan(DispatchTime.now(), deadline)
        XCTAssertEqual(saved, target)
        XCTAssertTrue(playing.seek(to: try XCTUnwrap(PlatformVideoTime(ticks: 9, timescale: 30))))
        XCTAssertEqual(try next(playing.read()).time.seconds, 0.3, accuracy: 0.001)
        XCTAssertEqual(films.inspect(url: target)?.orientedSize, clip.renderSize)
    }

    private func unreadableSound(in data: Data) throws -> URL {
        var movie = data
        for (from, to) in [("mp4a", "ac-3"), ("esds", "free")] {
            let tag = try XCTUnwrap(movie.range(of: Data(from.utf8)))
            movie.replaceSubrange(tag, with: Data(to.utf8))
        }
        return try file(movie, "mp4")
    }

    func testAnUnreadableSoundTrackStillAllowsAnExplicitlySilentCut() throws {
        let url = try unreadableSound(in: MediaDecodeProcessTests.movie)
        XCTAssertNil(source.openSound(of: url, index: 0))
        XCTAssertEqual(editing.inspect(url: url)?.hasAudio, true)
        let filtered = editing.makePictureComposition(of: .url(url), renderSize: nil, frameDuration: nil, renderer: nil) { image, _ in image }
        XCTAssertTrue(filtered.hasAudio)
        let size = CGSize(width: 16, height: 8)
        for source in [PlatformMediaSource.url(url), .composition(filtered)] {
            XCTAssertNotNil(editing.frame(of: source, at: 5, maximumSize: size, tolerance: 0))
            let ready = expectation(description: "thumbnail at five seconds")
            let work = editing.generateThumbnails(of: source, size: size, times: [5]) { _, _, image in
                XCTAssertNotNil(image)
                ready.fulfill()
            }
            withExtendedLifetime(work) { wait(for: [ready], timeout: 10) }
        }
        XCTAssertNil(editing.makeSampleReader(for: filtered, audioChannels: 2))
        let output = self.output("mp4"), refused = expectation(description: "no silent replacement")
        let work = films.export(.composition(filtered), to: output, fileType: .mp4, timeRange: nil, optimizeForNetwork: true) {
            XCTAssertFalse($0)
            refused.fulfill()
        }
        withExtendedLifetime(work) { wait(for: [refused], timeout: 10) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertNil(editing.trimmedVideo(url: url, start: 0, end: 6, includeAudio: true))
        let cut = editing.trimmedVideo(url: url, start: 5, end: 6, includeAudio: false)
        XCTAssertFalse(try shots(cut, .video).isEmpty)
        XCTAssertEqual(editing.trimmedVideo(url: url, start: 5, end: 6, includeAudio: true)?.hasAudio, false)
        let builder = editing.makeCompositionBuilder()
        XCTAssertNotNil(builder.insertVideo(from: url, range: nil, at: 0, intoTrack: nil))
        _ = builder.insertAllAudio(from: url, range: nil, at: 0)
        let collage = builder.build()
        XCTAssertNil(editing.makeSampleReader(for: collage, audioChannels: 2))
        for source in [filtered, collage] {
            let muted = source.withAudioVolumes(muted: true, trackVolumes: [:])
            XCTAssertEqual(editing.makeSampleReader(for: muted, audioChannels: 2)?.hasAudio, false)
            XCTAssertNil(editing.makeSampleReader(for: muted.withAudioVolumes(muted: false, trackVolumes: [:]), audioChannels: 2))
        }
    }

    func testACutUsesTheTimesOfTheSoundItReads() throws {
        let url = try file(Self.film("second-aac.mp4"), "mp4")
        let info = try XCTUnwrap(editing.inspect(url: url, forTrimming: true))
        XCTAssertTrue(info.hasAudio(from: 2, to: 5))
        let cut = try XCTUnwrap(editing.trimmedVideo(url: url, start: 2, end: 5, includeAudio: true))
        XCTAssertTrue(try shots(cut, .audio).contains { $0.samples.contains { abs($0) > 0.01 } })
        let unreadable = try unreadableSound(in: Self.film("second-aac.mp4"))
        XCTAssertNil(source.openSound(of: unreadable, index: 0))
        XCTAssertTrue(try XCTUnwrap(editing.inspect(url: unreadable, forTrimming: true)).hasAudio(from: 2, to: 5))
        XCTAssertNil(editing.trimmedVideo(url: unreadable, start: 2, end: 5, includeAudio: true))
        XCTAssertEqual(editing.trimmedVideo(url: unreadable, start: 2, end: 5, includeAudio: false)?.hasAudio, false)
        let separate = try Self.film("separate-sounds.mp4"), late = try file(separate, "mp4")
        let gap = try unreadableSound(in: separate)
        for (start, end, heard) in [(1.0, 1.15, false), (1, 1.2, true)] {
            for movie in [late, gap] {
                XCTAssertEqual(try XCTUnwrap(editing.inspect(url: movie, forTrimming: true)).hasAudio(from: start, to: end), heard)
                XCTAssertEqual(editing.trimmedVideo(url: movie, start: start, end: end, includeAudio: true)?.hasAudio, heard && movie == gap ? nil : heard)
            }
        }
        XCTAssertNil(editing.trimmedVideo(url: gap, start: 0.9, end: 1.1, includeAudio: true))
    }

    func testAPreviewReadsItsFilmAgainOnlyWhenTheSoundMayOpenLater() throws {
        let sound = try Self.film("second-aac.mp4"), helper = service, name = IsolatedHelper.mediaDecode.name
        for (url, failures, isReadable) in [(try file(sound, "mp4"), 0, true), (try unreadableSound(in: sound), 0, false), (try file(sound, "mp4"), 1, true)] {
            let helpers = HeadlessIsolatedHelpers(), service = Platform.headless(isolatedHelpers: helpers).isolatedService(.mediaDecode)
            let isSound = { (data: Data) -> Bool? in if case let .open(_, _, audio, _, _, _)? = MediaDecodeCommand(.open, data) { audio } else { nil } }
            let opened = { [unowned helpers] in helpers.receivedPayloads(of: name).compactMap(isSound) }
            helpers.handle(name) { request, answer in
                if request.operation == MediaDecodeCommand.Kind.open.id, isSound(request.payload) == true, opened().count <= failures * 2 { return answer(.crash) }
                helper.submit(request.operation, message: request.message, timeout: 20, priority: .user) { answer((try? $0.get()).map { .message($0) } ?? .failure(.internalError)) }
            }
            let editing = PortableFilms(client: MediaDecodeClient { service }) { Screen { _ in } }.mediaEditing
            let info = try XCTUnwrap(editing.inspect(url: url, forTrimming: true))
            let preview = editing.makePictureComposition(of: .url(url), renderSize: nil, frameDuration: nil, renderer: nil) { image, _ in image }
            XCTAssertEqual(preview.duration, info.duration)
            XCTAssertEqual(opened(), Array(repeating: [false, true], count: failures + 1).flatMap { $0 })
            XCTAssertEqual(editing.makeSampleReader(for: preview, audioChannels: 2) != nil, isReadable)
        }
    }

    func testOnlyAnExportAsksForItsRoomAndItEndsItsWaitWhenItIsCancelled() throws {
        let busy = MediaDecodeReply(.busy), helpers = Self.helpers(answering: [busy, busy, busy, MediaDecodeReply(.rejected)]), url = try film(), service = Platform.headless(isolatedHelpers: helpers).isolatedService(.mediaDecode)
        let source = MediaDecodeEditingSource(client: MediaDecodeClient { service }), asked = {
            helpers.receivedPayloads(of: IsolatedHelper.mediaDecode.name).compactMap { data -> Int32? in if case let .open(_, _, _, _, _, pixels)? = MediaDecodeCommand(.open, data) { pixels } else { nil } }
        }
        XCTAssertNil(source.exporting(to: CGSize(width: 3840, height: 2160)) { asked().count == 2 }.openPictures(of: url))
        XCTAssertNil(source.openPictures(of: url))
        XCTAssertEqual(asked(), [3840 * 2160, 3840 * 2160, 0, 0])
        for width in [Double.nan, .infinity, -.infinity] { _ = source.exporting(to: CGSize(width: width, height: 1)) { false } }
    }

    func testTheInstalledPlatformTrimsAFilm() throws {
        let previous = Platform.current, helper = platform.isolatedService(.mediaDecode), url = try film()
        let isShown = expectation(description: "a frame on the screen")
        isShown.assertForOverFulfill = false
        let films = PortableFilms(client: MediaDecodeClient { helper }) { Screen { _ in isShown.fulfill() } }
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs), films: films))
        defer { Platform.install(previous) }

        let session = try XCTUnwrap(Platform.current.makeVideoEditSession(url: url)), size = CGSize(width: 64, height: 64)
        XCTAssertEqual([session.duration, Double(session.naturalSize.width), Double(session.naturalSize.height)], [1, 16, 16])
        let shape = try XCTUnwrap(session.composition(size: size, transform: AffineTransform(scale: 4)))
        XCTAssertTrue(session.configurePlayback(composition: shape))
        XCTAssertTrue(session.playbackLayer() is Screen)
        wait(for: [isShown], timeout: 20)
        session.stop()

        let output = self.output("mp4")
        let request = try XCTUnwrap(PlatformVideoFileExportRequest(asset: session.nativeAsset, composition: shape, output: output, start: 0.3, end: 0.8, maximumBytes: 1 << 20))
        let export = try XCTUnwrap(Platform.current.makeVideoFileExport(request)), isWritten = expectation(description: "a trimmed film")
        export.start { success in
            XCTAssertTrue(success)
            isWritten.fulfill()
        }
        wait(for: [isWritten], timeout: 60)
        let editing = try XCTUnwrap(Platform.current.mediaEditing), trimmed = try XCTUnwrap(editing.inspect(url: output))
        XCTAssertEqual(trimmed.duration, 0.5, accuracy: 0.04)
        XCTAssertEqual(trimmed.orientedSize, size)
        for (time, index) in [(0.05, 3), (0.45, 7)] {
            let picture = try XCTUnwrap(editing.frame(of: .url(output), at: time, maximumSize: size, tolerance: 0))
            let source = try XCTUnwrap(editing.frame(of: .url(url), at: Double(index) / 10 + 0.05, maximumSize: size, tolerance: 0))
            let colors = try [picture, source].map { try XCTUnwrap($0.pixels).premultipliedRGBA.prefix(3).map(Int.init) }
            for (stored, expected) in zip(colors[0], colors[1]) { XCTAssertEqual(stored, expected, accuracy: 12, "\(time) s") }
        }
    }

    func testAPictureThatStartsLateKeepsItsSound() throws {
        let url = try file(MediaDecodeProcessTests.movie, "mp4")
        let still = try XCTUnwrap(editing.frame(of: .url(url), at: 5.5, maximumSize: CGSize(width: 0, height: 0), tolerance: 0))
        XCTAssertEqual([still.width, still.height], [8, 32])
        let sound = try shots(editing.trimmedVideo(url: url, start: 0, end: 6, includeAudio: true), .audio)
        XCTAssertEqual(sound.reduce(0) { $0 + $1.samples.count } / 2, 44100)
    }
}
