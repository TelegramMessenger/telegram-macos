@testable import CallParts
@testable import CallPartsServer
import PartSamples
import PlatformServices
import XCTest

final class CallPartsTests: XCTestCase {
    private func made(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        XCTAssertEqual(part_samples_copy(&bytes, count), count)
        return Data(bytes)
    }

    private func sound(_ speakers: Int32 = 3, seconds: Int32 = 1, endpoints: String = "one two", mask: UInt32 = 5, map: [UInt8]? = nil) -> Data {
        made(map.map { part_samples_sound(speakers, seconds, endpoints, mask, $0, $0.count) } ?? part_samples_sound(speakers, seconds, endpoints, mask, nil, 0))
    }

    private func film(_ rotation: Int32 = 90) -> Data { made(part_samples_film(120, "one", rotation)) }

    private func read(_ part: Data, isSound: Bool) -> Data? { try? CallPartsService.answer(isSound ? .callSound : .callFilm, part).get() }

    func testASoundPartNamesItsVideosAndCarriesEverySpeaker() throws {
        let sound = try XCTUnwrap(read(self.sound(), isSound: true).flatMap { CallSound($0) })
        XCTAssertEqual(sound.milliseconds, 1000)
        XCTAssertEqual(sound.videoChannels, ["one": 1, "two": 3])
        XCTAssertEqual(sound.voices.map(\.source), [101, 102, 103])
        for voice in sound.voices {
            XCTAssertEqual([voice.start, voice.samples.count], [0, 96_000])
            let loudest = stride(from: 1, to: voice.samples.count, by: 2).map { abs(Int(Int8(bitPattern: voice.samples[$0]))) }.max()
            XCTAssertTrue((25 ... 40).contains(loudest ?? 0), "\(String(describing: loudest))")
        }
        let long = try XCTUnwrap(read(self.sound(1, seconds: 20), isSound: true).flatMap { CallSound($0) })
        XCTAssertEqual(long.voices.map(\.samples.count), [96_000])
    }

    func testMapsAndNamesOfASoundPartAreChecked() throws {
        func number(_ value: UInt32) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        let endless = try XCTUnwrap(read(sound(1, map: number(1) + number(0x4000_0000) + [UInt8](repeating: 1, count: 24)), isSound: true).flatMap { CallSound($0) })
        XCTAssertEqual([endless.milliseconds, endless.voices.count], [0, 0])
        let crowd = number(1) + number(4000) + (0 ..< 4000).flatMap { number($0 % 100) + number(0) + number($0 + 1) }
        XCTAssertLessThanOrEqual(read(sound(1, map: crowd), isSound: true).flatMap { CallSound($0) }?.voices.count ?? 0, 256)
        XCTAssertNil(read(sound(1, endpoints: String(repeating: "e", count: 300), mask: 1), isSound: true))
        XCTAssertEqual(read(sound(1, endpoints: "one two three", mask: 5), isSound: true).flatMap { CallSound($0) }?.videoChannels, [:])
    }

    func testAFilmPartGivesItsFramesInOrder() throws {
        let part = film()
        let header = try XCTUnwrap(CallPartHeader(part))
        XCTAssertEqual(header.container, "mp4")
        XCTAssertEqual(header.rotation, 90)
        let film = try XCTUnwrap(read(part, isSound: false).flatMap { CallFilm($0, rotation: header.rotation) })
        XCTAssertEqual(film.codec, .h264)
        XCTAssertEqual([film.width, film.height, film.frames.count], [320, 240, 10])
        XCTAssertEqual(film.frames.map(\.microseconds).sorted(), (0 ..< 10).map { $0 * 100_000 })
        XCTAssertTrue(film.frames[0].isKey)
        for frame in film.frames {
            let bytes = [UInt8](frame.bytes), codes = bytes.indices.dropLast(2).filter { bytes[$0 ... $0 + 2] == [0, 0, 1] }
            XCTAssertTrue(codes.first == 1 && codes.allSatisfy { bytes[$0 - 1] == 0 })
        }
    }

    func testDamagedPartsNeverGiveMoreThanTheContractAllows() {
        let good = [sound(1), film()]
        var random: UInt32 = 1
        for (index, part) in good.enumerated() {
            for length in stride(from: 0, to: part.count, by: max(1, part.count / 40)) { check(part.prefix(length), index == 0) }
            for _ in 0 ..< 300 {
                var broken = [UInt8](part)
                for _ in 0 ..< 8 {
                    random = random &* 1_664_525 &+ 1_013_904_223
                    broken[Int(random >> 8) % broken.count] = UInt8(truncatingIfNeeded: random)
                }
                check(Data(broken), index == 0)
            }
        }
        let header = film().prefix(40)
        for length in 0 ..< 28 { XCTAssertNil(CallPartHeader(header.prefix(length))) }
    }

    private func check(_ part: Data, _ isSound: Bool) {
        guard let answer = read(part, isSound: isSound) else { return }
        XCTAssertTrue(isSound ? CallSound(answer) != nil : CallFilm(answer) != nil, "\(answer.count) bytes don't follow the contract")
        XCTAssertNil(isSound ? CallSound(answer.dropLast()).map { _ in 0 } : CallFilm(answer.dropLast()).map { _ in 0 })
    }

    func testAPartIsLostWithItsHelperAndTheNextOneIsRead() {
        let backend = DyingBackend(), service = IsolatedTransport(helper: .callParts, backend: backend), part = sound()
        for isLost in [true, false, false] {
            let answered = expectation(description: "answered")
            CallPart.read(part, isSound: true, service: service) { read in
                XCTAssertEqual(read == nil, isLost)
                answered.fulfill()
            }
            wait(for: [answered], timeout: 5)
        }
        XCTAssertEqual(backend.launches, 2)
    }
}

private final class DyingBackend: IsolatedBackend {
    private final class Connection: IsolatedConnection {
        let send: (Data) -> Void
        init(_ send: @escaping (Data) -> Void) { self.send = send }
        func send(_ frame: Data) { send(frame) }
        func terminate() {}
    }

    private(set) var launches = 0

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        launches += 1
        let dies = launches == 1
        let host = IsolatedHelperHost(helper: helper, sendMessage: { events(.received($0.data)) }, exit: {}, channels: nil, messageWork: { request, _ in
            guard !dies else {
                events(.closed)
                return .failure(.internalError)
            }
            return CallPartsService.answer(request.operation, request.payload).map { IsolatedMessage($0) }
        })
        return Connection { host.receive($0) }
    }
}
