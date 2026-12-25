import Foundation
@testable import PlatformServices
import XCTest

final class MediaFilmTests: XCTestCase {
    private final class Disk: PlatformMediaDecoding {
        private final class Pictures: PlatformMediaPictureReader {
            let reader: PlatformMediaPictureReader, sought: () -> Void
            init(_ reader: PlatformMediaPictureReader, _ sought: @escaping () -> Void) { (self.reader, self.sought) = (reader, sought) }
            func read() -> PlatformMediaRead<PlatformMediaPicture> { reader.read() }
            func seek(to time: PlatformVideoTime) -> Bool {
                sought()
                return reader.seek(to: time)
            }
        }

        private final class Sound: PlatformMediaSoundReader {
            let reader: PlatformMediaSoundReader, count: (Bool) -> Void
            init(_ reader: PlatformMediaSoundReader, _ count: @escaping (Bool) -> Void) { (self.reader, self.count) = (reader, count) }
            func read() -> PlatformMediaRead<PlatformMediaSound> {
                count(false)
                return reader.read()
            }
            func seek(to time: PlatformVideoTime) -> Bool {
                count(true)
                return reader.seek(to: time)
            }
        }

        let movies = FixtureMovies()
        var opened = 0, pictureSeeks = 0, soundSeeks = 0, soundReads = 0

        var described: (PlatformMediaContents) -> PlatformMediaContents = { $0 }

        func contents(of url: URL) -> PlatformMediaContents? { movies.contents(of: url).map(described) }

        func openPictures(of url: URL) -> PlatformMediaPictureReader? {
            opened += 1
            return movies.openPictures(of: url).map { Pictures($0) { [unowned self] in pictureSeeks += 1 } }
        }

        func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? {
            movies.openSound(of: url, index: index).map { Sound($0) { [unowned self] in if $0 { soundSeeks += 1 } else { soundReads += 1 } } }
        }
    }

    private final class Playback: PlatformMoviePlayback {
        let url: URL, contents: PlatformMediaContents?, pictures: PlatformMediaPictureReader?, sound: PlatformMediaSoundReader?, screen: PlatformVideoSurface
        var time = 0.0
        var volume: Float = 1

        init(_ decoder: PlatformMediaDecoding, _ url: URL, _ screen: PlatformVideoSurface) {
            (self.url, contents, self.screen) = (url, decoder.contents(of: url), screen)
            (pictures, sound) = (decoder.openPictures(of: url), decoder.openSound(of: url, index: 0))
        }

        func play() {}
        func pause() {}
        func close() {}
        func setVolume(_ volume: Float) { self.volume = volume }

        func seek(to seconds: Double, tolerance: Double, completion: @escaping (Bool) -> Void) {
            time = seconds
            guard let target = PlatformVideoTime(seconds: seconds, timescale: 600), pictures?.seek(to: target) == true, sound?.seek(to: target) != false else { return completion(false) }
            step()
            completion(true)
        }

        func step() {
            if case let .next(picture)? = pictures?.read() { screen.show(picture.frame) }
        }

        func hear() -> Float? {
            guard case let .next(part)? = sound?.read() else { return nil }
            return part.samples.last
        }
    }

    private final class Screen: PlatformVideoSurface {
        var level: UInt8?
        func show(_ frame: PlatformVideoFrame) { level = frame.planes[0] }
        func clear() { level = nil }
    }

    private let disk = Disk()
    private lazy var editing = PortableMediaEditing(decoder: disk, pictures: HeadlessPictures(), samples: PlatformMediaSampleMaker(
        picture: { FixtureSample(frame: $0, time: $1) }, sound: { samples, _, rate, time in FixtureSample(frame: nil, samples: samples, rate: rate, time: time) }), openMovie: { _, _ in nil })

    private func movie(_ name: String = "film", _ change: (inout FixtureMovies.Movie) -> Void = { _ in }) -> URL {
        var movie = FixtureMovies.Movie(frames: 12)
        change(&movie)
        disk.movies.movies[name] = movie
        return FixtureMovies.url(name)
    }

