import Foundation
@testable import PlatformServices
import XCTest

final class PortableMediaEditingTests: XCTestCase {
    private let movies = FixtureMovies()
    private let black: UInt8 = 16

    private func film(_ name: String, _ change: (inout FixtureMovies.Movie) -> Void = { _ in }) -> URL {
        var movie = FixtureMovies.Movie(frames: 6)
        change(&movie)
        movies.movies[name] = movie
        return FixtureMovies.url(name)
    }

    private func check(_ shown: [(level: UInt8, time: Double)], _ expected: [(level: UInt8, time: Double)], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(shown.map(\.level), expected.map(\.level), file: file, line: line)
        for (a, b) in zip(shown, expected) { XCTAssertEqual(a.time, b.time, accuracy: 1e-6, file: file, line: line) }
    }

    private func tone(_ rate: Int, _ frequency: Double, _ level: Double) -> (Int, Int) -> Float {
        { index, channel in Float(sin(Double(index) * frequency * 2 * .pi / Double(rate)) * level / Double(channel + 1)) }
    }

    func testTrimStartsInsideAFrameAndKeepsFrameTimes() throws {
        let url = film("ntsc") { ($0.frames, $0.step) = (10, (1001, 30000)) }
        let editing = PortableMediaEditing.fixture(movies)
        let trimmed = try XCTUnwrap(editing.trimmedVideo(url: url, start: 0.05, end: 0.2, includeAudio: true))
        XCTAssertEqual(trimmed.duration, 0.15, accuracy: 1e-9)
        check(try editing.pictures(trimmed), [0, 502, 1503, 2504, 3505].enumerated().map { (FixtureMovies.level($0.offset + 1), Double($0.element) / 30000) })
        let past = film("past") { ($0.frames, $0.sounds) = (3, [(48000, 1, 0.5, { _, _ in 0.5 })]) }
        let longer = try XCTUnwrap(editing.trimmedVideo(url: past, start: 0.1, end: 0.5, includeAudio: false))
        XCTAssertEqual(longer.duration, 0.4, accuracy: 1e-9)
        check(try editing.pictures(longer), Array(zip([FixtureMovies.level(1), FixtureMovies.level(2), black, black], [0, 0.1, 0.2, 0.3])))
        XCTAssertNil(editing.trimmedVideo(url: url, start: 0.3, end: 0.2, includeAudio: true))
        XCTAssertNil(editing.trimmedVideo(url: FixtureMovies.url("missing"), start: 0, end: 1, includeAudio: true))
    }

    func testFilterShowsSourceFramesAndFillsGapsOnTheGrid() throws {
        let url = film("ten")
        let editing = PortableMediaEditing.fixture(movies)
        let builder = editing.makeCompositionBuilder()
        let track = try XCTUnwrap(builder.insertVideo(from: url, range: PlatformMediaRange(start: 0, duration: 0.2), at: 0, intoTrack: nil))
        XCTAssertNotNil(builder.insertVideo(from: url, range: PlatformMediaRange(start: 0.25, duration: 0.2), at: 0.42, intoTrack: track.trackID))
        let composition = editing.makePictureComposition(of: .composition(builder.build()), renderSize: nil, frameDuration: (1, 20), renderer: nil) { picture, _ in picture }
        let levels = [0, 1, nil, nil, nil, nil, nil, 2, 3, 4].map { $0.map(FixtureMovies.level) ?? black }
        check(try editing.pictures(composition), Array(zip(levels, [0, 0.1, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.47, 0.57])))
        check(try editing.pictures(builder.build()), Array(zip([0, 1, nil, nil, nil, 3, 4].map { $0.map(FixtureMovies.level) ?? black }, [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.57])))
    }

    func testInsertingInsideATrackMovesTheRest() throws {
        let first = film("first"), second = film("second") { $0.step = (1, 20) }
        let editing = PortableMediaEditing.fixture(movies)
        let builder = editing.makeCompositionBuilder()
        let track = try XCTUnwrap(builder.insertVideo(from: first, range: nil, at: 0, intoTrack: nil))
        XCTAssertEqual(try XCTUnwrap(builder.insertVideo(from: second, range: PlatformMediaRange(start: 0, duration: 0.1), at: 0.25, intoTrack: track.trackID)).trackID, track.trackID)
        let composition = builder.build()
        XCTAssertEqual(composition.duration, 0.7, accuracy: 1e-9)
        check(try editing.pictures(composition), Array(zip([0, 1, 2, 0, 1, 2, 3, 4, 5].map(FixtureMovies.level), [0, 0.1, 0.2, 0.25, 0.3, 0.35, 0.4, 0.5, 0.6])))
        XCTAssertEqual(try XCTUnwrap(editing.makeSampleReader(for: composition, audioChannels: 1)).frameRate, 80.0 / 7, accuracy: 1e-6)
    }

