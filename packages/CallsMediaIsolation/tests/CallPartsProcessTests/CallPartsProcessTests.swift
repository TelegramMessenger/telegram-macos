import CallParts
@testable import CallPartsServer
import Foundation
import IsolatedProcess
#if os(Windows)
import IsolatedServiceChecks
#endif
import PlatformServices
import XCTest

final class CallPartsProcessTests: XCTestCase {
    private static let sound = Data(base64Encoded: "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")!
    private static let film = part(Data(base64Encoded: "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")!)
    #if os(Windows)
    private typealias ChildID = HelperProcesses.ID
    private static let programs = Result<URL, Error> {
        let name = IsolatedHelper.callParts.name
        return try IsolatedHelperFolder.make([name: name])
    }
    private var service: IsolatedService!

    override func setUpWithError() throws {
        try super.setUpWithError()
        service = Self.service(in: try Self.programs.get())
    }

    override func tearDownWithError() throws {
        service?.endIfIdle()
        service = nil
        try super.tearDownWithError()
    }

    override class func tearDown() {
        if case let .success(directory) = programs { IsolatedHelperFolder.remove(directory) }
        super.tearDown()
    }
    #else
    private typealias ChildID = Int32
    private let service = service(in: URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent())
    #endif

    private static func part(_ movie: Data) -> Data {
        Data([0x0d, 0x81, 0x2e, 0xa1, 3]) + Data("mp4".utf8) + Data([1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 3]) + Data("one".utf8) + Data([90, 0, 0, 0, 0, 0, 0, 0]) + movie
    }

