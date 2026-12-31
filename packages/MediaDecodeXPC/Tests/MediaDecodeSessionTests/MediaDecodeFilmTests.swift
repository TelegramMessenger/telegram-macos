import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeFilmTests: MediaDecodeHelperTestCase {
    private static let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let tone = try! film("tone.mp4")
    private static let tenBitHEVC = Data(base64Encoded: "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")!
    private static let tenBitAV1 = Data(base64Encoded: "AAAAIGZ0eXBpc29tAAACAGlzb21hdjAxaXNvMm1wNDEAAAAIZnJlZQAAAb9tZGF0CgoAAAACr/ef/zgIMt8CFAAxwAAQggoFfAjeGNwhf6ZHQRowGS2uq6+kvV5ouGZ/PqcAx6Z7GbHt6Cd/udUBjN86rsnP8Vj99D9E0o18D482Ixyf9+bOlTqRbFZjHZ/KqCJypbaMmmSzpkyOPObrt7lpZ15CyPj0fgSobgOpiysRfSBYYzTMn/OPD/l8fiAfmY0bZGpkXOxhIGnNhrHMW7TaJ26cuKwwvq57fQasmnbw8s+NNjaPmJeryNMEXG2bHI5K++IdUehuIZWWe1yGtRqhxEbOG2P2d2NjoVq0NiwQgZna3nVXAz6lr4mLvEKnppNMn3xs/z8mW6Kyn/9xpin3T+oj4SsZdKCwCGb+5Mrv5JWn+ST3US1aButbewfy9+EkMsRwYeCZpuOfbfPA/g0bCLLKie4YKXlhE8yP+YbTRubzuWfEn0jUuVP1/LRBS0JGBzR2KoA3u3ZEUHe+xNsPwvcObjh40YceOQ4QMiQyAeBAAAADbMAQYYEUHOAEAN4cYeykFs6Cv4Bdf4sDixTdx5oyITIC4IIAAANtAAxygRRvuAQA3azQ9SH7EZ54EAnuJJA5cAAAAv5tb292AAAAbG12aGQAAAAAAAAAAAAAAAAAAAPoAAABLAABAAABAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAACTXRyYWsAAABcdGtoZAAAAAMAAAAAAAAAAAAAAAEAAAAAAAABLAAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAQAAAADAAAAAAACRlZHRzAAAAHGVsc3QAAAAAAAAAAQAAASwAAAAAAAEAAAAAAcVtZGlhAAAAIG1kaGQAAAAAAAAAAAAAAAAAACgAAAAMAFXEAAAAAAAtaGRscgAAAAAAAAAAdmlkZQAAAAAAAAAAAAAAAFZpZGVvSGFuZGxlcgAAAAFwbWluZgAAABR2bWhkAAAAAQAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAABMHN0YmwAAACsc3RzZAAAAAAAAAABAAAAnGF2MDEAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAQAAwAEgAAABIAAAAAAAAAAEPTGF2YyBsaWJhb20tYXYxAAAAAAAAAAAAAAAAAAAAAAAY//8AAAAYYXYxQ4EATAAKCgAAAAKv95//OAgAAAAKZmllbAEAAAAAEHBhc3AAAAABAAAAAQAAABRidHJ0AAAAAAAALboAAC26AAAAGHN0dHMAAAAAAAAAAQAAAAMAAAQAAAAAFHN0c3MAAAAAAAAAAQAAAAEAAAAcc3RzYwAAAAAAAAABAAAAAQAAAAMAAAABAAAAIHN0c3oAAAAAAAAAAAAAAAMAAAFuAAAAJgAAACMAAAAUc3RjbwAAAAAAAAABAAAAMAAAAD11ZHRhAAAANW1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAAAAAAAAAACGlsc3Q=")!

    private static func fixture(_ name: String) throws -> Data { try Data(contentsOf: package.appendingPathComponent("../../tools/tests/video-playback/fixtures/" + name).standardized) }

    private func fingerprint(_ planes: MediaPlaneBuffer) -> UInt64 {
        let luma = planes.width * planes.height, chroma = planes.bytes[luma...]
        func add(_ hash: UInt64, _ byte: UInt8) -> UInt64 { (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        var hash = planes.bytes[..<luma].reduce(0xcbf2_9ce4_8422_2325, add)
        for part in 0 ... 1 { hash = stride(from: luma + part, to: luma + chroma.count, by: 2).reduce(hash) { add($0, planes.bytes[$1]) } }
        return hash
    }

    private static func turned(_ film: Data, _ matrix: [Int32]) -> Data {
        var data = film
        let start = data.range(of: Data("tkhd".utf8))!.upperBound + 40, words = [matrix[0], matrix[1], 0, matrix[2], matrix[3], 0, 0, 0, 1 << 30].enumerated()
        let bytes = words.map { $0.offset < 8 ? $0.element * 65536 : $0.element }.flatMap { value in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } }
        data.replaceSubrange(start ..< start + 36, with: bytes)
        return data
    }

    func testEveryPictureIsTheOneTheStandardAsksFor() throws {
        let client = client()
        for (name, film, count, expected) in try [
            ("H.264", Self.tone, 120, 0xf33f_04ef_dfc7_dcc5), ("H.264 with weights", Self.film("weighted.mp4"), 35, 0xc2f3_8989_fde7_6c57),
            ("H.264 in quarters", Self.film("direct-quarter.mp4"), 13, 0xf8ef_fad3_fd99_b0dc), ("H.264 with raw blocks", Self.film("raw-blocks.mp4"), 3, 0xd841_b7ac_caf7_e68c),
            ("HEVC", Self.fixture("hevc.mp4"), 30, 0x367a_8801_6aba_7a3e), ("AV1", Self.fixture("av1.mp4"), 30, 0x429c_e9b8_d6ad_0d69),
            ("HEVC in 10 bits", Self.tenBitHEVC, 3, 0x6a98_728a_2e48_d0a6), ("AV1 in 10 bits", Self.tenBitAV1, 3, 0x46f9_f202_f222_e641)
        ] as [(String, Data, Int, UInt64)] {
            let stream = try open(film, ignoreEditList: true, in: client)
            var hash: UInt64 = 0, times: [MediaTime] = []
            while let frame = try picture(stream) {
                let pixels = try XCTUnwrap(frame.pixels.native)
                XCTAssertEqual([pixels.width, pixels.height], [Int(stream.info.width), Int(stream.info.height)])
                XCTAssertEqual(pixels.format, .videoRange)
                hash = ((hash << 1 | hash >> 63) ^ fingerprint(pixels)) &* 0x100_0000_01b3
                times.append(frame.pts)
            }
            XCTAssertEqual(times.count, count, name)
            XCTAssertEqual(times.map(\.seconds), times.map(\.seconds).sorted(), name)
            XCTAssertEqual(hash, expected, name)
            stream.close()
        }
    }

    func testAFilmSaysHowItIsShownAndGoesOnAfterASeek() throws {
        let stream = try open(Self.tone, in: client()), info = stream.info
        XCTAssertEqual([info.width, info.height], [320, 180])
        XCTAssertEqual(info.frameRate, 30)
        XCTAssertEqual(info.sampleAspectRatio, 1)
        XCTAssertEqual(info.duration.seconds, 4)
        var whole: [(pts: MediaTime, bytes: [UInt8]?)] = []
        while let frame = try picture(stream) { whole.append((frame.pts, frame.pixels.native?.bytes)) }
        XCTAssertEqual(whole.map { ($0.pts.seconds * 30).rounded() }, (0 ..< 120).map(Double.init))
        for index in [90, 7, 119, 0, 45] {
            XCTAssertTrue(try value { stream.seek(toSeconds: Double(index) / 30 + 0.001, preferredTimescale: 15360, completion: $0) })
            for expected in whole[index...].prefix(2) {
                let frame = try picture(stream)
                XCTAssertEqual(frame?.pts, expected.pts)
                XCTAssertEqual(frame?.pixels.native?.bytes, expected.bytes)
            }
        }
        XCTAssertTrue(try value { stream.seek(toSeconds: 60, preferredTimescale: 600, completion: $0) })
        XCTAssertNil(try picture(stream))
        stream.close()
    }

    func testASeekLandsOnThePictureJustBeforeAKeyPicture() throws {
        let stream = try open(Self.film("open-gop.mp4"), in: client())
        var whole: [(pts: MediaTime, bytes: [UInt8]?)] = []
        while let frame = try picture(stream) { whole.append((frame.pts, frame.pixels.native?.bytes)) }
        XCTAssertEqual(whole.map { ($0.pts.seconds * 25).rounded() }, (0 ..< 24).map(Double.init))
        for index in whole.indices.reversed() {
            XCTAssertTrue(try value { stream.seek(toSeconds: Double(index) / 25 + 0.001, preferredTimescale: 12800, completion: $0) })
            for expected in whole[index...].prefix(2) {
                let frame = try picture(stream)
                XCTAssertEqual(frame?.pts, expected.pts, "\(index)")
                XCTAssertEqual(frame?.pixels.native?.bytes, expected.bytes, "\(index)")
            }
        }
        stream.close()
    }

    private func checkTheCardAgainstTheProcessor(_ name: String, pictures count: Int, seekTo seconds: Double) throws {
        let film = try Self.film(name)
        let runs = try [false, true].map { hardware -> [(pts: MediaTime, bytes: [UInt8]?)] in
            let client = client(), stream = try value { client.open(input: ClipInput(film), size: Int64(film.count), identity: UUID().uuidString, audio: false, hardware: hardware, completion: $0) }.get()
            defer { stream.close() }
            var pictures: [(pts: MediaTime, bytes: [UInt8]?)] = []
            while let frame = try picture(stream) { pictures.append((frame.pts, frame.pixels.native?.bytes)) }
            XCTAssertTrue(try value { stream.seek(toSeconds: seconds, preferredTimescale: 600, completion: $0) })
            while let frame = try picture(stream) { pictures.append((frame.pts, frame.pixels.native?.bytes)) }
            return pictures
        }
        XCTAssertEqual(runs[0].count, count, name)
        XCTAssertEqual(runs[1].map(\.pts), runs[0].map(\.pts), name)
        XCTAssertTrue(zip(runs[0], runs[1]).allSatisfy { $0.bytes != nil && $0.bytes == $1.bytes }, name)
    }

    func testTheGraphicsCardGivesThePicturesOfTheProcessor() throws {
        for name in ["card-h264.mp4", "open-gop.mp4", "card-av1.mp4"] { try checkTheCardAgainstTheProcessor(name, pictures: 33, seekTo: 0.6) }
        try checkTheCardAgainstTheProcessor("ten-bits-4k.mp4", pictures: 8, seekTo: 0.2)
    }

    static func usesCard(_ name: String, hardware: Bool = true) throws -> Bool {
        var options = MDSessionOptions(), frame = MDSessionFrame()
        (options.video, options.hardware) = (true, hardware)
        return try MediaDecodeSessionTests.withSession(film(name), options) { session in
            XCTAssertEqual(Int(MDSessionRead(try XCTUnwrap(session), &frame)), Int(MDDecodeFrame), name)
            return frame.hardwareAccelerated
        }
    }

    func testTheGraphicsCardDecodesLargeFilmsWhenItIsAskedFor() throws {
        XCTAssertFalse(try Self.usesCard("card-h264.mp4", hardware: false))
        XCTAssertFalse(try Self.usesCard("tone.mp4"))
        for name in ["card-h264.mp4", "open-gop.mp4", "card-av1.mp4", "ten-bits-4k.mp4"] {
            try XCTSkipUnless(try Self.usesCard(name), "no graphics card decodes \(name) here")
        }
    }

    func testTwo4KFilmsWithTenBitsPlayTogetherOnTheGraphicsCard() throws {
        let film = try Self.film("ten-bits-4k.mp4"), clients = [client(), client()]
        func open(hardware: Bool) throws -> MediaDecodeStream {
            try value { clients[hardware ? 1 : 0].open(input: ClipInput(film), size: Int64(film.count), identity: UUID().uuidString, audio: false, hardware: hardware, completion: $0) }.get()
        }
        let processor = try open(hardware: false)
        XCTAssertThrowsError(try open(hardware: false)) { XCTAssertEqual($0 as? MediaDecodeError, .busy) }
        processor.close()
        try XCTSkipUnless(try Self.usesCard("ten-bits-4k.mp4"), "no graphics card decodes HEVC with 10 bits here")
        let films = (0 ..< 2).compactMap { _ in try? open(hardware: true) }
        defer { films.forEach { $0.close() } }
        XCTAssertEqual(films.count, MDHardwareSharesMemory() ? 1 : 2)
        for time in 0 ..< 6 {
            for film in films {
                let frame = try XCTUnwrap(picture(film))
                XCTAssertEqual((frame.pts.seconds * 24).rounded(), Double(time))
                XCTAssertEqual([frame.pixels.native?.width, frame.pixels.native?.height], [3840, 2160])
            }
        }
    }

    func testAFilmThatRestsGivesItsPlaceAndGoesOnWhereItStood() throws {
        let data = try Self.film("ten-bits-4k.mp4"), client = client()
        func open() throws -> MediaDecodeStream {
            try value { client.open(input: ClipInput(data), size: Int64(data.count), identity: UUID().uuidString, audio: false, hardware: false, completion: $0) }.get()
        }
        let resting = try open(), start = Date()
        defer { resting.close() }
        var shown: [Double?] = []
        while Date().timeIntervalSince(start) < 1 {
            XCTAssertTrue(try value { resting.seek(to: .zero, completion: $0) })
            shown = [try picture(resting)?.pts.seconds]
            XCTAssertThrowsError(try open(), "a film that plays lost its place") { XCTAssertEqual($0 as? MediaDecodeError, .busy) }
        }
        var other: MediaDecodeStream?, times: [Double?] = []
        for _ in 0 ..< 30 where other == nil {
            Thread.sleep(forTimeInterval: 0.1)
            other = try? open()
        }
        let playing = try XCTUnwrap(other, "a film that rests kept its place"), goesOn = expectation(description: "the film goes on")
        resting.read {
            if case let .success(.video(frame)?) = $0 { shown.append(frame.pts.seconds) }
            goesOn.fulfill()
        }
        while let frame = try picture(playing) { times.append(frame.pts.seconds) }
        XCTAssertEqual(shown, [0], "two films took the place from each other")
        playing.close()
        wait(for: [goesOn], timeout: 20)
        while let frame = try picture(resting) { shown.append(frame.pts.seconds) }
        XCTAssertEqual(shown, times)
    }

    func testAFilmThatGaveItsPlaceTakesTheOneOfAFilmThatRests() throws {
        let data = try Self.film("many-pictures-4k.mp4"), service = Self.service(), client = MediaDecodeClient { service }, inspector = MediaDecodeClient { service }
        func retry<T>(_ body: () throws -> T?) throws -> T {
            for _ in 0 ..< 30 {
                if let result = try? body() { return result }
                Thread.sleep(forTimeInterval: 0.1)
            }
            return try XCTUnwrap(try body())
        }
        func open(in client: MediaDecodeClient, editPixels: Int32 = 0) throws -> MediaDecodeStream {
            try value { client.open(input: ClipInput(data), size: Int64(data.count), identity: UUID().uuidString, audio: false, hardware: false, editPixels: editPixels, completion: $0) }.get()
        }
        func next(_ stream: MediaDecodeStream) throws -> Int { Int((try retry { try picture(stream) }.pts.seconds * 25).rounded()) }
        let first = try open(in: client)
        XCTAssertEqual(try next(first), 0)
        try retry { try open(in: inspector, editPixels: 3840 * 2160) }.close()
        let other = try retry { () -> MediaDecodeStream? in
            XCTAssertTrue(try value { first.seek(toSeconds: 0.04, preferredTimescale: 25, completion: $0) })
            return try open(in: client)
        }
        XCTAssertEqual(try next(other), 0)
        XCTAssertEqual(try [next(first), next(first)], [1, 2])
        first.close()
        XCTAssertEqual(try [next(other), next(other)], [1, 2])
        other.close()
    }

    func testA4KFilmWithTenBitsPlaysNextToASmallerFilm() throws {
        let client = client(), small = try open(Self.tone, in: client), large = try open(Self.film("ten-bits-4k.mp4"), in: client)
        defer { [small, large].forEach { $0.close() } }
        var times: [Double] = []
        while let frame = try picture(large) {
            XCTAssertEqual([frame.pixels.native?.width, frame.pixels.native?.height], [3840, 2160])
            XCTAssertNotNil(try picture(small))
            times.append((frame.pts.seconds * 24).rounded())
        }
        XCTAssertEqual(times, (0 ..< 6).map(Double.init))
    }

    private static var workingLimit = Int64.max

    func testAFilmThatLeavesTheGraphicsCardWaitsForItsMemory() throws {
        try XCTSkipUnless(try Self.usesCard("card-changes.mp4"), "no graphics card decodes AV1 here")
        var options = MDSessionOptions(), frame = MDSessionFrame()
        (options.video, options.hardware) = (true, true)
        options.reserveWorking = { _, bytes in bytes <= MediaDecodeFilmTests.workingLimit }
        defer { Self.workingLimit = .max }
        try MediaDecodeSessionTests.withSession(Self.film("card-changes.mp4"), options) { session in
            let session = try XCTUnwrap(session)
            Self.workingLimit = 12 << 20
            var times: [Int64] = [], status = 0
            func readOn() {
                repeat {
                    status = Int(MDSessionRead(session, &frame))
                    if status == Int(MDDecodeFrame) { times.append(frame.pts * 24 / Int64(frame.timescale)) }
                } while status == Int(MDDecodeFrame)
            }
            readOn()
            XCTAssertEqual(times, Array(0 ..< 12))
            XCTAssertEqual(status, Int(MDDecodeBackpressure))
            Self.workingLimit = .max
            readOn()
            XCTAssertEqual(times, Array(0 ..< 24))
            XCTAssertEqual(status, Int(MDDecodeEnd))
        }
    }

    func testAFilmThatKeepsMorePicturesThanItsLevelAllowsPlaysOnTheGraphicsCard() throws {
        try XCTSkipUnless(try Self.usesCard("understated.mp4"), "no graphics card decodes HEVC with 10 bits here")
        let stream = try open(Self.film("understated.mp4"), in: client())
        var times: [Double] = []
        for _ in 0 ..< 40 where times.count < 14 {
            do { if let frame = try picture(stream) { times.append((frame.pts.seconds * 30).rounded()) } } catch MediaDecodeError.busy {}
        }
        XCTAssertEqual(times, (0 ..< 14).map(Double.init))
        stream.close()
    }

    func testAFilmWithoutAMemoryLimitLeavesTheGraphicsCardToo() throws {
        var options = MDSessionOptions(), frame = MDSessionFrame(), times: [Int64] = []
        (options.video, options.hardware) = (true, true)
        try MediaDecodeSessionTests.withSession(Self.film("card-changes.mp4"), options) { session in
            let session = try XCTUnwrap(session)
            while MDSessionRead(session, &frame) == Int32(MDDecodeFrame) { times.append(frame.pts * 24 / Int64(frame.timescale)) }
        }
        XCTAssertEqual(times, Array(0 ..< 24))
    }

    func testTheProcessorGoesOnWhereTheGraphicsCardCannot() throws {
        try checkTheCardAgainstTheProcessor("card-changes.mp4", pictures: 45, seekTo: 0.125)
    }

    func testTheFirstFrameIsTurnedAndScaledIntoTheAskedSize() throws {
        let client = client()
        func pixels(_ data: Data, _ width: Int, _ height: Int) throws -> (MediaDecodeFirstFrame, [UInt8]) {
            let frame = try firstFrame(data, width, height, in: client)
            return (frame, Array(try XCTUnwrap(frame.image.pixels).premultipliedRGBA))
        }
        let (upright, plain) = try pixels(Self.tone, 320, 320), (turned, quarter) = try pixels(Self.turned(Self.tone, [0, 1, -1, 0]), 320, 320)
        XCTAssertEqual([upright.image.width, upright.image.height], [320, 180])
        XCTAssertEqual(upright.sourceSize, CGSize(width: 320, height: 180))
        XCTAssertEqual([turned.image.width, turned.image.height], [180, 320])
        XCTAssertEqual(turned.sourceSize, CGSize(width: 180, height: 320))
        var expected: [UInt8] = []
        for y in 0 ..< 320 {
            for x in 0 ..< 180 {
                let start = ((179 - x) * 320 + y) * 4
                expected += plain[start ..< start + 4]
            }
        }
        XCTAssertTrue(quarter == expected)
        XCTAssertGreaterThan(Set(plain).count, 100)
        let small = try firstFrame(Self.tone, 80, 45, in: client), size = try XCTUnwrap(MediaDecodeFramePlan.fit(upright.sourceSize, within: CGSize(width: 80, height: 45))).size
        XCTAssertEqual([small.image.width, small.image.height], [Int(size.width), Int(size.height)])
        XCTAssertEqual(small.sourceSize, upright.sourceSize)
    }

    func testAPictureOfAFilmStandsLikeItsFirstFrameInItsColors() throws {
        let client = client()
        for (name, matrix) in [("tone.mp4", [1, 0, 0, 1]), ("tone.mp4", [0, 1, -1, 0]), ("tone.mp4", [-1, 0, 0, -1]), ("tone.mp4", [0, -1, 1, 0]), ("wide-screen.mp4", [1, 0, 0, 1]), ("card-h264.mp4", [1, 0, 0, 1])] as [(String, [Int32])] {
            let film = Self.turned(try Self.film(name), matrix), stream = try open(film, in: client)
            let picture = try XCTUnwrap(try picture(stream)?.image(info: stream.info, maximumSize: CGSize(width: 1920, height: 1920)))
            let first = try firstFrame(film, 1920, 1920, in: client).image
            stream.close()
            XCTAssertEqual([picture.width, picture.height], [first.width, first.height])
            XCTAssertEqual(try XCTUnwrap(picture.pixels).premultipliedRGBA, try XCTUnwrap(first.pixels).premultipliedRGBA, "\(name) \(matrix)")
        }
    }

    func testSoundOfEveryKindComesInOneFormat() throws {
        let client = client()
        for (name, length, loudness) in [("tone.mp4", 177_152, 2035.0), ("tone.mp3", 44_100, 1945.2), ("voice.ogg", 132_300, 2020.1), ("flac.mp4", 132_300, 98.3),
                                         ("surround.opus", 35_280, 2686.0), ("opus.mp4", 132_896, 4901.0), ("mp3.mp4", 132_344, 4670.4), ("vorbis.ogg", 21_922, 2057.0)] as [(String, Int, Double)] {
            let stream = try open(Self.film(name), audio: true, in: client)
            XCTAssertEqual([stream.info.sampleRate, stream.info.channels], [44100, 2], name)
            var count = 0, packets = 0, power = 0.0, end = 0.0
            while case let .audio(frame)? = try value({ stream.read(completion: $0) }).get() {
                XCTAssertEqual(frame.data.count, frame.sampleCount * 4, name)
                if packets > 1 { XCTAssertEqual(frame.pts.seconds, end, accuracy: 0.001, name) }
                packets += 1
                end = frame.pts.seconds + Double(frame.sampleCount) / 44100
                count += frame.sampleCount
                let bytes = Array(frame.data)
                for index in stride(from: 0, to: bytes.count, by: 2) { power += pow(Double(Int16(truncatingIfNeeded: Int(bytes[index]) | Int(bytes[index + 1]) << 8)), 2) }
            }
            XCTAssertLessThanOrEqual(abs(count - length), 64, "\(name): \(count)")
            XCTAssertEqual((power / Double(count * 2)).squareRoot(), loudness, accuracy: loudness / 100, name)
            stream.close()
        }
    }

    func testDamagedAndForeignFilesAreRefusedAndTheNextOneOpens() throws {
        let client = client()
        for (index, data) in [Self.tone.prefix(40), Data(Self.tone.reversed()), Self.tone.prefix(3000)].enumerated() {
            XCTAssertThrowsError(try open(data, in: client), "\(index)") { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
            XCTAssertThrowsError(try firstFrame(data, 32, 32, in: client), "\(index)") { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        }
        XCTAssertThrowsError(try open(Self.film("tone.mp3"), in: client)) { XCTAssertEqual($0 as? MediaDecodeError, .missingTrack) }
        XCTAssertThrowsError(try open(Self.tone, in: client) { _ in Data() }) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        XCTAssertNotNil(try picture(open(Self.tone, in: client)))
    }

    func testInputInSmallPartsGivesTheSamePictures() throws {
        let client = client(), whole = try open(Self.tone, in: client), parts = try open(Self.tone, in: client) { $0.prefix(40_000) }
        for _ in 0 ..< 5 { XCTAssertEqual(try picture(parts)?.pixels.native?.bytes, try picture(whole)?.pixels.native?.bytes) }
        [whole, parts].forEach { $0.close() }
    }
}
