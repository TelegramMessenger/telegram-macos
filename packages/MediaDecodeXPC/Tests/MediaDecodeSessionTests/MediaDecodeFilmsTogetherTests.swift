#if !os(macOS)
import Foundation
import MediaDecodeValidation
import XCTest
@testable import MediaDecodeServer
@testable import MediaDecodeXPC

private struct Picture: Equatable, CustomStringConvertible {
    let times: [Int64]
    let bytes: [UInt8]
    var milliseconds: Int64 { times[0] * 1000 / times[2] }
    var description: String { "\(times) \(bytes.count) bytes, sum \(bytes.reduce(0) { $0 + Int($1) })" }
}

final class Film {
    let data: Data
    let stream: MediaDecodeHelperStream
    private(set) var refusals: [Bool] = []

    init(_ data: Data, _ budget: MediaDecodeSurfaceBudget, _ kind: MediaDecodeStreamKind = .playback(audio: false)) {
        self.data = data
        stream = MediaDecodeHelperStream(size: Int64(data.count), kind: kind, budget: budget)
    }

    private func finish(_ first: MediaDecodeAnswer) -> MediaDecodeAnswer {
        var answer = first
        while let need = answer.reply.need { answer = stream.supply(offset: need.offset, bytes: Data(data.dropFirst(Int(need.offset)).prefix(need.count))) }
        return answer
    }

    func open(editPixels: Int32 = 0) -> MediaDecodeReply.Status { finish(stream.open(ignoreEditList: false, editPixels: editPixels)).reply.status }

    func seek(_ milliseconds: Int64) -> MediaDecodeReply.Status { finish(stream.seek(milliseconds, timescale: 1000)).reply.status }

    func next() -> MediaDecodeAnswer { finish(stream.read()) }

    fileprivate func read() -> (status: MediaDecodeReply.Status, picture: Picture?) {
        let answer = next()
        if answer.reply.status == .busy { refusals.append(answer.reply.needsRoom) }
        guard answer.reply.status == .frame, let surface = answer.surface else { return (answer.reply.status, nil) }
        stream.release([answer.reply.values[3]])
        return (.frame, Picture(times: Array(answer.reply.values[0 ..< 3]), bytes: surface.bytes))
    }

    fileprivate func rest() -> (pictures: [Picture], status: MediaDecodeReply.Status) {
        var pictures: [Picture] = []
        while true {
            let (status, picture) = read()
            guard let picture else { return (pictures, status) }
            pictures.append(picture)
        }
    }
}

private final class Helper {
    let budget: MediaDecodeSurfaceBudget
    private var closes: [() -> Void] = []

    init(_ bytes: Int = 432 << 20) { budget = MediaDecodeSurfaceBudget(maximumBytes: bytes, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes) }

    func film(_ name: String, editPixels: Int32 = 0) throws -> Film { film(try MediaDecodeHelperTestCase.film(name), editPixels: editPixels) }

    func film(_ data: Data, editPixels: Int32 = 0) -> Film {
        let film = Film(data, budget)
        closes.append(film.stream.close)
        XCTAssertEqual(film.open(editPixels: editPixels), .opened)
        return film
    }

    func encoder(_ width: Int, _ height: Int) -> MediaEncodeHelperStream {
        let encoder = MediaEncodeHelperStream(.pictures(.init(width: Int32(width), height: Int32(height), thousandthsOfFrameRate: 30_000, keyFrameInterval: 60, timescale: 90_000, bitRate: 8_000_000, isBT601: false, isFullRange: false)),
                                              stream: 1, budget: budget)
        closes.append(encoder.close)
        return encoder
    }

    func close() {
        closes.forEach { $0() }
        XCTAssertEqual(budget.reservedBytes, 0)
    }
}

final class MediaDecodeFilmsTogetherTests: MediaDecodeHelperTestCase {
    private typealias Course = (pictures: [Picture], status: MediaDecodeReply.Status, opened: Int, playing: Int)
    private typealias Playing = (film: Film, expected: ArraySlice<Picture>, status: MediaDecodeReply.Status)