    private func film(_ source: PlatformMediaSource) throws -> MediaFilm { try XCTUnwrap(MediaFilm(source, disk, HeadlessPictures())) }
    private func time(_ seconds: Double) throws -> PlatformVideoTime { try XCTUnwrap(PlatformVideoTime(seconds: seconds, timescale: 60000)) }

    private func next(_ reader: PlatformMediaPictureReader) throws -> PlatformMediaPicture? {
        switch reader.read() {
        case let .next(picture): return picture
        case .ended: return nil
        case .failed: throw MediaDecodingFailure()
        }
    }

    private func rest(_ reader: PlatformMediaPictureReader, _ limit: Int = .max) throws -> [PlatformMediaPicture] {
        var result: [PlatformMediaPicture] = []
        while result.count < limit, let picture = try next(reader) { result.append(picture) }
        return result
    }

    private func heard(_ reader: PlatformMediaSoundReader, rate: Int, channels: Int, from start: Int = 0) throws -> [Float] {
        var result: [Float] = []
        while true {
            switch reader.read() {
            case let .next(part):
                XCTAssertEqual(part.time.seconds, Double(start + result.count / channels) / Double(rate), accuracy: 1e-9)
                result += part.samples
            case .ended: return result
            case .failed: throw MediaDecodingFailure()
            }
        }
    }

    private func level(_ index: Int) -> UInt8 { FixtureMovies.level(index) }

    private func brighter(_ url: URL, by amount: Double = 0.2, step: (value: Int64, timescale: Int32)? = nil) -> PlatformVideoComposition {
        editing.makePictureComposition(of: .url(url), renderSize: nil, frameDuration: step, renderer: nil) { picture, _ in
            picture.applying(.colorControls(brightness: amount, contrast: 1, saturation: 1))
        }
    }

    func testAFileKeepsItsFramesTimesAndSound() throws {
        let look = PlatformVideoFrame.Look(matrix: .bt601, isFullRange: true)
        let url = movie {
            ($0.look, $0.step, $0.light) = (look, (1001, 30000), { UInt8($0 * 16 + $1) })
            $0.sounds = [(44100, 2, 0.3, { Float($0 % 100) / 100 * ($1 == 0 ? 1 : -1) })]
        }
        let film = try film(.url(url))
        XCTAssertEqual(film.url, url)
        let contents = try XCTUnwrap(film.contents(of: url)), picture = try XCTUnwrap(contents.picture), sound = try XCTUnwrap(contents.sounds.first)
        XCTAssertEqual(contents.duration.seconds, 12 * 1001 / 30000, accuracy: 1e-6)
        XCTAssertEqual([picture.size.width, picture.size.height], [8, 4])
        XCTAssertEqual(picture.transform, AffineTransform())
        XCTAssertEqual(picture.frameRate, 29.97, accuracy: 0.001)
        XCTAssertEqual([contents.sounds.count, sound.sampleRate, sound.channels], [1, 44100, 2])
        let shown = try rest(try XCTUnwrap(film.openPictures(of: url))), own = try XCTUnwrap(disk.movies.openPictures(of: url))
        XCTAssertTrue(own.seek(to: try time(0)))
        XCTAssertEqual(shown.map(\.frame), try rest(own).map(\.frame))
        XCTAssertEqual(shown.count, 12)
        for (index, picture) in shown.enumerated() { XCTAssertEqual(picture.time.seconds, Double(index) * 1001 / 30000, accuracy: 1e-6) }
        let samples = try heard(try XCTUnwrap(film.openSound(of: url, index: 0)), rate: 44100, channels: 2)
        let expected = (0 ..< 13230).flatMap { index -> [Float] in
            let value = Float(index % 100) / 100
            return [value, -value]
        }
        XCTAssertEqual(samples, expected)
    }