    func testJoinedClipsLeaveNoGap() throws {
        let url = film("ntsc") { ($0.frames, $0.step) = (47, (1001, 30000)) }
        let builder = PortableMediaEditing.fixture(movies).makeCompositionBuilder()
        var cursor = 0.0, track: Int32?
        for _ in 0 ..< 3 {
            let inserted = try XCTUnwrap(builder.insertVideo(from: url, range: nil, at: cursor, intoTrack: track))
            (track, cursor) = (inserted.trackID, cursor + inserted.timeRange.duration)
        }
        XCTAssertEqual(builder.build().duration, 47 * 1001.0 / 30000 * 3, accuracy: 1e-6)
    }

    func testCompositorKeepsTheLastFrameAndSeesGaps() throws {
        let long = film("long"), short = film("short") { $0.frames = 2 }
        let editing = PortableMediaEditing.fixture(movies)
        let builder = editing.makeCompositionBuilder()
        let a = try XCTUnwrap(builder.insertVideo(from: long, range: nil, at: 0, intoTrack: nil)).trackID
        let b = try XCTUnwrap(builder.insertVideo(from: short, range: nil, at: 0.1, intoTrack: nil)).trackID
        var seen: [[Bool]] = []
        let half = CGSize(width: 4, height: 4)
        builder.applyCustomCompositor(renderSize: half, frameDuration: (1, 10), instructions: [
            (PlatformMediaRange(start: 0, end: 0.4), [a, b], { _, frames in
                seen.append([frames(a) != nil, frames(b) != nil])
                return frames(b) ?? frames(a)
            }),
            (PlatformMediaRange(start: 0.4, end: 0.5), [a], { _, frames in
                seen.append([frames(a) != nil, frames(b) != nil])
                return frames(a)
            }),
        ])
        let composition = builder.build()
        XCTAssertEqual([composition.renderSize.width, composition.renderSize.height], [4, 4])
        check(try editing.pictures(composition), Array(zip([0, 0, 1, 1, 4, 5].map(FixtureMovies.level), [0, 0.1, 0.2, 0.3, 0.4, 0.5])))
        XCTAssertEqual(seen, [[true, false], [true, true], [true, true], [true, true], [true, false], [true, false]])
    }

    func testMissingPictureFailsTheReader() throws {
        let editing = PortableMediaEditing.fixture(movies)
        let builder = editing.makeCompositionBuilder()
        let track = try XCTUnwrap(builder.insertVideo(from: film("ten"), range: nil, at: 0.2, intoTrack: nil)).trackID
        builder.applyCustomCompositor(renderSize: CGSize(width: 8, height: 4), frameDuration: (1, 10), instructions: [(PlatformMediaRange(start: 0, end: 1), [track], { _, frames in frames(track) })])
        let reader = try XCTUnwrap(editing.makeSampleReader(for: builder.build(), audioChannels: 1))
        XCTAssertNil(reader.nextSample(.video))
        XCTAssertTrue(reader.start())
        XCTAssertFalse(reader.start())
        XCTAssertNil(reader.nextSample(.video))
        XCTAssertTrue(reader.failed)
        let broken = film("broken") { $0.failsAfter = 3 }
        let second = try XCTUnwrap(editing.makeSampleReader(for: try XCTUnwrap(editing.trimmedVideo(url: broken, start: 0, end: 1, includeAudio: false)), audioChannels: 1))
        XCTAssertTrue(second.start())
        XCTAssertNotNil(second.nextSample(.video))
        XCTAssertFalse(second.failed)
        XCTAssertNotNil(second.nextSample(.video))
        XCTAssertNil(second.nextSample(.video))
        XCTAssertTrue(second.failed)
        let third = try XCTUnwrap(editing.makeSampleReader(for: builder.build(), audioChannels: 1))
        XCTAssertTrue(third.start())
        third.cancel()
        XCTAssertNil(third.nextSample(.video))
        XCTAssertTrue(third.failed)
    }

    func testRotationTurnsTheSizeAndThePicture() throws {
        let editing = PortableMediaEditing.fixture(movies)
        let quarter = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 4, tY: 0)
        let url = film("turned") { $0.transform = quarter }
        XCTAssertEqual(try XCTUnwrap(editing.inspect(url: url)).orientedSize.width, 4)
        var extents: [CGRect] = []
        let composition = editing.makePictureComposition(of: .url(url), renderSize: nil, frameDuration: nil, renderer: nil) { picture, _ in
            extents.append(picture.extent)
            return picture
        }
        XCTAssertEqual(try editing.pictures(composition).count, 6)
        XCTAssertTrue(extents.allSatisfy { NSEqualRects($0, NSMakeRect(0, 0, 4, 8)) })