    private static let wide = try! film("wide.webm")
    private static let turning = try! film("turning.webm")
    private static let parts = try! film("parts.mp4")
    private static let long = try! film("long.webm")
    private static let far = try! film("far.webm")
    private static let learned = try! film("learned.webm")
    private static let pieces = try! film("pieces.mp4")
    private static let stream = try! film("stream.ts")
    private static let late = patched(try! film("late.mkv"), [0x01, 0x9e, 0x42, 0x89, 0x3f, 0xf3], at: 0, [0x1f])
    private static let early = patched(wide, [0x81, 0x00, 0x00, 0x80], at: 1, [0xff, 0xef])
    private static let untimed = patched(turning, [0x23, 0xe3, 0x83, 0x83], at: 0, [0xec, 0x85])
    private static let unmarked = patched(patched(parts, Array("stss".utf8), at: 11, [1]), Array("ctts".utf8), at: 51, [2])
    private static let damaged = patched(wide, [0x81, 0x00, 0x64, 0x00], at: 4, [0x00])

    private static func patched(_ data: Data, _ mark: [UInt8], at offset: Int, _ bytes: [UInt8]) -> Data {
        var data = data
        let start = data.range(of: Data(mark))!.lowerBound + offset
        data.replaceSubrange(start ..< start + bytes.count, with: bytes)
        return data
    }

    private func alone(_ data: Data, from milliseconds: Int64? = nil) -> Course {
        let helper = Helper(), film = helper.film(data), opened = helper.budget.reservedBytes
        if let milliseconds { XCTAssertEqual(film.seek(milliseconds), .sought) }
        var course: Course = ([], .waiting, opened, opened)
        while course.status == .waiting || course.status == .frame {
            let (status, picture) = film.read()
            course.status = status
            course.playing = max(course.playing, helper.budget.reservedBytes)
            if let picture { course.pictures.append(picture) }
        }
        helper.close()
        return course
    }

    private func crowded(_ films: [Data]) -> Helper {
        let courses = films.map { alone($0) }
        return Helper(courses.reduce(-1) { $0 + $1.opened } + courses.map { $0.playing - $0.opened }.max()!)
    }

    private func playInTurn(_ films: [Playing]) {
        var films = films
        while !films.isEmpty {
            var moved = false
            for index in films.indices.reversed() {
                let (status, picture) = films[index].film.read()
                if status == .busy { continue }
                moved = true
                if let picture { XCTAssertEqual(picture, films[index].expected.popFirst()) } else {
                    XCTAssertEqual(status, films[index].status)
                    XCTAssertEqual(films[index].expected.count, 0)
                    films.remove(at: index).film.stream.close()
                }
            }
            guard moved else { return XCTFail("\(films.count) films stop each other, \(films.map(\.expected.count)) pictures are missing") }
        }
    }

    func testFilmsThatFitAloneNeverStopEachOther() {
        XCTAssertEqual([Self.wide, Self.turning, Self.parts, Self.unmarked, Self.damaged].map { alone($0).pictures.count }, [14, 14, 15, 15, 6])
        XCTAssertEqual(alone(Self.damaged).status, .rejected)
        for data in [[Self.wide, Self.wide], [Self.wide, Self.turning, Self.wide, Self.wide], [Self.turning, Self.wide, Self.turning], [Self.damaged, Self.wide, Self.turning], [Self.parts, Self.parts], [Self.unmarked, Self.wide, Self.early]] {
            let helper = crowded(data), films = data.map { helper.film($0) }
            playInTurn(zip(films, data).map { film, data in
                let course = alone(data)
                return (film, course.pictures[...], course.status)
            })
            helper.close()
        }
    }