    func testATurnedFileSaysHowItIsTurnedAndAMirroredOneIsMirrored() throws {
        let turns: [([CGFloat], PlatformVideoFrame.Turn?)] = [([1, 0, 0, 1], PlatformVideoFrame.Turn.none), ([0, 1, -1, 0], .quarter), ([-1, 0, 0, -1], .half), ([0, -1, 1, 0], .threeQuarters),
                                                              ([-1, 0, 0, 1], nil), ([1, 0, 0, -1], nil), ([0, 1, 1, 0], nil), ([0, -1, -1, 0], nil)]
        for (sides, turn) in turns {
            let transform = AffineTransform(m11: sides[0], m12: sides[1], m21: sides[2], m22: sides[3], tX: 0, tY: 0)
            let url = movie { ($0.transform, $0.light) = (transform, { UInt8(40 + $0 * 16 + $1) }) }
            let film = try film(.url(url)), size = try XCTUnwrap(film.contents(of: url)?.picture).size
            let shown = try XCTUnwrap(try next(try XCTUnwrap(film.openPictures(of: url)))).frame
            XCTAssertEqual([shown.displaySize.width, shown.displaySize.height], [size.width, size.height])
            let own = try XCTUnwrap(disk.movies.openPictures(of: url))
            XCTAssertTrue(own.seek(to: try time(0)))
            let source = try XCTUnwrap(try next(own)).frame
            if let turn {
                XCTAssertEqual(shown.look.turn, turn)
                XCTAssertEqual(shown.planes, source.planes)
            } else {
                XCTAssertEqual(shown, source.turned(by: transform))
            }
        }
    }

    func testACompositionPlaysWhatItsExportWrites() throws {
        let first = movie("first") { $0.sounds = [(48000, 1, 1.2, { _, _ in 0.25 })] }
        let second = movie("second") { ($0.step, $0.sounds) = ((1, 20), [(48000, 2, 0.6, { Float($0 % 7) / 14 * Float($1 + 1) })]) }
        let builder = editing.makeCompositionBuilder()
        let track = try XCTUnwrap(builder.insertVideo(from: first, range: PlatformMediaRange(start: 0.3, duration: 0.45), at: 0, intoTrack: nil))
        XCTAssertNotNil(builder.insertVideo(from: second, range: PlatformMediaRange(start: 0.1, duration: 0.3), at: 0.45, intoTrack: track.trackID))
        let quiet = try XCTUnwrap(builder.insertAudio(from: first, range: nil, at: 0, intoTrack: nil))
        XCTAssertNotNil(builder.insertAudio(from: second, range: nil, at: 0.2, intoTrack: nil))
        builder.setAudioVolumes(muted: false, trackVolumes: [quiet: 0.5])
        let composition = builder.build(), film = try film(.composition(composition))
        let shown = try rest(try XCTUnwrap(film.openPictures(of: film.url))), written = try editing.pictures(composition)
        XCTAssertEqual(shown.map(\.frame.planes[0]), written.map(\.level))
        for (picture, sample) in zip(shown, written) { XCTAssertEqual(picture.time.seconds, sample.time, accuracy: 1e-6) }
        XCTAssertEqual(try heard(try XCTUnwrap(film.openSound(of: film.url, index: 0)), rate: 48000, channels: 2), try editing.sound(composition).samples)
        XCTAssertEqual(try XCTUnwrap(film.contents(of: film.url)).duration.seconds, composition.duration, accuracy: 1e-9)
    }

