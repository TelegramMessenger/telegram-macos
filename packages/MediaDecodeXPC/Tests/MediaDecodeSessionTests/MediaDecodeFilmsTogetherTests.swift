#if !os(macOS)
import Foundation
import MediaDecodeValidation
import XCTest
@testable import MediaDecodeServer
@testable import MediaDecodeXPC

private struct Picture: Equatable, CustomStringConvertible {
    let times: [Int64]
    let bytes: [UInt8]
    var description: String { "\(times) \(bytes.count) bytes, sum \(bytes.reduce(0) { $0 + Int($1) })" }
}

private final class Film {
    let data: Data
    let stream: MediaDecodeHelperStream

    init(_ data: Data, _ budget: MediaDecodeSurfaceBudget, _ kind: MediaDecodeStreamKind = .playback(audio: false)) {
        self.data = data
        stream = MediaDecodeHelperStream(size: Int64(data.count), kind: kind, budget: budget)
    }

    private func finish(_ first: MediaDecodeAnswer) -> MediaDecodeAnswer {
        var answer = first
        while let need = answer.reply.need { answer = stream.supply(offset: need.offset, bytes: Data(data.dropFirst(Int(need.offset)).prefix(need.count))) }
        return answer
    }

    func open() -> MediaDecodeReply.Status { finish(stream.open(ignoreEditList: false)).reply.status }

    func seek(_ milliseconds: Int64) -> MediaDecodeReply.Status { finish(stream.seek(milliseconds, timescale: 1000)).reply.status }

    func read() -> (status: MediaDecodeReply.Status, picture: Picture?) {
        let answer = finish(stream.read())
        guard answer.reply.status == .frame, let surface = answer.surface else { return (answer.reply.status, nil) }
        stream.release([answer.reply.values[3]])
        return (.frame, Picture(times: Array(answer.reply.values[0 ..< 3]), bytes: surface.bytes))
    }

    func rest() -> (pictures: [Picture], status: MediaDecodeReply.Status) {
        var pictures: [Picture] = []
        while true {
            let (status, picture) = read()
            guard let picture else { return (pictures, status) }
            pictures.append(picture)
        }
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

    private static func budget(_ bytes: Int) -> MediaDecodeSurfaceBudget { MediaDecodeSurfaceBudget(maximumBytes: bytes, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes) }

    private func alone(_ data: Data, from milliseconds: Int64? = nil) -> Course {
        let budget = Self.budget(432 << 20), film = Film(data, budget)
        XCTAssertEqual(film.open(), .opened)
        let opened = budget.reservedBytes
        if let milliseconds { XCTAssertEqual(film.seek(milliseconds), .sought) }
        var course: Course = ([], .waiting, opened, opened)
        while course.status == .waiting || course.status == .frame {
            let (status, picture) = film.read()
            course.status = status
            course.playing = max(course.playing, budget.reservedBytes)
            if let picture { course.pictures.append(picture) }
        }
        film.stream.close()
        XCTAssertEqual(budget.reservedBytes, 0)
        return course
    }

    private func crowded(_ films: [Data]) -> MediaDecodeSurfaceBudget {
        let courses = films.map { alone($0) }
        return Self.budget(courses.reduce(-1) { $0 + $1.opened } + courses.map { $0.playing - $0.opened }.max()!)
    }

    private func opened(_ data: [Data], _ budget: MediaDecodeSurfaceBudget) -> [Film] {
        data.map { data in
            let film = Film(data, budget)
            XCTAssertEqual(film.open(), .opened)
            return film
        }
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
            let budget = crowded(data), films = opened(data, budget)
            playInTurn(zip(films, data).map { film, data in
                let course = alone(data)
                return (film, course.pictures[...], course.status)
            })
            XCTAssertEqual(budget.reservedBytes, 0)
        }
    }