    private func retryBusy(_ read: () -> (status: MediaDecodeReply.Status, picture: Picture?)) -> (status: MediaDecodeReply.Status, picture: Picture?) {
        let deadline = DispatchTime.now() + 2
        var result = read()
        while result.status == .busy, DispatchTime.now() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
            result = read()
        }
        return result
    }

    private func readDetails(_ name: String, _ command: MediaDecodeCommand, _ budget: MediaDecodeSurfaceBudget) throws {
        let data = try Self.film(name)
        XCTAssertEqual(retryBusy {
            let details = Film(data, budget, .probe(command))
            defer { details.stream.close() }
            return (details.open(), nil)
        }.status, .facts)
    }

    func testARequestForRoomDuringAReadIsHonoredBeforeTheNextRead() throws {
        let helper = Helper(), film = try helper.film("large.mp4")
        defer { helper.close() }
        XCTAssertEqual(film.read().picture, alone(film.data).pictures.first)
        Thread.sleep(forTimeInterval: 0.06)
        _ = film.stream.lane.start {
            XCTAssertTrue(helper.budget.requestRoom(forExport: true))
            XCTAssertGreaterThan(helper.budget.reservedBytes, 0)
            return MediaDecodeAnswer(.done)
        }
        XCTAssertEqual(helper.budget.reservedBytes, 0)
    }

    func testMovieDetailsCanBeReadDuringA4KExport() throws {
        let helper = Helper()
        defer { helper.close() }
        XCTAssertEqual(helper.encoder(3840, 2160).open().reply.status, .encoded)
        let film = try helper.film("many-pictures-4k.mp4", editPixels: 3840 * 2160)
        for (count, command) in [(12, .timing(fragment: false)), (1, .metadata(fileExtension: "mp4"))] as [(Int, MediaDecodeCommand)] {
            for _ in 0 ..< count { XCTAssertEqual(retryBusy(film.read).status, .frame) }
            XCTAssertGreaterThan(helper.budget.reservedBytes, 400 << 20)
            try readDetails("large.mp4", command, helper.budget)
        }
        XCTAssertEqual(retryBusy(film.read).status, .frame)
    }

    func testMovieDetailsCanBeReadWhileAFilmTakesAllTheMemory() throws {
        let name = "many-pictures-4k.mp4", course = try alone(Self.film(name)), helper = Helper(course.playing + 2 << 20), film = try helper.film(name)
        defer { helper.close() }
        for (picture, command) in zip(course.pictures, [MediaDecodeCommand.timing(fragment: false), .metadata(fileExtension: "mp4")]) {
            XCTAssertEqual(retryBusy(film.read).picture, picture)
            try readDetails(name, command, helper.budget)
        }
        XCTAssertEqual(retryBusy(film.read).picture, course.pictures[2])
    }

    func testSoftwarePlaybackOf4KCanResumeWithA4KEncoderOpen() throws {
        let helper = Helper(), encoder = helper.encoder(3840, 2160), playback = try helper.film("many-pictures-4k.mp4")
        defer { helper.close() }
        XCTAssertEqual(playback.read().status, .frame)
        XCTAssertEqual(retryBusy { (encoder.open().reply.status, nil) }.status, .encoded)
        for index in 1 ..< 24 { XCTAssertEqual(retryBusy(playback.read).picture?.milliseconds, Int64(index) * 40) }
        XCTAssertEqual(playback.read().status, .ended)
    }

    func testExportAndPlaybackCanResumeWhileTheOtherIsPaused() throws {
        let helper = Helper(), playback = try helper.film("large.mp4"), expected = alone(playback.data).pictures
        defer { helper.close() }
        XCTAssertEqual(helper.encoder(3840, 2160).open().reply.status, .encoded)
        let export = try helper.film("many-pictures-4k.mp4", editPixels: 3840 * 2160)
        for group in 0 ..< 4 {
            for index in group * 5 ..< group * 5 + 5 { XCTAssertEqual(retryBusy(playback.read).picture, expected[index]) }
            Thread.sleep(forTimeInterval: 0.1)
            for index in group * 6 ..< group * 6 + 6 { XCTAssertEqual(retryBusy(export.read).picture?.milliseconds, Int64(index) * 40) }
        }
        XCTAssertEqual(export.refusals.first, false, "the helper made room itself")
        for film in [export, playback] { XCTAssertEqual(retryBusy(film.read).status, .ended) }
    }

    func testCuttingA4KFilmToHDWhileAnotherPlays() throws {
        for (start, playing) in [(0, "upright.mp4"), (560, nil), (560, "upright.mp4"), (0, "large.mp4"), (560, "large.mp4")] as [(Int64, String?)] {
            let helper = Helper(), other = try playing.map { try helper.film($0) }, context = "\(start), playback \(playing ?? "none")"
            defer { helper.close() }
            XCTAssertEqual(helper.encoder(1920, 1080).open().reply.status, .encoded)
            let film = try helper.film("many-pictures-4k.mp4", editPixels: 1920 * 1080)
            if start > 0 { XCTAssertEqual(film.seek(start), .sought) }
            var times: [Int64] = [], status = MediaDecodeReply.Status.frame
            while status == .frame || (status == .busy && film.refusals.count <= 4) {
                let (next, picture) = film.read()
                if let time = picture?.milliseconds, time >= start { times.append(time) }
                status = next
            }
            XCTAssertEqual(status, .ended, "\(context), \(times.count) pictures")
            XCTAssertEqual(times, Array(stride(from: start, to: 960, by: 40)), context)
            if let other { XCTAssertEqual(other.rest().pictures.count, playing == "large.mp4" ? 20 : 2) }
        }
    }

    func testTheEncoderOpensBeforeReadingTheFirstAV1Picture() throws {
        for (name, width, height, count) in [("av1-4k.mp4", 3840, 2026, 12), ("av1-4096.mp4", 3840, 2160, 5), ("av1-4096.mp4", 3328, 1872, 5), ("vp9-4096.webm", 3840, 2160, 5)] {
            let helper = Helper(), encoder = helper.encoder(width, height)
            defer { helper.close() }
            XCTAssertEqual(encoder.open().reply.status, .encoded)
            let film = try helper.film(name, editPixels: Int32(width * height))
            for frame in 0 ..< count {
                XCTAssertEqual(film.read().status, .frame, name)
                XCTAssertEqual(encoder.write(Data(count: width * height * 3 / 2), time: Int64(frame * 3000)).reply.status, .encoded, name)
            }
            XCTAssertEqual(film.read().status, .ended, name)
        }
    }

    func testEvery4KFilmLeavesRoomForItsEncoder() throws {
        for (name, count, playing) in [("plain-4k.mp4", 12, "upright.mp4"), ("level-six-4k.mp4", 12, nil), ("eight-pictures-4k.mp4", 16, nil), ("many-pictures-4k.mp4", 24, nil), ("hevc-4k.mp4", 12, "upright.mp4"),
                                       ("ten-bits-4k.mp4", 6, nil), ("av1-4k.mp4", 12, nil), ("vp9-4k.webm", 12, nil)] as [(String, Int, String?)] {
            let helper = Helper(), other = try playing.map { try helper.film($0) }, film = try helper.film(name, editPixels: 3840 * 2160)
            defer { helper.close() }
            XCTAssertNotNil(film.read().picture, name)
            XCTAssertEqual(helper.encoder(3840, 2160).open().reply.status, .encoded, name)
            let parts = [film.rest(), film.rest()]
            XCTAssertEqual(parts.map(\.pictures.count).reduce(1, +), count, name)
            XCTAssertEqual(parts[1].status, .ended, name)
            withExtendedLifetime(other) {}
        }
    }

    private static let stereo = MediaEncodeFormat.sounds(.init(inputRate: 48_000, inputChannels: 2, rate: 48_000, channels: 2, bitRate: 96_000))

    func testAnExpiredOpenLeavesNoEncoderOrReservation() {
        let streams = MediaEncodeHelperStreams(), budget = Helper(3 << 20).budget
        for expired in [true, false] {
            for id in 1 ... Int64(13) {
                let answer = streams.open(id, Self.stereo, budget: budget) { expired || budget.reservedBytes > 0 }
                XCTAssertEqual(answer.reply.status, expired ? .rejected : .encoded)
                XCTAssertEqual(streams.with(id) { $0.finish() }.reply.status, .unknownStream)
                XCTAssertEqual(budget.reservedBytes, 0)
            }
        }
    }

    func testAnEncoderHasFourThreadsWhereverTheyHadRoomAndOneOtherwise() {
        for (width, height, room, threads) in [(2880, 1800, 24, 4), (3440, 1440, 24, 4), (1920, 1080, 24, 4), (2880, 1800, 20, 1), (3840, 2160, 40, 1), (3840, 2160, 15, 1), (3840, 2160, 14, 0), (640, 480, 40, 1)] {
            let helper = Helper(), encoder = helper.encoder(width, height), owner = UUID()
            defer { helper.close() }
            XCTAssertTrue(helper.budget.reserveWorking(owner: owner, bytes: 432 << 20 - width * height * room - (room == 24 ? 8 : 16) << 20))
            let opened = encoder.open().reply
            XCTAssertEqual([opened.status == .encoded, opened.needsRoom], [threads > 0, threads == 0], "\(width) \(room)")
            var rest = encoder.write(Data(count: width * height * 3 / 2), time: 0).reply.packets?.first?.data ?? Data(), slices = 0
            while let kind = rest.dropFirst(4).first {
                slices += [1, 5].contains(kind & 31) ? 1 : 0
                rest = rest.dropFirst(4 + rest.prefix(4).reduce(0) { $0 << 8 | Int($1) })
            }
            XCTAssertEqual(slices, threads, "\(width) \(room)")
            helper.budget.releaseWorking(owner: owner)
        }
    }

    func testFilmsOfManyThreadsPlayWhole() {
        let data = [Self.wide, Self.turning, Self.turning, Self.wide, Self.damaged], helper = crowded(data), films = data.map { helper.film($0) }, lock = NSLock()
        let threads = DispatchGroup(), deadline = Date(timeIntervalSinceNow: 20)
        var shown = data.map { _ in [Picture]() }
        for index in data.indices {
            DispatchQueue(label: "film \(index)").async(group: threads) {
                var pictures: [Picture] = []
                while Date() < deadline {
                    let (status, picture) = films[index].read()
                    if let picture { pictures.append(picture) } else if status != .busy { break } else { Thread.sleep(forTimeInterval: 0.001) }
                }
                films[index].stream.close()
                lock.withLock { shown[index] = pictures }
            }
        }
        threads.wait()
        for (index, data) in data.enumerated() { XCTAssertEqual(shown[index], alone(data).pictures, "film \(index)") }
        helper.close()
    }

    func testAFilmThatWaitsAtAnyPictureHoldsNothingAndGoesOnThere() {
        for data in [Self.wide, Self.untimed, Self.turning, Self.parts, Self.unmarked] {
            let helper = crowded([data, data]), budget = helper.budget, course = alone(data)
            for time in course.pictures.map({ $0.times[0] * 1000 / $0.times[2] }) {
                let films = [data, data].map { helper.film($0) }
                XCTAssertEqual(films[0].seek(time), .sought)
                var shown: [Picture] = []
                while let picture = films[0].read().picture { shown.append(picture) }
                while budget.reservedBytes < course.playing { guard films[1].read().picture != nil else { return XCTFail("both films wait") } }
                for _ in 0 ..< 3 { XCTAssertEqual(films[0].read().status, .busy) }
                XCTAssertEqual(budget.reservedBytes, course.playing)
                films[1].stream.close()
                XCTAssertEqual(budget.reservedBytes, 0)
                XCTAssertEqual(shown + films[0].rest().pictures, alone(data, from: time).pictures)
                films[0].stream.close()
            }
        }
    }

    func testAFilmWaitsBeforeItDecodesTheWayToItsPicture() {
        let helper = crowded([Self.long, Self.long]), films = [Self.long, Self.long].map { helper.film($0) }, course = alone(Self.long, from: 380)
        XCTAssertEqual(films[0].seek(380), .sought)
        XCTAssertEqual(films[0].read().status, .busy)
        films[1].stream.close()
        let (pictures, status) = films[0].rest()
        XCTAssertEqual(pictures, course.pictures)
        XCTAssertEqual(status, .ended)
        helper.close()
    }

    func testAFilmGoesALongWayToItsPictureInSteps() {
        let helper = crowded([Self.far, Self.far]), budget = helper.budget, films = [Self.far, Self.far].map { helper.film($0) }, pictures = alone(Self.far).pictures
        XCTAssertEqual(pictures.count, 24)
        XCTAssertEqual(films[0].rest().pictures, Array(pictures.prefix(20)))
        let others = budget.reservedBytes
        for _ in 0 ..< 2 {
            XCTAssertTrue(films[0].next().reply.needsRoom)
            XCTAssertEqual(budget.reservedBytes, others)
        }
        films[1].stream.close()
        XCTAssertEqual(budget.reservedBytes, 0)
        let step = films[0].next().reply
        XCTAssertEqual(step.status, .busy)
        XCTAssertFalse(step.needsRoom, "the film has its memory")
        XCTAssertGreaterThan(budget.reservedBytes, 0)
        XCTAssertEqual(films[0].rest().pictures, Array(pictures.dropFirst(20)))
        helper.close()
    }

    func testAFilmSeeksOrClosesWhileItWaits() {
        let data = [Self.wide, Self.wide], helper = crowded(data), course = alone(Self.wide), films = data.map { helper.film($0) }
        XCTAssertEqual(films[0].read().status, .busy)
        XCTAssertEqual(films[1].read().picture, course.pictures[0])
        XCTAssertEqual(films[0].seek(170), .sought)
        XCTAssertEqual(films[0].read().status, .busy)
        films[1].stream.close()
        XCTAssertEqual(films[0].rest().pictures, alone(Self.wide, from: 170).pictures)
        films[0].stream.close()
        let others = data.map { helper.film($0) }
        XCTAssertEqual(others[0].read().status, .busy)
        others[0].stream.close()
        XCTAssertEqual(helper.budget.reservedBytes, course.opened)
        XCTAssertEqual(others[1].rest().pictures, course.pictures)
        helper.close()
    }

    func testAFilmThatCannotBeFoundAgainKeepsItsDecoderWhileItWaits() {
        for (data, shown, count, place) in [(Self.early, 0, 14, 200), (Self.pieces, 0, 6, 400), (Self.stream, 2, 8, 400)] as [(Data, Int, Int, Int64)] {
            let course = alone(data), other = UUID(), helper = Helper(course.playing), budget = helper.budget, film = helper.film(data)
            XCTAssertTrue(budget.reserveWorking(owner: other, bytes: 1))
            let start = film.rest()
            XCTAssertEqual(start.status, .busy)
            XCTAssertEqual([start.pictures.count, course.pictures.count], [shown, count])
            XCTAssertEqual(budget.reservedBytes, course.opened + 1)
            budget.releaseWorking(owner: other)
            let rest = film.rest()
            XCTAssertEqual(start.pictures + rest.pictures, course.pictures)
            XCTAssertEqual(rest.status, .ended)
            XCTAssertEqual(film.seek(place), .sought)
            XCTAssertEqual(film.rest().pictures, course.pictures.filter { ($0.times[0] + $0.times[1]) * 1000 / $0.times[2] > place })
            helper.close()
        }
    }

    func testAFilmThatWaitsAfterASeekStillPassesTheDamageBeforeItsPicture() {
        let course = alone(Self.late, from: 600), other = UUID(), helper = Helper(course.playing), budget = helper.budget, film = helper.film(Self.late)
        XCTAssertEqual(course.pictures.map { $0.times[0] }, [600, 700, 800])
        XCTAssertEqual(course.status, .ended)
        XCTAssertTrue(budget.reserveWorking(owner: other, bytes: 1))
        XCTAssertEqual(film.seek(600), .sought)
        XCTAssertEqual(film.read().status, .busy)
        XCTAssertEqual(budget.reservedBytes, 1)
        budget.releaseWorking(owner: other)
        let rest = film.rest()
        XCTAssertEqual(rest.pictures, course.pictures)
        XCTAssertEqual(rest.status, .ended)
        helper.close()
    }

    func testAWaitingFilmShowsItsBeginningAgainAfterASeek() {
        for data in [Self.turning, Self.parts] {
            let course = alone(data), other = UUID(), helper = Helper(course.playing), budget = helper.budget, film = helper.film(data)
            XCTAssertTrue(budget.reserveWorking(owner: other, bytes: 1))
            let start = film.rest()
            XCTAssertGreaterThan(start.pictures.count, 0)
            XCTAssertEqual(start.pictures, Array(course.pictures.prefix(start.pictures.count)))
            XCTAssertEqual(start.status, .busy)
            XCTAssertEqual(budget.reservedBytes, 1)
            XCTAssertEqual(film.seek(0), .sought)
            XCTAssertEqual(film.rest().pictures, start.pictures)
            budget.releaseWorking(owner: other)
            XCTAssertEqual(film.rest().pictures, Array(course.pictures.dropFirst(start.pictures.count)))
            helper.close()
        }
    }

    func testAFilmAtItsEndLetsTheNextOnePlay() {
        let helper = crowded([Self.wide, Self.wide]), films = [Self.wide, Self.wide].map { helper.film($0) }, pictures = alone(Self.wide).pictures
        XCTAssertEqual(films[0].read().status, .busy)
        XCTAssertEqual(films[1].rest().pictures, pictures)
        XCTAssertEqual(films[0].read().picture, pictures[0])
        XCTAssertEqual(films[1].read().status, .ended)
        XCTAssertEqual(films[1].seek(0), .sought)
        XCTAssertEqual(films[1].read().status, .busy)
        XCTAssertEqual(films[0].rest().pictures, Array(pictures.dropFirst()))
        XCTAssertEqual(films[1].rest().pictures, pictures)
        helper.close()
    }

    func testAFilmThatPlaysAgainKnowsTheOrderOfItsPictures() {
        let helper = Helper(), film = helper.film(Self.learned)
        XCTAssertEqual(film.rest().status, .ended)
        XCTAssertEqual(helper.budget.reservedBytes, 0)
        XCTAssertEqual(film.seek(0), .sought)
        XCTAssertEqual(film.rest().pictures.count, 24)
        helper.close()
    }

    func testAnyOrderOfActionsShowsEveryPictureOnce() {
        let kinds = [Self.wide, Self.turning, Self.damaged, Self.parts], budget = crowded([Self.wide, Self.turning, Self.wide]).budget
        var state: UInt64 = 20_261_225, courses: [Int: Course] = [:], waits = 0, shown = 0
        func random(_ count: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % count
        }
        func course(_ kind: Int, _ time: Int?) -> Course {
            let key = kind * 1000 + (time ?? 999)
            let known = courses[key] ?? alone(kinds[kind], from: time.map { Int64($0) })
            courses[key] = known
            return known
        }
        for _ in 0 ..< 12 {
            var films: [Playing] = [], chosen: [Int] = []
            func close(_ index: Int) {
                films.remove(at: index).film.stream.close()
                chosen.remove(at: index)
            }
            for _ in 0 ..< 200 {
                let action = random(20), index = films.isEmpty ? 0 : random(films.count)
                if films.isEmpty || (action < 5 && films.count < 6) {
                    let kind = random(kinds.count), film = Film(kinds[kind], budget)
                    guard film.open() == .opened else { film.stream.close(); continue }
                    films.append((film, course(kind, nil).pictures[...], course(kind, nil).status))
                    chosen.append(kind)
                } else if action == 5 {
                    let still = Film(kinds[random(kinds.count)], budget, .picture(320, 240))
                    XCTAssertTrue([MediaDecodeReply.Status.busy, .picture].contains(still.open()))
                    still.stream.close()
                } else if action == 6 {
                    close(index)
                } else if action == 7 {
                    let time = random(9) * (chosen[index] == 2 ? 10 : 25), course = course(chosen[index], time)
                    XCTAssertEqual(films[index].film.seek(Int64(time)), .sought)
                    (films[index].expected, films[index].status) = (course.pictures[...], course.status)
                } else {
                    let (status, picture) = films[index].film.read()
                    if let picture {
                        XCTAssertEqual(picture, films[index].expected.popFirst())
                        shown += 1
                    } else if status == .busy { waits += 1 } else {
                        XCTAssertEqual(status, films[index].status)
                        XCTAssertEqual(films[index].expected.count, 0)
                        if status != .ended { close(index) }
                    }
                }
            }
            playInTurn(films)
            XCTAssertEqual(budget.reservedBytes, 0)
        }
        XCTAssertGreaterThan(waits, 100)
        XCTAssertGreaterThan(shown, 500)
    }
}
#endif