    func testASeekShowsThePictureOfItsMoment() throws {
        let url = movie { $0.start = 1 }
        let placed = PortableMediaComposition(rule: .placed(size: CGSize(width: 8, height: 4), step: (1, 20), transform: AffineTransform()))
        let compositor = editing.makeCompositionBuilder(), track = try XCTUnwrap(compositor.insertVideo(from: url, range: nil, at: 0, intoTrack: nil)).trackID
        compositor.applyCustomCompositor(renderSize: CGSize(width: 8, height: 4), frameDuration: (1, 20), instructions: [(PlatformMediaRange(start: 0, end: 1.2), [track], { _, frames in frames(track) })])
        let plain: [(Double, Int, Double, Double?)] = [(0, 0, 0.1, 0.2), (0.35, 2, 0.35, 0.4), (0.4, 3, 0.4, 0.5), (1.25, 11, 1.25, nil), (9, 11, 1.3, nil)]
        let timed: [(Double, Int, Double, Double?)] = [(0, 0, 0.1, 0.15), (0.37, 2, 0.35, 0.4), (0.4, 3, 0.4, 0.45), (9, 11, 1.25, nil)]
        let joined: [(Double, Int, Double, Double?)] = [(0, 0, 0, 0.05), (0.33, 3, 0.3, 0.35), (9, 11, 1.15, nil)]
        for (rule, source, expected) in [(nil, .url(url), plain), (placed.rule, .url(url), timed), (nil, .composition(compositor.build()), joined)] as [(MediaPictureRule?, PlatformMediaSource, [(Double, Int, Double, Double?)])] {
            let film = try film(source)
            if let rule { film.show(rule) }
            let reader = try XCTUnwrap(film.openPictures(of: film.url))
            for (target, index, shown, following) in expected + expected.reversed() {
                XCTAssertTrue(reader.seek(to: try time(target)))
                let picture = try XCTUnwrap(try next(reader)), after = try next(reader)
                XCTAssertEqual(picture.frame.planes[0], level(index), "\(target)")
                XCTAssertEqual(picture.time.seconds, shown, accuracy: 1e-6, "\(target)")
                XCTAssertEqual(after?.time.seconds ?? -1, following ?? -1, accuracy: 1e-6, "\(target)")
            }
        }
    }

    func testTheLookChangesWhileTheFilmPlaysWithoutOpeningItAgain() throws {
        let url = movie(), film = try film(.url(url)), reader = try XCTUnwrap(film.openPictures(of: url))
        XCTAssertEqual(try rest(reader, 3).map(\.frame.planes[0]), [0, 1, 2].map(level))
        film.show(try XCTUnwrap(brighter(url) as? PortableMediaComposition).rule)
        let bright = try rest(reader, 3)
        XCTAssertTrue(zip(bright, [3, 4, 5]).allSatisfy { $0.frame.planes[0] > level($1) + 20 })
        for (picture, seconds) in zip(bright, [0.3, 0.4, 0.5]) { XCTAssertEqual(picture.time.seconds, seconds, accuracy: 1e-6) }
        film.show(.placed(size: CGSize(width: 4, height: 4), step: (1, 10), transform: AffineTransform(translationByX: -2, byY: 0)))
        let cropped = try rest(reader, 2)
        XCTAssertEqual(cropped.map(\.frame.width), [4, 4])
        XCTAssertEqual(cropped.map(\.frame.planes[0]), [6, 7].map(level))
        film.show(.placed(size: CGSize(width: 0, height: 0), step: (1, 10), transform: AffineTransform()))
        XCTAssertEqual(try rest(reader, 1).map(\.frame.planes[0]), [level(8)])
        film.show(.plain)
        XCTAssertEqual(try rest(reader).map(\.frame.planes[0]), [9, 10, 11].map(level))
        XCTAssertEqual([disk.opened, disk.pictureSeeks], [1, 1])
    }