    func testFilmsOfManyThreadsPlayWhole() {
        let data = [Self.wide, Self.turning, Self.turning, Self.wide, Self.damaged], budget = crowded(data), films = opened(data, budget), lock = NSLock()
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
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testAFilmThatWaitsAtAnyPictureHoldsNothingAndGoesOnThere() {
        for data in [Self.wide, Self.untimed, Self.turning, Self.parts, Self.unmarked] {
            let budget = crowded([data, data]), course = alone(data)
            for time in course.pictures.map({ $0.times[0] * 1000 / $0.times[2] }) {
                let films = opened([data, data], budget)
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
        let budget = crowded([Self.long, Self.long]), films = opened([Self.long, Self.long], budget), course = alone(Self.long, from: 380)
        XCTAssertEqual(films[0].seek(380), .sought)
        XCTAssertEqual(films[0].read().status, .busy)
        films[1].stream.close()
        let (pictures, status) = films[0].rest()
        XCTAssertEqual(pictures, course.pictures)
        XCTAssertEqual(status, .ended)
        films[0].stream.close()
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testAFilmGoesALongWayToItsPictureInSteps() {
        let budget = crowded([Self.far, Self.far]), films = opened([Self.far, Self.far], budget), pictures = alone(Self.far).pictures
        XCTAssertEqual(pictures.count, 24)
        XCTAssertEqual(films[0].rest().pictures, Array(pictures.prefix(20)))
        let others = budget.reservedBytes
        for _ in 0 ..< 2 {
            XCTAssertEqual(films[0].read().status, .busy)
            XCTAssertEqual(budget.reservedBytes, others)
        }
        films[1].stream.close()
        XCTAssertEqual(budget.reservedBytes, 0)
        XCTAssertEqual(films[0].read().status, .busy)
        XCTAssertGreaterThan(budget.reservedBytes, 0)
        XCTAssertEqual(films[0].rest().pictures, Array(pictures.dropFirst(20)))
        films[0].stream.close()
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testAFilmSeeksOrClosesWhileItWaits() {
        let data = [Self.wide, Self.wide], budget = crowded(data), course = alone(Self.wide), films = opened(data, budget)
        XCTAssertEqual(films[0].read().status, .busy)
        XCTAssertEqual(films[1].read().picture, course.pictures[0])
        XCTAssertEqual(films[0].seek(170), .sought)
        XCTAssertEqual(films[0].read().status, .busy)
        films[1].stream.close()
        XCTAssertEqual(films[0].rest().pictures, alone(Self.wide, from: 170).pictures)
        films[0].stream.close()
        let others = opened(data, budget)
        XCTAssertEqual(others[0].read().status, .busy)
        others[0].stream.close()
        XCTAssertEqual(budget.reservedBytes, course.opened)
        XCTAssertEqual(others[1].rest().pictures, course.pictures)
        others[1].stream.close()
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testAFilmThatCannotBeFoundAgainKeepsItsDecoderWhileItWaits() {
        for (data, shown, count, place) in [(Self.early, 0, 14, 200), (Self.pieces, 0, 6, 400), (Self.stream, 2, 8, 400)] as [(Data, Int, Int, Int64)] {
            let course = alone(data), other = UUID(), budget = Self.budget(course.playing), film = opened([data], budget)[0]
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
            film.stream.close()
            XCTAssertEqual(budget.reservedBytes, 0)
        }
    }

    func testAFilmThatWaitsAfterASeekStillPassesTheDamageBeforeItsPicture() {
        let course = alone(Self.late, from: 600), other = UUID(), budget = Self.budget(course.playing), film = opened([Self.late], budget)[0]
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
        film.stream.close()
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testAWaitingFilmShowsItsBeginningAgainAfterASeek() {
        for data in [Self.turning, Self.parts] {
            let course = alone(data), other = UUID(), budget = Self.budget(course.playing), film = opened([data], budget)[0]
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
            film.stream.close()
            XCTAssertEqual(budget.reservedBytes, 0)
        }
    }

    func testAFilmAtItsEndLetsTheNextOnePlay() {
        let budget = crowded([Self.wide, Self.wide]), films = opened([Self.wide, Self.wide], budget), pictures = alone(Self.wide).pictures
        XCTAssertEqual(films[0].read().status, .busy)
        XCTAssertEqual(films[1].rest().pictures, pictures)
        XCTAssertEqual(films[0].read().picture, pictures[0])
        XCTAssertEqual(films[1].read().status, .ended)
        XCTAssertEqual(films[1].seek(0), .sought)
        XCTAssertEqual(films[1].read().status, .busy)
        XCTAssertEqual(films[0].rest().pictures, Array(pictures.dropFirst()))
        XCTAssertEqual(films[1].rest().pictures, pictures)
        for film in films { film.stream.close() }
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testAFilmThatPlaysAgainKnowsTheOrderOfItsPictures() {
        let budget = Self.budget(432 << 20), film = Film(Self.learned, budget)
        XCTAssertEqual(film.open(), .opened)
        XCTAssertEqual(film.rest().status, .ended)
        XCTAssertEqual(budget.reservedBytes, 0)
        XCTAssertEqual(film.seek(0), .sought)
        XCTAssertEqual(film.rest().pictures.count, 24)
        film.stream.close()
    }

    func testAnyOrderOfActionsShowsEveryPictureOnce() {
        let kinds = [Self.wide, Self.turning, Self.damaged, Self.parts], budget = crowded([Self.wide, Self.turning, Self.wide])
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