    private static func service(in directory: URL) -> IsolatedService {
        Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: directory)).isolatedService(.callParts)
    }

    private func start(_ part: Data, isSound: Bool, service: IsolatedService? = nil) -> () -> CallPart? {
        let answered = expectation(description: "answered")
        var result: CallPart?
        CallPart.read(part, isSound: isSound, service: service ?? self.service) { part in
            result = part
            answered.fulfill()
        }
        return {
            self.wait(for: [answered], timeout: 20)
            return result
        }
    }

    private func read(_ part: Data, isSound: Bool) -> CallPart? { start(part, isSound: isSound)() }

    private func children() -> Set<ChildID> {
        #if os(Windows)
        return Set(HelperProcesses.running(IsolatedHelper.callParts.name))
        #else
        let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
        return Set(tasks.flatMap { ((try? String(contentsOfFile: "/proc/self/task/\($0)/children", encoding: .utf8)) ?? "").split(separator: " ").compactMap { Int32($0) } })
        #endif
    }

    private func startedHelper() throws -> ChildID {
        let before = children()
        XCTAssertNotNil(read(Self.film, isSound: false))
        let started = children().subtracting(before)
        XCTAssertEqual(started.count, 1)
        return try XCTUnwrap(started.first)
    }

    func testASoundPartCarriesEverySpeakerWithTheirOwnTone() throws {
        guard case let .sound(sound)? = read(Self.sound, isSound: true) else { return XCTFail("no sound") }
        XCTAssertEqual(sound.videoChannels, ["one": 1, "two": 3])
        XCTAssertEqual(sound.milliseconds, 406)
        XCTAssertEqual(sound.voices.map(\.source), [101, 102, 103])
        XCTAssertEqual(sound.voices.map(\.start), [0, 0, 9600])
        for (voice, tone) in zip(sound.voices, [440.0, 880, 1320]) {
            let samples = stride(from: 0, to: voice.samples.count, by: 2).map { Int16(bitPattern: UInt16(voice.samples[$0]) | UInt16(voice.samples[$0 + 1]) << 8) }
            let turns = zip(samples, samples.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
            XCTAssertEqual(Double(turns) * 24_000 / Double(samples.count), tone, accuracy: 40)
        }
    }

    func testAFilmPartGivesItsFrames() throws {
        guard case let .film(film)? = read(Self.film, isSound: false) else { return XCTFail("no film") }
        XCTAssertEqual(film.codec, .h264)
        XCTAssertEqual([film.width, film.height, Int(film.rotation)], [32, 24, 90])
        XCTAssertEqual(film.frames.map(\.microseconds).sorted(), (0 ..< 10).map { $0 * 100_000 })
        XCTAssertEqual(film.frames.map(\.isKey), (0 ..< 10).map { $0 % 5 == 0 })
        XCTAssertTrue(film.frames.allSatisfy { $0.bytes.starts(with: [0, 0, 0, 1]) })
    }

    func testAnHEVCFilmPartGivesItsFrames() throws {
        let movie = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../tools/tests/video-playback/fixtures/hevc.mp4").standardized
        guard case let .film(film)? = try read(Self.part(Data(contentsOf: movie)), isSound: false) else { return XCTFail("no film") }
        XCTAssertEqual(film.codec, .hevc)
        XCTAssertEqual(film.frames.first?.isKey, true)
        XCTAssertGreaterThan(film.frames.count, 10)
        XCTAssertTrue(film.frames.allSatisfy { $0.bytes.starts(with: [0, 0, 0, 1]) })
    }

    func testTheLockdownChangesNoAnswer() throws {
        for (operation, part) in [(IsolatedOperationID.callSound, Self.sound), (.callFilm, Self.film)] {
            XCTAssertEqual(try service.submitAndWait(operation, payload: part, timeout: 5), try CallPartsService.answer(operation, part).get())
        }
    }

    func testDamagedPartsLeaveTheHelperRunning() throws {
        let helper = try startedHelper()
        var random: UInt32 = 1
        for (part, isSound) in [(Self.sound, true), (Self.film, false)] {
            for length in stride(from: 1, to: part.count, by: part.count / 40) { _ = read(part.prefix(length), isSound: isSound) }
            for _ in 0 ..< 300 {
                var broken = part
                for _ in 0 ..< 8 {
                    random = random &* 1_664_525 &+ 1_013_904_223
                    broken[Int(random >> 8) % broken.count] = UInt8(truncatingIfNeeded: random)
                }
                _ = read(broken, isSound: isSound)
            }
            XCTAssertNotNil(read(part, isSound: isSound))
        }
        XCTAssertTrue(children().contains(helper))
    }

    func testPartsOverTheLimitsAreRefused() throws {
        let helper = try startedHelper()
        #if os(Linux)
        func peak() throws -> Int {
            let status = try String(contentsOfFile: "/proc/\(helper)/status", encoding: .utf8)
            return try XCTUnwrap(status.split(separator: "\n").first { $0.hasPrefix("VmHWM:") }?.split(separator: " ").dropLast().last.flatMap { Int($0) })
        }
        let before = try peak()
        #endif
        let size = try XCTUnwrap(Self.film.range(of: Data([0, 32, 0, 24, 0, 72, 0, 0]))).lowerBound
        func wide(_ high: UInt8, _ low: UInt8) -> Data { Self.film[..<size] + Data([high, low, high, low]) + Self.film[(size + 4)...] }
        XCTAssertNotNil(read(wide(16, 0), isSound: false))
        for part in [wide(16, 1), wide(255, 255)] {
            XCTAssertThrowsError(try service.submitAndWait(.callFilm, payload: part, timeout: 5)) { XCTAssertEqual($0 as? IsolatedServiceError, .rejected(.unsupportedInput)) }
        }
        #if os(Linux)
        XCTAssertLessThan(try peak() - before, 4096)
        #endif
        for (part, isSound, limit) in [(Self.sound, true, 4 << 20), (Self.film, false, 32 << 20)] {
            XCTAssertNotNil(read(part + Data(count: limit - part.count), isSound: isSound))
            XCTAssertNil(read(part + Data(count: limit - part.count + 1), isSound: isSound))
        }
        XCTAssertTrue(children().contains(helper))
    }

    func testTwoPartsAreReadAtOnceAndLostWithTheirHelper() throws {
        let helper = try startedHelper()
        for isLost in [false, true] {
            #if os(Windows)
            guard HelperProcesses.stop(helper) else {
                XCTFail("could not stop the real call parts helper")
                _ = HelperProcesses.end(helper)
                return
            }
            #else
            XCTAssertEqual(kill(helper, SIGSTOP), 0)
            #endif
            let sound = start(Self.sound, isSound: true), film = start(Self.film, isSound: false)
            #if os(Windows)
            guard isLost ? HelperProcesses.end(helper) : HelperProcesses.resume(helper) else {
                XCTFail("could not change the real call parts helper state")
                _ = HelperProcesses.end(helper)
                _ = sound()
                _ = film()
                return
            }
            #else
            XCTAssertEqual(kill(helper, isLost ? SIGKILL : SIGCONT), 0)
            #endif
            XCTAssertEqual([sound() == nil, film() == nil], [isLost, isLost])
        }
        XCTAssertNotNil(read(Self.sound, isSound: true))
        XCTAssertFalse(children().contains(helper))
    }

    func testAMissingProgramGivesNoPart() {
        let service = Self.service(in: FileManager.default.temporaryDirectory.appendingPathComponent("missing"))
        XCTAssertNil(start(Self.sound, isSound: true, service: service)())
    }
}