    func testLatePicturesAreLeftOutWithoutDrawingThem() throws {
        let url = movie(), film = try film(.url(url)), reader = try XCTUnwrap(film.openPictures(of: url)), own = try XCTUnwrap(disk.movies.openPictures(of: url))
        var drawn: [Double] = []
        film.show(.filter(size: nil, step: nil, renderer: nil) { picture, time in
            drawn.append(time)
            return picture
        })
        for (earliest, index, shown) in [(0, 0, 0), (0.45, 4, 0.45), (0.1, 5, 0.5), (0.9, 9, 0.9), (3, 11, 1.2)] {
            guard case let .next(picture) = reader.read(notBefore: try time(earliest)) else { return XCTFail("\(earliest)") }
            XCTAssertEqual(picture.frame.planes[0], level(index), "\(earliest)")
            XCTAssertEqual(picture.time.seconds, shown, accuracy: 1e-6, "\(earliest)")
        }
        XCTAssertEqual(drawn.count, 5)
        guard case .ended = reader.read(notBefore: try time(3)) else { return XCTFail() }
        XCTAssertTrue(own.seek(to: try time(0)))
        for (earliest, index) in [(0, 0), (0.45, 5), (0.1, 6), (0.9, 9)] {
            guard case let .next(picture) = own.read(notBefore: try time(earliest)) else { return XCTFail("\(earliest)") }
            XCTAssertEqual(picture.frame.planes[0], level(index), "\(earliest)")
        }
        guard case .ended = own.read(notBefore: try time(3)) else { return XCTFail() }
    }

    func testVolumesChangeWhileTheFilmPlays() throws {
        let url = movie { $0.sounds = [(48000, 1, 20, { _, _ in 0.5 }), (48000, 1, 20, { _, _ in 0.25 })] }
        let film = try film(.url(url)), reader = try XCTUnwrap(film.openSound(of: url, index: 0))
        func part() throws -> [Float] {
            guard case let .next(part) = reader.read() else { throw MediaDecodingFailure() }
            return part.samples
        }
        XCTAssertEqual(Set(try part()), [0.75])
        film.setVolumes(muted: false, [2: 0])
        XCTAssertEqual(Set(try part()), [0.25])
        film.setVolumes(muted: true, [3: 0.5])
        XCTAssertEqual(Set(try part()), [0.125])
        film.setVolumes(muted: true, [:])
        for _ in 0 ..< 400 { XCTAssertEqual(Set(try part()), [0]) }
        let (seeks, reads) = (disk.soundSeeks, disk.soundReads)
        film.setVolumes(muted: false, [:])
        XCTAssertEqual(Set(try part()), [0.75])
        XCTAssertEqual(disk.soundSeeks, seeks + 2)
        XCTAssertLessThan(disk.soundReads, reads + 12)
    }

    func testLoudAndBrokenVolumesStayInRange() throws {
        let url = movie { $0.sounds = [(48000, 1, 1, { index, _ in index % 2 == 0 ? 0.8 : -0.8 }), (48000, 1, 1, { index, _ in index % 2 == 0 ? 0.8 : -0.8 })] }
        let film = try film(.url(url)), reader = try XCTUnwrap(film.openSound(of: url, index: 0))
        for (volumes, level) in [([:], 1), ([2: .nan, 3: 0.5], 0.4), ([2: -3, 3: .infinity], 0)] as [([Int32: Float], Float)] {
            film.setVolumes(muted: false, volumes)
            guard case let .next(part) = reader.read() else { return XCTFail() }
            XCTAssertEqual(Set(part.samples), [level, -level])
        }
    }

    func testAPlacedFilmEndsWithItsPicturesWhenTheSoundIsLonger() throws {
        let url = movie { $0.sounds = [(48000, 1, 1.5, { _, _ in 0.5 })] }, film = try film(.url(url))
        for rule in [.placed(size: CGSize(width: 8, height: 4), step: (1, 20), transform: AffineTransform()), .plain] as [MediaPictureRule] {
            film.show(rule)
            let reader = try XCTUnwrap(film.openPictures(of: url))
            XCTAssertTrue(reader.seek(to: try time(1.1)))
            XCTAssertEqual(try rest(reader).last?.frame.planes[0], level(11))
            XCTAssertTrue(reader.seek(to: try time(1.4)))
            XCTAssertEqual(try rest(reader).map(\.frame.planes[0]), [level(11)])
        }
    }