        let turns: [(AffineTransform, (Int, Int) -> (Int, Int))] = [
            (AffineTransform(), { ($0, $1) }), (quarter, { (3 - $1, $0) }),
            (AffineTransform(m11: -1, m12: 0, m21: 0, m22: -1, tX: 8, tY: 4), { (7 - $0, 3 - $1) }),
            (AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 0, tY: 8), { ($1, 7 - $0) }),
            (AffineTransform(m11: -1, m12: 0, m21: 0, m22: 1, tX: 8, tY: 0), { (7 - $0, $1) }),
        ]
        let small = try XCTUnwrap(PlatformVideoFrame(width: 8, height: 4, planes: [UInt8](repeating: 1, count: 48)))
        XCTAssertNil(small.turned(by: AffineTransform(scale: 2)))
        XCTAssertNil(small.turned(by: AffineTransform(rotationByDegrees: 45)))
        for (transform, place) in turns {
            movies.movies["turned"]?.transform = transform
            let track = try XCTUnwrap(MediaDraft(try XCTUnwrap(movies.contents(of: url)), of: url).planned()?.pictures.first), height = Int(track.orientedSize.height)
            for (x, y) in [(0, 0), (7, 0), (2, 3), (5, 1)] {
                let target = track.segments[0].upright.transform(CGPoint(x: CGFloat(x) + 0.5, y: 4 - CGFloat(y) - 0.5)), (column, row) = place(x, y)
                XCTAssertEqual([Double(target.x), Double(height) - Double(target.y)], [Double(column) + 0.5, Double(row) + 0.5])
            }
            let frame = try XCTUnwrap(PlatformVideoFrame(width: 8, height: 4, planes: (0 ..< 48).map { UInt8($0) }))
            let turned = try XCTUnwrap(frame.turned(by: transform))
            XCTAssertEqual([turned.width, turned.height], [Int(track.orientedSize.width), height])
            for y in 0 ..< 4 { for x in 0 ..< 8 {
                let (column, row) = place(x, y)
                XCTAssertEqual(turned.planes[row * turned.width + column], frame.planes[y * 8 + x])
                XCTAssertEqual(turned.planes[32 + row / 2 * (turned.width / 2) + column / 2], frame.planes[32 + y / 2 * 4 + x / 2])
                XCTAssertEqual(turned.planes[40 + row / 2 * (turned.width / 2) + column / 2], frame.planes[40 + y / 2 * 4 + x / 2])
            } }
        }
    }

    func testSmallerClipKeepsItsSizeInTheLowerLeftCorner() throws {
        let quarter = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 8, tY: 0)
        let large = film("large") { ($0.frames, $0.size, $0.transform) = (1, (16, 8), quarter) }, small = film("small") { $0.frames = 1 }
        let editing = PortableMediaEditing.fixture(movies)
        let builder = editing.makeCompositionBuilder()
        let track = try XCTUnwrap(builder.insertVideo(from: large, range: nil, at: 0, intoTrack: nil, preserveTransform: true)).trackID
        XCTAssertNotNil(builder.insertVideo(from: small, range: nil, at: 0.1, intoTrack: track))
        let reader = try XCTUnwrap(editing.makeSampleReader(for: builder.build(), audioChannels: 1))
        XCTAssertTrue(reader.start())
        XCTAssertNotNil(reader.nextSample(.video))
        let frame = try XCTUnwrap((reader.nextSample(.video) as? FixtureSample)?.frame)
        XCTAssertEqual([frame.width, frame.height], [8, 16])
        let level = FixtureMovies.level(0)
        XCTAssertEqual(Array(frame.planes[0 ..< 128]), (0 ..< 128).map { $0 / 8 >= 8 && $0 % 8 < 4 ? level : black })
    }

    func testClipOfAnotherSizeFillsAnUprightTrack() throws {
        let wide = film("wide") { ($0.frames, $0.size) = (1, (16, 8)) }, narrow = film("narrow") { ($0.frames, $0.size) = (2, (4, 4)) }
        let editing = PortableMediaEditing.fixture(movies)
        let builder = editing.makeCompositionBuilder()
        let track = try XCTUnwrap(builder.insertVideo(from: wide, range: nil, at: 0, intoTrack: nil)).trackID
        XCTAssertNotNil(builder.insertVideo(from: narrow, range: nil, at: 0.1, intoTrack: track))
        let reader = try XCTUnwrap(editing.makeSampleReader(for: builder.build(), audioChannels: 1))
        XCTAssertTrue(reader.start())
        XCTAssertNotNil(reader.nextSample(.video))
        for index in 0 ..< 2 {
            let frame = try XCTUnwrap((reader.nextSample(.video) as? FixtureSample)?.frame)
            XCTAssertEqual([frame.width, frame.height], [16, 8])
            XCTAssertEqual(Array(frame.planes[0 ..< 128]), [UInt8](repeating: FixtureMovies.level(index), count: 128))
        }
    }

    func testFramesConvertThereAndBack() throws {
        for look in [PlatformVideoFrame.Look(matrix: .bt709), .init(matrix: .bt601), .init(matrix: .bt709, isFullRange: true), .init(matrix: .bt601, isFullRange: true)] {
            for color: [UInt8] in [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 255], [0, 0, 0], [12, 130, 200], [250, 180, 3]] {
                let image = try XCTUnwrap(PlatformImage(width: 5, height: 3, pixels: PlatformPixels(premultipliedRGBA: Data((0 ..< 15).flatMap { _ in color + [255] }))))
                let frame = try XCTUnwrap(PlatformVideoFrame(image, look: look))
                let back = [UInt8](try XCTUnwrap(frame.image?.pixels).premultipliedRGBA)
                for (index, value) in back.enumerated() { XCTAssertLessThanOrEqual(abs(Int(value) - Int((color + [255])[index % 4])), 3, "\(look) \(color)") }
            }
        }
        let red = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data((0 ..< 4).flatMap { _ in [255, 0, 0, 255] as [UInt8] }))))
        XCTAssertEqual(PlatformVideoFrame(red)?.planes, [63, 63, 63, 63, 102, 240])
        XCTAssertEqual(PlatformVideoFrame(red, look: .init(matrix: .bt601))?.planes, [81, 81, 81, 81, 90, 240])
    }

    func testFrameFitsTheLimitsAndEndsWithTheMovie() throws {
        let editing = PortableMediaEditing.fixture(movies), url = film("still") { $0.size = (64, 32) }
        func size(_ width: CGFloat, _ height: CGFloat) -> [Int]? {
            editing.frame(of: .url(url), at: 0.1, maximumSize: CGSize(width: width, height: height), tolerance: 0).map { [$0.width, $0.height] }
        }
        XCTAssertEqual(size(0, 0), [64, 32])
        XCTAssertEqual(size(40, 0), [40, 20])
        XCTAssertEqual(size(25, 50), [25, 12])
        XCTAssertEqual(size(500, 500), [64, 32])
        movies.movies["still"]?.size = (854, 480)
        XCTAssertEqual(size(480, 480), [480, 269])
        XCTAssertEqual(size(120, 120), [120, 67])
        XCTAssertNil(editing.frame(of: .url(url), at: 0.6, maximumSize: CGSize(width: 0, height: 0), tolerance: 0))
        XCTAssertNotNil(editing.frame(of: .url(url), at: 5, maximumSize: CGSize(width: 0, height: 0), tolerance: .infinity))
        XCTAssertNil(editing.frame(of: .url(FixtureMovies.url("missing")), at: 0, maximumSize: CGSize(width: 0, height: 0), tolerance: 0))
    }

    func testAPictureIsShownOverBlack() throws {
        let url = film("pale") { ($0.frames, $0.size, $0.light, $0.tint) = (1, (180, 90), { UInt8(40 + ($0 * 5 + $1 * $1 * 2) % 180) }, { UInt8(60 + ($1 * 4 + $2 * 7 + $0 * 37) % 130) }) }
        let editing = PortableMediaEditing.fixture(movies), output = HeadlessPictures(), black = output.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 1))
        let clear = output.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 0)), pale = { (picture: PlatformPicture) in picture.applying(.dissolve(clear, amount: 0.5)).cropped(to: picture.extent) }
        for (renderer, change) in [(nil, { $0 }), (output.renderer(managesColor: false), pale)] as [(PlatformPictureRenderer?, (PlatformPicture) -> PlatformPicture)] {
            let pixels = try [black, nil].map { layer in
                let composition = editing.makePictureComposition(of: .url(url), renderSize: CGSize(width: 160, height: 80), frameDuration: nil, renderer: renderer) { picture, _ in
                    let shown = change(picture.transformed(by: AffineTransform(scale: 160 / 180)))
                    return layer.map(shown.composited) ?? shown
                }
                return try XCTUnwrap(editing.frame(of: .composition(composition), at: 0, maximumSize: .zero, tolerance: 0)?.pixels)
            }
            XCTAssertEqual(pixels[0], pixels[1])
        }
    }

    func testThumbnailsAnswerInOrder() throws {
        let editing = PortableMediaEditing.fixture(movies), url = film("thumbs")
        let done = expectation(description: "thumbnails")
        done.expectedFulfillmentCount = 4
        let lock = NSLock()
        var answers: [(Int, Double, UInt8?)] = []
        let work = editing.generateThumbnails(of: .url(url), size: CGSize(width: 8, height: 8), times: [0.3, 0, 2, 0.3]) { index, time, image in
            lock.withLock { answers.append((index, time, image?.pixels?.premultipliedRGBA.first)) }
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        work.cancel()
        XCTAssertEqual(answers.map(\.0), [0, 1, 2, 3])
        XCTAssertEqual(answers.map(\.1), [0.3, 0, 2, 0.3])
        XCTAssertNil(answers[2].2)
        XCTAssertEqual(answers[0].2, answers[3].2)
        XCTAssertNotEqual(answers[0].2, answers[1].2)
    }

    func testEndlessMoviesStayInBounds() throws {
        let endless = try XCTUnwrap(PlatformVideoTime(ticks: .max, timescale: 1)), builder = PortableMediaEditing.fixture(movies).makeCompositionBuilder(), url = film("endless")
        let picture = PlatformMediaContents.Picture(start: endless, duration: endless, size: CGSize(width: 8, height: 4), frameRate: 30)
        movies.described = { _ in PlatformMediaContents(duration: endless, picture: picture) }
        for _ in 0 ..< 20 { XCTAssertNotNil(builder.insertVideo(from: url, range: nil, at: .infinity, intoTrack: 1)) }
        XCTAssertGreaterThan(builder.build().duration, 1e9)
    }

    func testSoundFarInTheFutureStaysInBounds() throws {
        let endless = PlatformVideoTime(ticks: .max, timescale: 1), editing = PortableMediaEditing.fixture(movies)
        let url = film("late") {
            $0.sounds = [(48000, 2, 1, { _, _ in 0.5 })]
            $0.soundTime = { $0 < 24576 ? nil : endless }
        }
        let sound = try editing.sound(editing.trimmedVideo(url: url, start: 0, end: 0.6, includeAudio: true))
        XCTAssertEqual(sound.samples, (0 ..< 28800 * 2).map { $0 < 24576 * 2 ? 0.5 : 0 })
    }

    func testTimesThatLookLikeNoNumberReachTheMixer() throws {
        for ticks: Int64 in [0x7fa0_0001, 0xffa0_0001] {
            let url = film("odd") {
                $0.sounds = [(8000, 1, 8, { _, _ in 0.5 })]
                $0.soundTime = { $0 == 0 ? nil : PlatformVideoTime(ticks: ticks, timescale: MediaTicks.scale) }
            }
            let editing = PortableMediaEditing.fixture(movies), sound = try editing.sound(editing.trimmedVideo(url: url, start: 0, end: 8, includeAudio: true), channels: 1).samples
            let start = MediaSoundMix.sample(MediaTicks(value: ticks), 8000)
            XCTAssertEqual(sound, (0 ..< 64000).map { $0 < 1024 || (start ..< start + 1024).contains($0) ? 0.5 : 0 })
        }
    }

    func testAFailureBehindAPauseIsMetOnlyThere() throws {
        let url = film("failure") {
            $0.sounds = [(48000, 1, 4, { _, _ in 0.5 })]
            $0.soundTime = { $0 == 1024 ? PlatformVideoTime(ticks: 3, timescale: 1) : nil }
            $0.soundAnswer = { $0 < 2048 ? nil : .failed }
        }
        let film = PortableMediaEditing.fixture(movies).trimmedVideo(url: url, start: 0, end: 4, includeAudio: true)
        let mix = try XCTUnwrap(MediaSoundMix(try XCTUnwrap(film as? PortableMediaComposition), movies))
        var sound: [Float] = []
        for _ in 0 ..< 17 { sound += try XCTUnwrap(mix.read()) }
        XCTAssertEqual(sound, (0 ..< 17 * MediaSoundMix.block).map { $0 < 1024 ? 0.5 : 0 })
        for _ in 0 ..< 2 { XCTAssertThrowsError(try mix.read()) }
        mix.move(to: .zero)
        XCTAssertEqual(try mix.read(), Array(sound[..<MediaSoundMix.block]))
    }

    func testPacketsWithoutWholeFramesAreRefused() throws {
        let start = try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 1))
        for samples: [Float] in [[], [0.5]] {
            let url = film("packets") {
                $0.sounds = [(48000, 2, 1, { _, _ in 0.5 })]
                $0.soundAnswer = { _ in .next(PlatformMediaSound(samples: samples, time: start)) }
            }
            let film = PortableMediaEditing.fixture(movies).trimmedVideo(url: url, start: 0, end: 1, includeAudio: true)
            let mix = try XCTUnwrap(MediaSoundMix(try XCTUnwrap(film as? PortableMediaComposition), movies))
            XCTAssertThrowsError(try mix.read())
        }
    }

    func testStepsShorterThanATickGoOn() throws {
        let builder = PortableMediaEditing.fixture(movies).makeCompositionBuilder()
        XCTAssertNotNil(builder.insertVideo(from: film("steps"), range: nil, at: 0, intoTrack: nil))
        for scale: Int32 in [1_000_000_000, 1_000_000] {
            builder.applyCustomCompositor(renderSize: CGSize(width: 8, height: 4), frameDuration: (1, scale), instructions: [])
            let pictures = try XCTUnwrap(MediaPictures(try XCTUnwrap(builder.build() as? PortableMediaComposition), movies, HeadlessPictures()))
            var time = MediaTicks.zero
            for _ in 0 ..< 3000 {
                let next = try XCTUnwrap(pictures.time(after: time))
                XCTAssertLessThan(time, next)
                XCTAssertEqual(pictures.time(near: next), next)
                time = next
            }
        }
    }

    func testAPieceOfAFilmKeepsOnlyItsFiles() throws {
        let urls = [film("first"), film("second")], piece = MediaTicks.zero ..< MediaTicks(edit: 0.1)
        let films = try urls.map { MediaDraft(try XCTUnwrap(movies.contents(of: $0)), of: $0) }
        var joined = try XCTUnwrap(films[0].inserting(films[1], at: MediaTicks(edit: 0.6), intoTrack: 1))
        XCTAssertEqual(joined.urls, urls)
        XCTAssertEqual(MediaDraft().inserting(joined, MediaTicks(edit: 0.7) ..< MediaTicks(edit: 0.8))?.urls, [urls[1]])
        for _ in 0 ..< 12 { joined = try XCTUnwrap(MediaDraft().inserting(joined, piece)?.inserting(joined, piece, at: piece.upperBound, intoTrack: 1)) }
        XCTAssertEqual(joined.urls, [urls[0], urls[0]])
        XCTAssertEqual(joined.planned()?.pictures.first?.segments.map(\.url), joined.urls)
    }

    func testLongSilenceInsideASoundKeepsItsLength() throws {
        let rate = 8000, pause = 90 * rate
        let url = film("pause") {
            $0.frames = 1000
            $0.sounds = [(rate, 1, 100, { index, _ in index < 8192 ? 0.25 : 0.5 })]
            $0.soundTime = { PlatformVideoTime(ticks: Int64($0 < 8192 ? $0 : $0 + pause), timescale: Int32(rate)) }
        }
        let editing = PortableMediaEditing.fixture(movies), sound = try editing.sound(editing.trimmedVideo(url: url, start: 0, end: 100, includeAudio: true), channels: 1).samples
        XCTAssertEqual(sound.count, 100 * rate)
        XCTAssertNil(sound.indices.first { sound[$0] != ($0 < 8192 ? 0.25 : $0 < 8192 + pause ? 0 : 0.5) })
    }

    func testStrangeFrameRatesFallBackToTheUsualGrid() throws {
        let second = try XCTUnwrap(PlatformVideoTime(ticks: 1, timescale: 1)), url = film("rate") { $0.frames = 6 }
        for (rate, length) in [(1e-20, 3000), (-1, 3000), (0, 3000), (.nan, 3000), (.infinity, 3000), (1e30, 3000), (0.5, 180_000), (25, 3600), (90_000, 1)] as [(Double, Int64)] {
            let picture = PlatformMediaContents.Picture(start: second, duration: second, size: CGSize(width: 8, height: 4), frameRate: rate)
            movies.described = { _ in PlatformMediaContents(duration: second, picture: picture) }
            let builder = PortableMediaEditing.fixture(movies).makeCompositionBuilder()
            XCTAssertNotNil(builder.insertVideo(from: url, range: nil, at: 3, intoTrack: 1))
            let pictures = try XCTUnwrap(MediaPictures(try XCTUnwrap(builder.build() as? PortableMediaComposition), movies, HeadlessPictures()))
            XCTAssertEqual(try pictures.time(after: .zero), MediaTicks(index: 1, of: (length, 90_000)), "\(rate)")
        }
    }

    func testAnyAnswerOfTheDecoderIsSurvived() throws {
        final class Strange: PlatformMediaDecoding, PlatformMediaPictureReader, PlatformMediaSoundReader {
            var state: UInt64 = 7
            var left = 0

            func pick<Value>(_ values: [Value]) -> Value {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return values[Int(state >> 33) % values.count]
            }
            func time() -> PlatformVideoTime {
                let ticks: [Int64] = [0, 1, 5, 700, Int64.max / 2, Int64.max], scales: [Int32] = [1, 10, 600, 48000, Int32.max]
                return PlatformVideoTime(ticks: pick(ticks), timescale: pick(scales))!
            }
            func number() -> Double { pick([0, 1, 1, 1, -1, 0.5, 8, 1e-20, 1e20, 1e300, -1e300, .infinity, -.infinity, .nan]) }

            func contents(of url: URL) -> PlatformMediaContents? {
                let transform = pick([true, false]) ? AffineTransform() : AffineTransform(m11: CGFloat(number()), m12: CGFloat(number()), m21: CGFloat(number()), m22: CGFloat(number()), tX: CGFloat(number()), tY: CGFloat(number()))
                let size = pick([true, false]) ? CGSize(width: 8, height: 4) : CGSize(width: number(), height: number())
                let picture = PlatformMediaContents.Picture(start: time(), duration: time(), size: size, transform: transform, frameRate: number())
                let sound = PlatformMediaContents.Sound(start: time(), duration: time(), sampleRate: pick([8000, 44100, 192_000]), channels: pick([1, 2]))
                return PlatformMediaContents(duration: time(), picture: pick([picture, picture, nil]), sounds: sound.map { [$0] } ?? [])
            }
            func openPictures(of url: URL) -> PlatformMediaPictureReader? { self }
            func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { self }
            func seek(to time: PlatformVideoTime) -> Bool {
                left = 6
                return true
            }
            func answer<Value>(_ value: Value) -> PlatformMediaRead<Value> {
                left -= 1
                return left > 0 ? .next(value) : pick([.ended, .ended, .failed])
            }
            func read() -> PlatformMediaRead<PlatformMediaPicture> {
                let side = pick([(8, 4), (1, 1), (3, 5)])
                let planes = [UInt8](repeating: pick([0, 128, 255]), count: PlatformVideoFrame.bytes(width: side.0, height: side.1))
                return answer(PlatformMediaPicture(frame: PlatformVideoFrame(width: side.0, height: side.1, planes: planes)!, time: time()))
            }
            func read() -> PlatformMediaRead<PlatformMediaSound> {
                answer(PlatformMediaSound(samples: [Float](repeating: pick([0, 0.5, .nan, .infinity, -1e38]), count: pick([0, 1, 2, 1024])), time: time()))
            }
        }
        let decoder = Strange(), url = FixtureMovies.url("strange")
        let editing = PortableMediaEditing(decoder: decoder, pictures: HeadlessPictures(), samples: PlatformMediaSampleMaker(
            picture: { FixtureSample(frame: $0, time: $1) }, sound: { samples, _, _, time in FixtureSample(frame: nil, samples: samples, time: time) })) { _, format in FixtureMovieWriter(format) }
        for _ in 0 ..< 400 {
            _ = editing.inspect(url: url)
            _ = editing.frame(of: .url(url), at: decoder.number(), maximumSize: CGSize(width: 4, height: 4), tolerance: decoder.pick([0, .infinity]))
            let builder = editing.makeCompositionBuilder()
            for _ in 0 ..< 2 {
                _ = builder.insertVideo(from: url, range: decoder.pick([nil, PlatformMediaRange(start: 0, duration: 1)]), at: decoder.number(), intoTrack: 1, preserveTransform: true)
                _ = builder.insertAllAudio(from: url, range: nil, at: decoder.number())
            }
            for composition in [builder.build(), editing.trimmedVideo(url: url, start: decoder.number(), end: decoder.number(), includeAudio: true)].compactMap({ $0 }) {
                guard let reader = editing.makeSampleReader(for: composition, audioChannels: 2), reader.start() else { continue }
                for _ in 0 ..< 3 {
                    _ = reader.nextSample(.video)
                    _ = reader.nextSample(.audio)
                }
            }
        }
    }

    func testInspectReadsTheContents() throws {
        let editing = PortableMediaEditing.fixture(movies)
        let info = try XCTUnwrap(editing.inspect(url: film("info") { $0.sounds = [(48000, 1, 1, { _, _ in 0 })] }))
        XCTAssertEqual([info.duration, info.videoDuration, info.audioDuration], [1, 0.6, 1])
        XCTAssertTrue(info.hasVideo && info.hasAudio)
        XCTAssertEqual(info.title, "Title")
        XCTAssertEqual(info.locationStrings, ["+25-055/"])
        XCTAssertNil(editing.inspect(url: FixtureMovies.url("missing")))
    }

    func testSoundMixesChannelsAndVolumes() throws {
        let stereo = film("stereo") { $0.sounds = [(48000, 2, 0.5, { _, channel in channel == 0 ? 0.5 : 0.25 })] }
        let mono = film("mono") { $0.sounds = [(48000, 1, 0.25, { _, _ in 0.125 })] }
        let editing = PortableMediaEditing.fixture(movies)
        let builder = editing.makeCompositionBuilder()
        let first = builder.insertAllAudio(from: stereo, range: nil, at: 0), second = builder.insertAllAudio(from: mono, range: nil, at: 0.25)
        XCTAssertNotNil(builder.insertVideo(from: stereo, range: nil, at: 0, intoTrack: nil))
        XCTAssertEqual([first.count, second.count], [1, 1])
        let both = try editing.sound(builder.build())
        XCTAssertEqual([both.rate, both.samples.count], [48000, 48000])
        XCTAssertEqual(Array(both.samples[0 ..< 2] + both.samples[47998 ..< 48000]), [0.5, 0.25, 0.625, 0.375])
        XCTAssertEqual(both.samples.firstIndex(of: 0.625), 24000)
        let one = try editing.sound(builder.build(), channels: 1)
        XCTAssertEqual(one.samples[0], 0.75 * Float(0.5).squareRoot(), accuracy: 1e-6)
        let quiet = builder.build().withAudioVolumes(muted: true, trackVolumes: [second[0]: 0.5])
        let samples = try editing.sound(quiet).samples
        XCTAssertEqual(Array(samples[0 ..< 2] + samples[47998 ..< 48000]), [0, 0, 0.0625, 0.0625])
    }

    func testSoundTakesTheHighestRateAndStaysClean() throws {
        let low = film("low") { $0.sounds = [(44100, 1, 0.5, self.tone(44100, 997, 0.5))] }
        let high = film("high") { $0.sounds = [(48000, 1, 0.5, { _, _ in 0 })] }
        let editing = PortableMediaEditing.fixture(movies)
        let builder = editing.makeCompositionBuilder()
        XCTAssertNotNil(builder.insertVideo(from: low, range: nil, at: 0, intoTrack: nil))
        XCTAssertNotNil(builder.insertAudio(from: low, range: nil, at: 0, intoTrack: nil))
        XCTAssertNotNil(builder.insertAudio(from: high, range: nil, at: 0, intoTrack: nil))
        let mixed = try editing.sound(builder.build(), channels: 1), expected = tone(48000, 997, 0.5)
        XCTAssertEqual([mixed.rate, mixed.samples.count], [48000, 24000])
        for index in 100 ..< 23900 { XCTAssertEqual(mixed.samples[index], expected(index, 0), accuracy: 0.0002) }
    }

    func testSpeechSamplesAreMonoAndFiltered() throws {
        let url = film("speech") { $0.sounds = [(48000, 1, 1, { index, _ in
            Float(sin(Double(index) * 500 * 2 * .pi / 48000) * 0.25 + sin(Double(index) * 9000 * 2 * .pi / 48000) * 0.5)
        })] }
        var samples: [Int16] = [], times: [Double] = []
        PortableMediaEditing.fixture(movies).readMonoPCM16(url: url, sampleRate: 8000) { bytes, time in
            times.append(time)
            samples += stride(from: 0, to: bytes.count, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
        }
        XCTAssertEqual(samples.count, 8000)
        XCTAssertEqual(times, [0])
        for index in 100 ..< 7900 { XCTAssertEqual(Double(samples[index]), sin(Double(index) * 500 * 2 * .pi / 8000) * 8192, accuracy: 40) }
    }

    func testRandomEditsMatchASimpleModel() throws {
        var seed: UInt64 = 7
        func random(_ count: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(count))
        }
        let names = [film("one"), film("two") { $0.step = (1, 20) }, film("three") { $0.frames = 9 }], steps = [60, 30, 60]
        for _ in 0 ..< 60 {
            let editing = PortableMediaEditing.fixture(movies)
            let builder = editing.makeCompositionBuilder()
            var model: [UInt8?] = [], track: Int32?
            for _ in 0 ... random(4) {
                let source = random(3), length = (movies.movies[["one", "two", "three"][source]]?.frames ?? 0) * steps[source]
                let start = random(length / 3 - 7) * 3, count = min(length - start, 12 + random(66) * 3), place = random(model.count / 3 + 20) * 3
                track = try XCTUnwrap(builder.insertVideo(from: names[source], range: PlatformMediaRange(start: (Double(start) + 0.5) / 600, duration: (Double(count) + 0.5) / 600), at: (Double(place) + 0.5) / 600, intoTrack: track)).trackID
                if place > model.count { model += [UInt8?](repeating: nil, count: place - model.count) }
                model.insert(contentsOf: (start ..< start + count).map { FixtureMovies.level($0 / steps[source]) }, at: place)
            }
            let composition = try XCTUnwrap(builder.build() as? PortableMediaComposition)
            XCTAssertEqual(composition.length, MediaTicks(index: Int64(model.count), of: (1, 600)))
            let pictures = try XCTUnwrap(MediaPictures(composition, movies, HeadlessPictures()))
            for index in stride(from: 0, to: model.count, by: 7) {
                XCTAssertEqual(try pictures.frame(at: MediaTicks(index: Int64(index), of: (1, 600))).planes[0], model[index] ?? black)
            }
        }
    }
}
