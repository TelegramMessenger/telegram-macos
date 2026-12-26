import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeServer
@testable import MediaDecodeXPC

private final class WatchedBackend: IsolatedBackend {
    private let backend = ProcessIsolatedBackend(directory: MediaDecodeHelperTestCase.programs)
    private let lock = NSLock()
    private var started: [HelperProcesses.ID] = []
    var helpers: [HelperProcesses.ID] { lock.withLock { started } }

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let before = Set(HelperProcesses.running(helper.name))
        var isStarted = false
        return try backend.launch(helper) { [self] event in
            if !isStarted {
                isStarted = true
                let new = Set(HelperProcesses.running(helper.name)).subtracting(before)
                XCTAssertEqual(new.count, 1)
                if new.count == 1 { lock.withLock { started += new } }
            }
            events(event)
        }
    }
}

final class MediaDecodeProcessTests: MediaDecodeHelperTestCase {
    static let film = Data(base64Encoded: MediaDecodeSessionTests.losslessVP9)!
    static let movie = Data(base64Encoded: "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")!
    static let transparent = Data(base64Encoded: "GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAAJVEU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHGTbuMU6uEElTDZ1OsggEXTbuMU6uEHFO7a1OsggI/7AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmoCrXsYMPQkBNgIRMYXZmV0GETGF2ZkSJiEBZAAAAAAAAFlSua8yuAQAAAAAAAEPXgQFzxYgAAAAAAAAAAZyBACK1nIN1bmSIgQCGhVZfVlA5g4EBI+ODhAX14QDglLCBELqBEJqBAlPAgQFVsIRVuYEBElTDZ9Rzc9FjwItjxYgAAAAAAAAAAWfInEWjh0VOQ09ERVJEh49MYXZjIGxpYnZweC12cDlnyKFFo4hEVVJBVElPTkSHkzAwOjAwOjAwLjEwMDAwMDAwMAAfQ7Z1QMnngQCgQMOh54EAAACCSYNCAADwAPYAOCQcGAAAACAAAB8j////13zbAKm7/84///mul1N6//OP//5rpdTev/zj//+a6XU3r/849dr6wGGpS+1ldAcZy////7IjTqtH3AN7S3////GCycsD+1WSwAB1odem1e6BAaXQgkmDQgAA8AD2ADgkHBgAAAAgAAAe/////ZLP+tB1f//9mB//90LvRwsf/+zA//+6F3o4WP//Zgf//dC70cLH//swNHgBbG2hfDr9W9+8AAAcU7trkbuPs4EAt4r3gQHxggFw8IED")!
    static let tenBit = Data(base64Encoded: "GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAAIKEU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHGTbuMU6uEElTDZ1OsggETTbuMU6uEHFO7a1OsggH07AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmoCrXsYMPQkBNgIRMYXZmV0GETGF2ZkSJiEBZAAAAAAAAFlSua8iuAQAAAAAAAD/XgQFzxYgAAAAAAAAAAZyBACK1nIN1bmSIgQCGhVZfVlA5g4EBI+ODhAX14QDgkLCBELqBEJqBAlWwhFW5gQESVMNn1HNz0WPAi2PFiAAAAAAAAAABZ8icRaOHRU5DT0RFUkSHj0xhdmMgbGlidnB4LXZwOWfIoUWjiERVUkFUSU9ORIeTMDA6MDA6MDAuMTAwMDAwMDAwAB9DtnVAgueBAKP9gQAAgJJJg0IAAHgAewAcEg4MAAAAEAAAHyP////tv6tUfOTdX+vv//+zj//9/k3+juB3///Zx//+/yb/R3A7///s4///f5N/o7gd///2cf7CUp79gFL/RUhTfiS/5Rby98SX////3aIYeDj5YG7sn////1zmVtXYfjoCEAAcU7trkbuPs4EAt4r3gQHxggFs8IED")!
    static let twoSizes = Data(base64Encoded: "GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAAJVEU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHGTbuMU6uEElTDZ1OsggEQTbuMU6uEHFO7a1OsggIc7AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmoCrXsYMPQkBNgIRMYXZmV0GETGF2ZkSJiECCwAAAAAAAFlSua8WuAQAAAAAAADzXgQFzxYgAAAAAAAAAAZyBACK1nIN1bmSIgQCGhVZfVlA5g4EBI+ODhAX14QDgjbCBELqBEFWwhFW5gQESVMNntXNzsmPAi2PFiAAAAAAAAAABZ8ihRaOIRFVSQVRJT05Eh5MwMDowMDowMC42MDAwMDAwMDAAH0O2dUDM54EAo66BAACAgkmDQgAA8AD2ADgkHBgAAAAgAAAQv///4ZdwBj////wfMcP///6eQAAAo5KBAGQAhgBAkpwAQAAAAgAAQkCjr4EAyICCSYNCAAHwAXYAOCQcGAAAACAAABDf//+z8gAABAf//zaA1f///96LYAAAo5KBASwAhgBAkpwAQAAAAgAAQ0CjqoEBkICCSYNCAADwAPYAOCQcGAAAACAAAB79mASn////YYwcP///+iKAAKOSgQH0AIYAQJKcAEAAAAIAAEJAHFO7a7S7j7OBALeK94EB8YIBSvCBA7uPs4HIt4r3gQHxggFK8IFHu5CzggGQt4r3gQHxggFK8IGM")!