    func testACollageLastsAsLongAsItsLongestFilm() throws {
        let short = movie("short") { $0.frames = 3 }, long = movie("long"), builder = editing.makeCompositionBuilder()
        let first = try XCTUnwrap(builder.insertVideo(from: short, range: nil, at: 0, intoTrack: nil)).trackID
        let second = try XCTUnwrap(builder.insertVideo(from: long, range: nil, at: 0, intoTrack: nil)).trackID
        XCTAssertNotEqual(first, second)
        builder.applyCustomCompositor(renderSize: CGSize(width: 8, height: 4), frameDuration: (1, 10), instructions: [(PlatformMediaRange(start: 0, end: 1.2), [first, second], { _, frames in frames(second) })])
        let film = try film(.composition(builder.build())), picture = try XCTUnwrap(film.contents(of: film.url)?.picture)
        XCTAssertEqual([picture.start.seconds, picture.duration.seconds], [0, 1.2])
        XCTAssertEqual(try rest(try XCTUnwrap(film.openPictures(of: film.url))).map(\.frame.planes[0]), (0 ..< 12).map(level))
    }

    func testAFileWithoutALengthHasNoPictures() throws {
        let zero = try time(0), url = movie()
        disk.described = { contents in
            PlatformMediaContents(duration: zero, picture: contents.picture.map { .init(start: zero, duration: zero, size: $0.size, frameRate: $0.frameRate) }, sounds: [])
        }
        let film = try film(.url(url))
        for rule in [.plain, .placed(size: CGSize(width: 8, height: 4), step: (1, 20), transform: AffineTransform())] as [MediaPictureRule] {
            film.show(rule)
            if let reader = film.openPictures(of: url) { XCTAssertTrue(try rest(reader).isEmpty) }
        }
    }

    func testLooksAndVolumesChangeFromAnotherThread() throws {
        let url = movie { ($0.frames, $0.sounds) = (24, [(48000, 1, 2.4, { _, _ in 0.5 })]) }, film = try film(.url(url))
        let pictures = try XCTUnwrap(film.openPictures(of: url)), sound = try XCTUnwrap(film.openSound(of: url, index: 0))
        let rules: [MediaPictureRule] = [.plain, .placed(size: CGSize(width: 4, height: 4), step: (1, 10), transform: AffineTransform())]
        var (levels, parts): ([UInt8], [Float]) = ([], [])
        DispatchQueue.concurrentPerform(iterations: 3) { index in
            switch index {
            case 0: while case let .next(picture) = pictures.read() { levels.append(picture.frame.planes[0]) }
            case 1: while case let .next(part) = sound.read() { parts += part.samples }
            default:
                for turn in 0 ..< 2000 {
                    film.show(rules[turn % 2])
                    film.setVolumes(muted: false, turn % 2 == 0 ? [:] : [2: 0])
                }
            }
        }
        XCTAssertEqual(levels, (0 ..< 24).map(level))
        XCTAssertEqual(parts.count, 115_200)
        XCTAssertTrue(Set(parts).isSubset(of: [0, 0.5]))
    }

    func testSoundGoesOnFromTheMomentOfASeek() throws {
        let url = movie { $0.sounds = [(48000, 1, 3, { index, _ in Float(index % 4096) / 4096 })] }
        let film = try film(.url(url)), reader = try XCTUnwrap(film.openSound(of: url, index: 0))
        for start in [96000, 1000, 1500, 143_000, 0] {
            XCTAssertTrue(reader.seek(to: try time(Double(start) / 48000)))
            XCTAssertEqual(try heard(reader, rate: 48000, channels: 1, from: start), (start ..< 144_000).map { Float($0 % 4096) / 4096 })
        }
        XCTAssertTrue(reader.seek(to: try time(5)))
        guard case .ended = reader.read() else { return XCTFail() }
    }