    private func check(_ frame: MediaDecodeVideoFrame?, _ index: Int, line: UInt = #line) {
        let reference = MediaDecodeSessionTests.pictures[index]
        XCTAssertEqual(frame?.pts, MediaTime(value: reference.pts, timescale: 1000), line: line)
        XCTAssertEqual(frame?.duration, MediaTime(value: 100, timescale: 1000), line: line)
        XCTAssertEqual(frame?.pixels.native?.format, .videoRange, line: line)
        XCTAssertEqual(frame?.pixels.native?.bytes, reference.luma + reference.chroma, line: line)
    }

    static func movie(_ matrix: [Double], corner: Int32 = 1 << 30, pixels: [Int32]) -> Data {
        var data = movie
        func write(_ values: [Int32], _ offset: Int, after name: String) {
            let start = data.range(of: Data(name.utf8))!.upperBound + offset
            data.replaceSubrange(start ..< start + values.count * 4, with: values.flatMap { value in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } })
        }
        let values = matrix.map { Int32($0 * 65536) }
        let width: Int32 = pixels[0] * 16 * 65536 / pixels[1], height: Int32 = 8 * 65536
        write([values[0], values[1], 0, values[2], values[3], 0, 0, 0, corner, width, height], 40, after: "tkhd")
        write(pixels, 0, after: "pasp")
        return data
    }

    private func facts(_ movie: Data, timing: Bool, in service: IsolatedService) throws -> MediaDecodeReply {
        let probe = MediaDecodePortableCommand.probe(stream: 1, size: Int64(movie.count), timing ? .timing(fragment: false) : .metadata(fileExtension: ""))
        var reply = try XCTUnwrap(MediaDecodeFrames(IsolatedMessage(service.submitAndWait(probe.kind.id, payload: probe.data, timeout: 10)))).reply
        while reply.status == .waiting, let need = reply.need {
            let supply = MediaDecodeCommand.supply(stream: 1, offset: need.offset, bytes: movie.dropFirst(Int(need.offset)).prefix(need.count))
            reply = try XCTUnwrap(MediaDecodeFrames(IsolatedMessage(service.submitAndWait(supply.kind.id, payload: supply.data, timeout: 10)))).reply
        }
        return reply
    }

    func testBothHelpersAnswerTheClientOfTheApp() throws {
        let client = client()
        XCTAssertTrue(try value { client.prewarm(completion: $0) })
    }

    func testAFilmPlaysToItsEndAndAfterASeek() throws {
        let stream = try open(Self.film, in: client())
        XCTAssertEqual([stream.info.width, stream.info.height], [16, 16])
        XCTAssertEqual(stream.info.frameRate, 10)
        for index in 0 ..< 10 { check(try picture(stream), index) }
        XCTAssertNil(try picture(stream))
        XCTAssertTrue(try value { stream.seek(toSeconds: 0.7, preferredTimescale: 1000, completion: $0) })
        check(try picture(stream), 7)
        stream.close()
    }

    func testAFilmGoesOnWhereItStoppedAfterItsHelperIsKilled() throws {
        let backend = WatchedBackend(), service = Platform.headless(isolatedHelpers: backend).isolatedService(.mediaDecode)
        let stream = try open(Self.film, in: MediaDecodeClient { service })
        for index in 0 ..< 10 {
            if index == 3 || index == 6 {
                let helpers = backend.helpers
                XCTAssertEqual(helpers.count, index / 3)
                XCTAssertTrue(HelperProcesses.end(try XCTUnwrap(helpers.last)))
            }
            check(try picture(stream), index)
        }
        XCTAssertEqual(Set(backend.helpers).count, 3)
        stream.close()
    }

    func testAFilmWaitsWhileTheAppHoldsAllItsPictures() throws {
        let stream = try open(Self.film, in: client())
        var held: [MediaDecodeVideoFrame?] = []
        for index in 0 ..< MediaDecodeCommand.maximumReleasedFrames {
            if index == 10 { XCTAssertTrue(try value { stream.seek(to: .zero, completion: $0) }) }
            held.append(try picture(stream))
        }
        XCTAssertThrowsError(try picture(stream)) { XCTAssertEqual($0 as? MediaDecodeError, .busy) }
        check(held.last ?? nil, 5)
        held.removeAll()
        Thread.sleep(forTimeInterval: 0.5)
        check(try picture(stream), 6)
        stream.close()
    }

    func testTransparentAndTenBitPicturesKeepTheirValues() throws {
        let client = client()
        func plane(_ step: Int = 1, _ value: (Int, Int) -> Int) -> [UInt8] { (0 ..< 16 / step).flatMap { y in (0 ..< 16 / step).map { UInt8(value($0, y)) } } }
        func chroma(_ value: (Int, Int) -> (Int, Int)) -> [UInt8] {
            (0 ..< 8).flatMap { y in (0 ..< 8).flatMap { x -> [UInt8] in
                let pair = value(x, y)
                return [UInt8(pair.0), UInt8(pair.1)]
            } }
        }
        let transparent = try XCTUnwrap(try picture(open(Self.transparent, in: client))?.pixels.native)
        XCTAssertEqual(transparent.format, .videoRangeAlpha)
        XCTAssertEqual(transparent.bytes, plane { 16 + $0 * 8 + $1 } + chroma { (90 + $0, 160 - $1) } + plane { $0 * 16 + $1 })
        let tenBit = try XCTUnwrap(try picture(open(Self.tenBit, in: client))?.pixels.native)
        XCTAssertEqual(tenBit.format, .videoRange)
        XCTAssertEqual(tenBit.bytes, plane { (64 + $0 * 32 + $1 * 3 + 2) / 4 } + chroma { ((360 + $0 + 2) / 4, (640 - $1 + 2) / 4) })
    }

    func testAFilmMayChangeItsSizeOnTheWay() throws {
        let stream = try open(Self.twoSizes, in: client())
        for (width, height, luma, blue, red) in [(16, 16, 50, 100, 150), (32, 24, 90, 140, 60), (16, 16, 130, 70, 180)] as [(Int, Int, UInt8, UInt8, UInt8)] {
            for _ in 0 ..< 2 {
                let pixels = try XCTUnwrap(try picture(stream)?.pixels.native)
                XCTAssertEqual([pixels.width, pixels.height], [width, height])
                XCTAssertEqual(pixels.bytes, [UInt8](repeating: luma, count: width * height) + (0 ..< width * height / 4).flatMap { _ in [blue, red] })
            }
        }
        XCTAssertNil(try picture(stream))
        stream.close()
    }

    func testWideColorPlaysAndGivesAFirstFrame() throws {
        let client = client()
        for film in WideChromaFilm.all {
            let format: MediaPlaneBuffer.Format = film.alpha ? .videoRangeAlpha : film.fullRange ? .fullRange : .videoRange
            func compare(_ bytes: [UInt8]?, _ expected: [UInt8]?, _ tolerance: Int, _ what: String) {
                guard let bytes, let expected, bytes.count == expected.count else { return XCTFail("\(film.name): \(what)") }
                XCTAssertLessThanOrEqual(zip(bytes, expected).map { abs(Int($0) - Int($1)) }.max() ?? .max, tolerance, "\(film.name): \(what)")
            }
            let expected = (0 ..< WideChromaFilm.frames).map { film.planes($0, tenBit: film.tenBit).map { UInt8(film.tenBit ? ($0 + 2) / 4 : $0) } }
            let stream = try open(film.data, in: client)
            for index in 0 ..< WideChromaFilm.frames {
                let pixels = try picture(stream)?.pixels.native
                XCTAssertEqual(pixels?.format, format, film.name)
                compare(pixels?.bytes, expected[index], film.tolerance, "frame \(index)")
            }
            XCTAssertNil(try picture(stream), film.name)
            stream.close()
            let still = try XCTUnwrap(MediaPlaneBuffer(format: format, width: film.width, height: WideChromaFilm.height, bytes: expected[0]))
            let first = try firstFrame(film.data, film.width, WideChromaFilm.height, in: client)
            compare(first.image.pixels.map { Array($0.premultipliedRGBA) }, still.image?.pixels.map { Array($0.premultipliedRGBA) }, film.tolerance * 4, "first frame")
        }
        XCTAssertThrowsError(try picture(open(WideChromaFilm.rgb, in: client))) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
    }

    private func stream(_ data: Data, _ budget: MediaDecodeSurfaceBudget) -> (MediaDecodeHelperStream, (MediaDecodeAnswer) -> MediaDecodeAnswer) {
        let stream = MediaDecodeHelperStream(size: Int64(data.count), kind: .playback(audio: false), budget: budget)
        return (stream, { first in
            var answer = first
            while let need = answer.reply.need { answer = stream.supply(offset: need.offset, bytes: Data(data.dropFirst(Int(need.offset)).prefix(need.count))) }
            return answer
        })
    }

    func testAFilmWaitsForMemoryOnlyIfItCanFit() throws {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 5 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes), other = UUID()
        XCTAssertTrue(budget.reserveWorking(owner: other, bytes: 1 << 20))
        let (turning, finish) = stream(WideChromaFilm.turning, budget)
        XCTAssertEqual(finish(turning.open(ignoreEditList: false)).reply.status, .opened)
        XCTAssertTrue(budget.resizeWorking(owner: other, bytes: 2200 << 10))
        for index in 0 ..< 4 {
            if index == 2 {
                for _ in 0 ..< 2 { XCTAssertEqual(finish(turning.read()).reply.status, .busy) }
                budget.releaseWorking(owner: other)
            }
            XCTAssertEqual(finish(turning.read()).surface?.bytes, WideChromaFilm.all[0].planes(index % 2, tenBit: false).map { UInt8($0) })
        }
        turning.close()
        for (film, status) in [(WideChromaFilm.large, .frame), (WideChromaFilm.huge, .rejected)] as [(Data, MediaDecodeReply.Status)] {
            let (large, finishLarge) = stream(film, MediaDecodeSurfaceBudget(maximumBytes: 432 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes))
            XCTAssertEqual(finishLarge(large.open(ignoreEditList: false)).reply.status, .opened)
            XCTAssertEqual(finishLarge(large.read()).reply.status, status)
            large.close()
        }
    }

    func testASecondFilmWaitsAtOpenWhileTheFirstPlays() throws {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 8 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
        let (first, finishFirst) = stream(WideChromaFilm.odd, budget), (second, finishSecond) = stream(WideChromaFilm.odd, budget), (later, finishLater) = stream(WideChromaFilm.odd, budget)
        XCTAssertEqual(finishFirst(first.open(ignoreEditList: false)).reply.status, .opened)
        XCTAssertEqual(finishSecond(second.open(ignoreEditList: false)).reply.status, .busy)
        second.close()
        for status in [.frame, .ended] as [MediaDecodeReply.Status] { XCTAssertEqual(finishFirst(first.read()).reply.status, status) }
        first.close()
        XCTAssertEqual(finishLater(later.open(ignoreEditList: false)).reply.status, .opened)
        XCTAssertEqual(finishLater(later.read()).reply.status, .frame)
        later.close()
    }

    func testFilmsOfOneHelperTakeTurnsInItsMemory() throws {
        let backend = WatchedBackend(), service = Platform.headless(isolatedHelpers: backend).isolatedService(.mediaDecode), client = MediaDecodeClient { service }
        func rest(_ stream: MediaDecodeStream) throws -> [MediaDecodeVideoFrame] {
            var frames: [MediaDecodeVideoFrame] = []
            while let frame = try picture(stream) { frames.append(frame) }
            return frames
        }
        func check(_ shown: [MediaDecodeVideoFrame], _ expected: [MediaDecodeVideoFrame], line: UInt = #line) {
            XCTAssertEqual(shown.map(\.pts), expected.map(\.pts), line: line)
            XCTAssertTrue(shown.map { $0.pixels.native?.bytes } == expected.map { $0.pixels.native?.bytes }, line: line)
        }
        let single = try open(WideChromaFilm.full, in: client), course = try rest(single)
        XCTAssertEqual(course.count, 6)
        single.close()
        for _ in 0 ..< 2 {
            let films = try (0 ..< 3).map { _ in try open(WideChromaFilm.full, in: client) }, first = films.map { try? picture($0) }
            XCTAssertEqual(first.filter { $0 == nil }.count, 1)
            let waiting = try films[XCTUnwrap(first.firstIndex { $0 == nil })]
            func checkWaits(line: UInt = #line) { XCTAssertThrowsError(try picture(waiting), line: line) { XCTAssertEqual($0 as? MediaDecodeError, .busy, line: line) } }
            checkWaits()
            XCTAssertTrue(try value { waiting.seek(toSeconds: 0.05, preferredTimescale: 1000, completion: $0) })
            checkWaits()
            for (film, frame) in zip(films, first) { if let frame { check([frame] + (try rest(film)), course) } }
            check(try rest(waiting), Array(course.suffix(3)))
            for film in films { film.close() }
        }
        #if os(Linux)
        let status = try String(contentsOfFile: "/proc/\(XCTUnwrap(backend.helpers.first))/status", encoding: .utf8)
        let peak = try XCTUnwrap(status.components(separatedBy: "VmHWM:").last?.split(whereSeparator: \.isWhitespace).first.flatMap { Int($0) })
        XCTAssertLessThan(peak, 432 << 10)
        #endif
    }

    func testAnHLGFilmLooksLikeOnTheMacScreenInPlaybackAndFirstFrame() throws {
        let client = client(), film = try XCTUnwrap(Data(base64Encoded: "AAAAHGZ0eXBpc29tAAACAGlzb21pc28ybXA0MQAAAAhmcmVlAAABgW1kYXQAAAFkKAGvBbgYLrDRGgD/0v/pX+jfz78u/Lvy78u/L/y/8v/L/y/8v/L/y//wiDMXrRWlYVH///Jr/kwfkafHc8SzxLPEs8SzxN/E38TfxN/E38TfxN/E33hP//kTtf//yo5IgY1yqqqqqsKCgoKCgoJw5/+x7oAf+t/9a/1b+nfn359+ffn35/+f/n/5/+f/n/5/+fslVRERkKnEj///W7+tTasFTOjqo6qOqjqo7zO8zvM7zO8zvM7zO8WU/tYr//+l/0ks96Tr9L9L9L9L+l+l+l+l+l+l+l9Tv81+///lyfLVspikPQlUJVCVQlUJzic4nOJzic4nOJziYy1WCN7NkAAKS/i33L4oXJa1rWta11rWta1rWta1rVDss7P//5tnzXxMnhXDITITITITKCKCKCKCKCKCKCJHjjbAAERIVjoRempUj6KuUt5ZS3ydMAAA50N4Sri6CK74aXV8iLmho3CgGsAAAAANAgHQCX4QxgtwLJ1ShAAAA1xtb292AAAAbG12aGQAAAAAAAAAAAAAAAAAAAPoAAAAyAABAAABAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAACq3RyYWsAAABcdGtoZAAAAAMAAAAAAAAAAAAAAAEAAAAAAAAAyAAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAIAAAACAAAAAAACRlZHRzAAAAHGVsc3QAAAAAAAAAAQAAAMgAAAAAAAEAAAAAAiNtZGlhAAAAIG1kaGQAAAAAAAAAAAAAAAAAACgAAAAIAFXEAAAAAAAtaGRscgAAAAAAAAAAdmlkZQAAAAAAAAAAAAAAAFZpZGVvSGFuZGxlcgAAAAHObWluZgAAABR2bWhkAAAAAQAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAABjnN0YmwAAAEOc3RzZAAAAAAAAAABAAAA/mh2YzEAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAIAAgAEgAAABIAAAAAAAAAAEMTGF2YyBsaWJ4MjY1AAAAAAAAAAAAAAAAAAAAAAAAAAAY//8AAAB3aHZjQwECIAAAAJAAAAAAAP/wAPz9+voAAA8DoAABABhAAQwB//8CIAAAAwCQAAADAAADAP+VmAmhAAEAK0IBAQIgAAADAJAAAAMAAAMA/6BCCE2WVmuTK5qEiQSCAAADAAIAAAMAFBCiAAEABkQBwXGpEgAAAApmaWVsAQAAAAATY29scm5jbHgACQASAAkAAAAAFGJ0cnQAAAAAAAA66AAAAAAAAAAYc3R0cwAAAAAAAAABAAAAAgAABAAAAAAUc3RzcwAAAAAAAAABAAAAAQAAABxzdHNjAAAAAAAAAAEAAAABAAAAAgAAAAEAAAAcc3RzegAAAAAAAAAAAAAAAgAAAWgAAAARAAAAFHN0Y28AAAAAAAAAAQAAACwAAAA9dWR0YQAAADVtZXRhAAAAAAAAACFoZGxyAAAAAAAAAABtZGlyYXBwbAAAAAAAAAAAAAAAAAhpbHN0"))
        func check(_ pixels: [UInt8]?, blueFirst: Bool, _ name: String) throws {
            let pixels = try XCTUnwrap(pixels)
            XCTAssertEqual(pixels.count, 4096)
            for (corner, color) in [(0, [173, 173, 173]), (16, [161, 0, 15]), (512, [0, 140, 19]), (528, [183, 113, 94])] {
                for index in 0 ..< 256 {
                    let start = (corner + index / 16 * 32 + index % 16) * 4, pixel = pixels[start ..< start + 3].map { Int($0) }
                    for (value, expected) in zip(blueFirst ? pixel.reversed() : pixel, color) { XCTAssertEqual(value, expected, accuracy: 16, "\(name), corner \(corner), \(pixel)") }
                }
            }
        }
        let stream = try open(film, in: client)
        for index in 0 ..< 2 { try check(picture(stream)?.pixels.native?.bgra(), blueFirst: true, "frame \(index)") }
        stream.close()
        try check(firstFrame(film, 32, 32, in: client).image.pixels.map { Array($0.premultipliedRGBA) }, blueFirst: false, "first frame")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try film.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        guard case let .next(edited)? = MediaDecodeEditingSource(client: client).openPictures(of: url)?.read() else { return XCTFail("no picture to edit") }
        try check(edited.frame.pixels(), blueFirst: false, "in the editor")
    }

    func testSoundKeepsEverySample() throws {
        let (wave, samples) = MediaDecodeSessionTests.pcm(), stream = try open(wave, audio: true, in: client())
        XCTAssertEqual([stream.info.sampleRate, stream.info.channels], [44100, 2])
        var data = Data()
        while case let .audio(frame)? = try value({ stream.read(completion: $0) }).get(), data.count < samples.count {
            XCTAssertEqual(frame.pts, MediaTime(value: Int64(data.count / 4), timescale: 44100))
            data += frame.data
        }
        XCTAssertEqual(data, samples)
        stream.close()
    }

    func testTwoFilmsAndASoundAreOpenInOneHelper() throws {
        let client = client(), (wave, samples) = MediaDecodeSessionTests.pcm()
        let films = try (0 ..< 2).map { _ in try open(Self.film, in: client) }, sound = try open(wave, audio: true, in: client)
        for index in 0 ..< 10 { try films.forEach { check(try picture($0), index) } }
        guard case let .audio(frame)? = try value({ sound.read(completion: $0) }).get() else { return XCTFail("no sound") }
        XCTAssertEqual(frame.data, samples.prefix(frame.data.count))
        (films + [sound]).forEach { $0.close() }
    }

    func testManyStreamsPlayAtOnce() throws {
        let client = client(), (wave, samples) = MediaDecodeSessionTests.pcm()
        DispatchQueue.concurrentPerform(iterations: 16) { stream in
            do {
                if stream % 4 == 3 {
                    let stream = try open(wave, audio: true, in: client)
                    var data = Data()
                    while case let .audio(frame)? = try value({ stream.read(completion: $0) }).get() { data += frame.data }
                    XCTAssertEqual(data, samples)
                } else {
                    let stream = try open(Self.film, in: client)
                    for index in 0 ..< 10 { check(try picture(stream), index) }
                }
            } catch { XCTFail("\(stream): \(error)") }
        }
    }

    func testTheFirstFrameIsTurnedAndScaledIntoTheAskedSize() throws {
        let client = client()
        let turned = try firstFrame(Self.movie, 32, 32, in: client)
        XCTAssertEqual([turned.image.width, turned.image.height], [8, 32])
        XCTAssertEqual(turned.image.pixels?.premultipliedRGBA, Data([200, 16].flatMap { luma in (0 ..< 128).flatMap { _ in [luma, luma, luma, 255] } }))
        let short = try firstFrame(Self.film, 8, 12, in: client) { $0.count <= 4 ? $0.prefix(2) : $0 }
        let reference = MediaDecodeSessionTests.pictures[0]
        let luma = (0 ..< 64).map { index -> UInt8 in
            let from = index / 8 * 32 + index % 8 * 2
            return UInt8(([0, 1, 16, 17].reduce(0) { $0 + Int(reference.luma[from + $1]) } + 2) / 4)
        }
        let expected = try XCTUnwrap(MediaPlaneBuffer(format: .videoRange, width: 8, height: 8, bytes: luma + reference.chroma.prefix(32)))
        XCTAssertEqual(short.sourceSize, CGSize(width: 16, height: 16))
        XCTAssertEqual(short.image.pixels?.premultipliedRGBA, expected.image?.pixels?.premultipliedRGBA)
    }

    func testDamagedFilesAreRefusedAndTheNextOneOpens() throws {
        let client = client()
        for data in [Self.film.prefix(40), Data(Self.film.reversed()), Self.movie.prefix(1000)] {
            XCTAssertThrowsError(try open(data, in: client)) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
            XCTAssertThrowsError(try firstFrame(data, 32, 32, in: client)) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        }
        XCTAssertThrowsError(try open(Self.film, in: client) { _ in Data() }) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        check(try picture(open(Self.film, in: client)), 0)
    }

    func testClosingWhileTheHelperWaitsForInputFreesItsStream() throws {
        let core = MediaDecodeHelperCore(maximum: 1, reservedForAudio: 0), freed = expectation(description: "freed")
        let service = HeadlessIsolatedHelpers.service(.mediaDecode) { request, isCancelled in
            defer { if request.operation == MediaDecodeCommand.Kind.close.id { freed.fulfill() } }
            return core.answer(request, isCancelled: isCancelled)
        }
        freed.assertForOverFulfill = false
        let client = MediaDecodeClient { service }, cancellation = MediaDecodeOpenCancellation(), asked = expectation(description: "asked for input"), closed = expectation(description: "closed")
        let silent = ClipInput(Self.film) { _ in
            asked.fulfill()
            return nil
        }
        client.openCancellableLocalInput(silent, size: Int64(Self.film.count), identity: "silent", audio: false, cancellation: cancellation) { result in
            if case .failure(.closed) = result { closed.fulfill() }
        }
        wait(for: [asked], timeout: 10)
        XCTAssertThrowsError(try open(Self.film, in: client)) { XCTAssertEqual($0 as? MediaDecodeError, .busy) }
        cancellation.cancel()
        wait(for: [closed, freed], timeout: 10)
        check(try picture(open(Self.film, in: client)), 0)
    }

    func testABadSupplyEndsOnlyItsOwnStream() throws {
        let core = MediaDecodeHelperCore(maximum: 2, reservedForAudio: 0), service = HeadlessIsolatedHelpers.service(.mediaDecode, work: core.answer)
        func send(_ command: MediaDecodeCommand) throws -> MediaDecodeReply {
            try XCTUnwrap(MediaDecodeFrames(IsolatedMessage(service.submitAndWait(command.kind.id, payload: command.data, timeout: 10)))).reply
        }
        func open(_ stream: Int64) throws -> MediaDecodeReply { try send(.open(stream: stream, size: Int64(Self.film.count), audio: false, hardware: false, ignoreEditList: false)) }
        var other = try open(2)
        for bytes in [Self.film, nil] {
            XCTAssertEqual(try open(1).status, .waiting)
            XCTAssertEqual(try open(3).status, .busy)
            XCTAssertEqual(try send(.supply(stream: 1, offset: bytes == nil ? 0 : 1, bytes: bytes)).status, .rejected)
            XCTAssertEqual(try send(.read(stream: 1, released: [])).status, .unknownStream)
        }
        XCTAssertEqual(try send(.release(stream: 1, frames: [1])).status, .done)
        XCTAssertEqual(try send(.close(stream: 1)).status, .done)
        while other.status == .waiting, let need = other.need {
            other = try send(.supply(stream: 2, offset: need.offset, bytes: Self.film.dropFirst(Int(need.offset)).prefix(need.count)))
        }
        XCTAssertEqual(other.status, .opened)
    }

    private func appClient(_ helper: IsolatedHelper = .mediaDecode) -> MediaDecodeClient {
        let process = Self.service(helper)
        return MediaDecodeClient(service: { process })
    }

    private func file(_ data: Data, ext: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try data.write(to: url)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url.path
    }

    private func probe<T>(_ start: (@escaping (Result<T, MediaDecodeError>) -> Void) -> Void) throws -> T {
        try value(start).get()
    }

    func testAppProbesBothTracksThroughBothServices() throws {
        let path = try file(Self.movie, ext: "mp4")
        for helper in [IsolatedHelper.mediaDecode, .mediaDecodeStandby] {
            let client = appClient(helper)
            let metadata = try probe { client.metadata(path: path, completion: $0) }
            XCTAssertEqual(metadata, MediaDecodeMetadata(duration: 6, audioDuration: 1, hasVideo: true, title: "Motion résumé", performer: "Видео", hasAudio: true, size: (8, 32)))
            let timing = try probe { client.timing(path: path, completion: $0) }
            XCTAssertEqual(timing.audio?.duration, 1)
            XCTAssertEqual(timing.video?.start, 5)
            XCTAssertEqual(timing.video?.duration, 1)
            XCTAssertEqual(timing.videoCodecName, "h264")
        }
    }

    func testAppProbesAudioBeyondFirstReadAndFallsBackFromFragmentTiming() throws {
        func little(_ size: Int) -> Data {
            Data([0, 8, 16, 24].map { UInt8(truncatingIfNeeded: size >> $0) })
        }
        let (pcm, samples) = MediaDecodeSessionTests.pcm()
        var wave = pcm
        let padding = Data(count: 128 * 1024)
        wave.insert(contentsOf: Data("JUNK".utf8) + little(padding.count) + padding, at: 12)
        wave.replaceSubrange(4 ..< 8, with: little(wave.count - 8))
        let path = try file(wave, ext: "wav")
        let client = appClient()
        let duration = Double(samples.count) / (44100 * 4)
        let timing = try probe { client.timing(path: path, fragment: true, completion: $0) }
        XCTAssertEqual(try XCTUnwrap(timing.audio).duration, duration, accuracy: 0.000001)
        XCTAssertNil(timing.video)
        let metadata = try probe { client.metadata(path: path, completion: $0) }
        XCTAssertEqual(metadata.audioDuration, duration, accuracy: 0.000001)
        XCTAssertFalse(metadata.hasVideo)
    }

    func testAppReadsDecodeTimeFromAudioFragment() throws {
        func words(_ values: Int...) -> Data {
            Data(values.flatMap { value in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } })
        }
        func box(_ name: String, _ bytes: Data) -> Data {
            words(8 + bytes.count) + Data(name.utf8) + bytes
        }
        let tkhd = box("tkhd", words(0, 0, 0, 1))
        let mdhd = box("mdhd", words(0, 0, 0, 48000))
        let hdlr = box("hdlr", words(0, 0) + Data("soun".utf8))
        let audio = box("trak", tkhd + box("mdia", mdhd + hdlr))
        let stsd = box("stsd", words(0, 1, 8) + Data("avc1".utf8))
        let videoHeader = box("hdlr", words(0, 0) + Data("vide".utf8))
        let videoMedia = box("mdia", mdhd + videoHeader + box("minf", box("stbl", stsd)))
        let video = box("trak", box("tkhd", words(0, 0, 0, 2)) + videoMedia)
        let tfhd = box("tfhd", words(8, 1, 1024))
        let tfdt = box("tfdt", words(0, 96000))
        let moof = box("moof", box("traf", tfhd + tfdt + box("trun", words(0, 3))))
        let client = appClient()
        for tracks in [audio, audio + video] {
            let path = try file(box("moov", tracks) + moof, ext: "m4s")
            let timing = try probe { client.timing(path: path, fragment: true, completion: $0) }
            XCTAssertEqual(timing.audio?.start, 2)
            XCTAssertEqual(timing.audio?.duration, 0.064)
            XCTAssertNil(timing.video)
            XCTAssertNil(timing.videoCodecName)
        }
    }

    func testAppClosesProbeWhenHelperRequestsBytesPastEnd() throws {
        let closed = expectation(description: "closed probe")
        var stream: Int64?
        let process = HeadlessIsolatedHelpers.service(.mediaDecode, work: { request, _ in
            guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodePortableCommand(kind, request.payload) else {
                return .failure(.malformedInput)
            }
            switch command {
            case .session(.warmUp): break
            case let .probe(id, size, _):
                stream = id
                let need = MediaDecodeNeed(offset: size - 1, count: 2)
                return .success(MediaDecodeFrames.message(MediaDecodeReply(.waiting, need: need)).data)
            case let .session(.close(id)):
                XCTAssertEqual(id, stream)
                closed.fulfill()
            default: return .failure(.malformedInput)
            }
            return .success(MediaDecodeFrames.message(MediaDecodeReply(.done)).data)
        })
        let client = MediaDecodeClient(service: { process })
        let path = try file(Self.movie, ext: "mp4")
        XCTAssertThrowsError(try probe { client.timing(path: path, completion: $0) }) {
            XCTAssertEqual($0 as? MediaDecodeError, .invalidReply)
        }
        wait(for: [closed], timeout: MediaDecodeLimits.timeout)
    }

    func testAppRejectsTruncatedMediaAndLongExtensionsThenProbesAgain() throws {
        let client = appClient()
        let data = Self.movie
        let path = try file(data.prefix(40), ext: "mp4")
        let longExtension = try file(data, ext: String(repeating: "a", count: 17))
        for input in [path, longExtension] {
            XCTAssertThrowsError(try probe { client.metadata(path: input, completion: $0) }) {
                XCTAssertEqual($0 as? MediaDecodeError, .rejected)
            }
        }
        XCTAssertThrowsError(try probe { client.timing(path: path, completion: $0) }) {
            XCTAssertEqual($0 as? MediaDecodeError, .rejected)
        }
        try data.write(to: URL(fileURLWithPath: path))
        let metadata = try probe { client.metadata(path: path, completion: $0) }
        XCTAssertEqual(metadata.title, "Motion résumé")
        XCTAssertThrowsError(try probe { client.metadata(path: path + "\u{0}.mp3", completion: $0) }) {
            XCTAssertEqual($0 as? MediaDecodeError, .rejected)
        }
    }

    func testTimingAndMetadataAreReadInParts() throws {
        let service = Self.service()
        let metadata = try facts(Self.movie, timing: false, in: service), timing = try XCTUnwrap(MediaDecodeTiming(values: facts(Self.movie, timing: true, in: service).values))
        XCTAssertEqual(MediaDecodeMetadata(values: metadata.values, title: metadata.title, performer: metadata.performer),
                       MediaDecodeMetadata(duration: 6, audioDuration: 1, hasVideo: true, title: "Motion résumé", performer: "Видео", hasAudio: true, size: (8, 32)))
        XCTAssertEqual(metadata.values[3 ... 4].map(MediaDecodeWire.double), [8, 32])
        XCTAssertEqual(timing.audio?.duration, 1)
        XCTAssertEqual(timing.video?.start, 5)
        XCTAssertEqual(timing.video?.duration, 1)
        XCTAssertEqual(timing.videoCodecName, "h264")
    }

    func testMetadataGivesTheDisplayedSize() throws {
        let service = Self.service(), upright = [1.0, 0, 0, 1], quarter = [0.0, 1, -1, 0]
        func check(_ movie: Data, _ size: [Double], _ name: String) throws {
            let reply = try facts(movie, timing: false, in: service)
            XCTAssertNotNil(MediaDecodeMetadata(values: reply.values), name)
            XCTAssertEqual(reply.values.count == 9 ? reply.values[3 ... 4].map(MediaDecodeWire.double) : [], size, name)
        }
        for (name, matrix, turned) in [("0°", upright, false), ("90°", quarter, true), ("180°", [-1, 0, 0, -1], false), ("270°", [0, -1, 1, 0], true),
                                       ("mirrored", [-1, 0, 0, 1], false), ("mirrored and turned", [0, 1, 1, 0], true)] {
            for (pixels, width) in [([1, 1], 16.0), ([2, 1], 32), ([1, 2], 8), ([4, 3], 64.0 / 3)] as [([Int32], Double)] {
                try check(Self.movie(matrix, pixels: pixels), turned ? [8, width] : [width, 8], "\(name), pixels \(pixels)")
            }
        }
        try check(Self.movie([2, 0, 0, 1], pixels: [2, 1]), [64, 8], "stretched")
        try check(Self.movie([0, 2, -1, 0], pixels: [2, 1]), [8, 64], "stretched and turned")
        for (name, movie, width) in [("no inverse", Self.movie([1, 1, 1, 1], pixels: [2, 1]), 32.0), ("empty", Self.movie([0, 0, 0, 0], pixels: [2, 1]), 32),
                                     ("perspective", Self.movie(quarter, corner: 1, pixels: [2, 1]), 32), ("too large", Self.movie([4096, 0, 0, 4096], pixels: [2, 1]), 32),
                                     ("wide pixels", Self.movie(upright, pixels: [101, 1]), 16), ("narrow pixels", Self.movie(upright, pixels: [1, 17]), 16)] {
            try check(movie, [width, 8], name)
        }
    }
}