    func testWhatCannotBePlayedIsRefused() throws {
        final class Other: PlatformVideoComposition {
            let duration = 1.0, renderSize = CGSize(width: 2, height: 2), hasAudio = false, audioTrackIDs: [Int32] = []
            func withAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) -> PlatformVideoComposition { self }
        }
        XCTAssertNil(MediaFilm(.composition(Other()), disk, HeadlessPictures()))
        let missing = FixtureMovies.url("missing"), lost = try film(.url(missing))
        XCTAssertNil(lost.contents(of: missing))
        XCTAssertNil(lost.openPictures(of: missing))
        XCTAssertNil(lost.openSound(of: missing, index: 0))
        let url = movie { ($0.failsAfter, $0.sounds) = (4, [(48000, 1, 1, { _, _ in 0 })]) }, film = try film(.url(url))
        XCTAssertNil(film.contents(of: missing))
        XCTAssertNil(film.openPictures(of: missing))
        XCTAssertNil(film.openSound(of: url, index: 1))
        let reader = try XCTUnwrap(film.openPictures(of: url))
        XCTAssertEqual(try rest(reader, 3).count, 3)
        XCTAssertThrowsError(try next(reader))
        let silent = movie("silent"), song = movie("song") { ($0.frames, $0.sounds) = (0, [(48000, 1, 1, { _, _ in 0 })]) }
        XCTAssertNil(try self.film(.url(silent)).openSound(of: silent, index: 0))
        XCTAssertNil(try self.film(.url(song)).openPictures(of: song))
        XCTAssertNil(try self.film(.url(song)).contents(of: song)?.picture)
    }

    func testThePlayerPlaysCompositionsAndShowsTheirLook() throws {
        let url = movie { $0.sounds = [(48000, 1, 1.2, { _, _ in 0.5 }), (48000, 1, 1.2, { _, _ in 0.25 })] }
        let screen = Screen()
        var playback: Playback?, send: ((PlatformMoviePlaybackEvent) -> Void)?
        let player = PortableMediaPlayer(surface: screen, queue: .main, decoder: disk, pictures: HeadlessPictures(), open: { decoder, url, screen, _, events in
            (playback, send) = (Playback(decoder, url, screen), events)
            return playback
        }, schedule: { _, _ in PlatformBlockObservation {} })
        player.load(.composition(try XCTUnwrap(editing.trimmedVideo(url: url, start: 0.3, end: 0.8, includeAudio: true))))
        XCTAssertTrue(player.isLoaded)
        XCTAssertEqual(try XCTUnwrap(playback?.contents).duration.seconds, 0.5, accuracy: 1e-9)
        send?(.ready(duration: 0.5))
        player.seek(to: 0.2, tolerance: 0, completion: nil)
        XCTAssertEqual(screen.level, level(5))
        player.load(.url(url))
        XCTAssertNil(screen.level)
        XCTAssertEqual(playback?.url, url)
        send?(.ready(duration: 1.2))
        player.setVideoComposition(brighter(url))
        player.seek(to: 0.2, tolerance: 0, completion: nil)
        XCTAssertGreaterThan(try XCTUnwrap(screen.level), level(2) + 20)
        player.setVideoComposition(nil)
        player.seek(to: 0.2, tolerance: 0, completion: nil)
        XCTAssertEqual(screen.level, level(2))
        XCTAssertEqual(playback?.hear(), 0.75)
        player.updateAudioVolumes(muted: false, trackVolumes: [2: 0.5, 3: 0])
        XCTAssertEqual(playback?.hear(), 0.25)
        XCTAssertEqual(playback?.volume, 1)
        player.updateAudioVolumes(muted: false, trackVolumes: [2: 0, 3: 0])
        XCTAssertEqual(playback?.volume, 0)
        player.updateAudioVolumes(muted: false, trackVolumes: [2: 0])
        XCTAssertEqual(playback?.volume, 1)
        player.updateVolume(0.5)
        XCTAssertEqual(playback?.hear(), 0.75)
        XCTAssertEqual(playback?.volume, 0.5)
        player.updateAudioVolumes(muted: true, trackVolumes: [:])
        XCTAssertEqual(playback?.volume, 0)
        player.clear()
        XCTAssertFalse(player.isLoaded)
    }
}
