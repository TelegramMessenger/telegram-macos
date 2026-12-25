import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeServer
@testable import MediaDecodeXPC

private final class FilmInput: MediaDecodeInputSource {
    private let data: Data
    private let read: (Data) -> Data?

    init(_ data: Data, read: @escaping (Data) -> Data? = { $0 }) { (self.data, self.read) = (data, read) }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        let start = min(Int(offset), data.count)
        if let bytes = read(data.subdata(in: start ..< min(start + Int(count), data.count))) { reply(bytes) }
    }
}

final class MediaDecodeFilmTests: XCTestCase {
    #if os(Windows)
    private static let programs = try! IsolatedHelperFolder.make(Dictionary(uniqueKeysWithValues: [IsolatedHelper.mediaDecode, .mediaDecodeStandby].map { ($0.name, $0.name) }))

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif
    private static let files = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Playback/tests/media")
    private static let tone = try! Data(contentsOf: files.appendingPathComponent("tone.mp4"))

    private static func film(_ name: String) throws -> Data { try Data(contentsOf: files.appendingPathComponent(name)) }

    private static func service(_ helper: IsolatedHelper = .mediaDecode) -> IsolatedService {
        Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs)).isolatedService(helper)
    }

    private func client() -> MediaDecodeClient {
        let service = Self.service(), standby = Self.service(.mediaDecodeStandby)
        return MediaDecodeClient(standby: { standby }) { service }
    }

    private func value<Value>(_ start: (@escaping (Value) -> Void) -> Void) throws -> Value {
        let answered = DispatchSemaphore(value: 0)
        var result: Value?
        start { value in
            result = value
            answered.signal()
        }
        guard answered.wait(timeout: .now() + 20) == .success else { throw MediaDecodeError.unavailable }
        return try XCTUnwrap(result)
    }

    private func open(_ data: Data, ignoreEditList: Bool = false, in client: MediaDecodeClient, read: @escaping (Data) -> Data? = { $0 }) throws -> MediaDecodeStream {
        try value { client.open(input: FilmInput(data, read: read), size: Int64(data.count), identity: UUID().uuidString, audio: false, ignoreEditList: ignoreEditList, completion: $0) }.get()
    }

    private func picture(_ stream: MediaDecodeStream) throws -> MediaDecodeVideoFrame? {
        guard case let .video(frame)? = try value({ stream.read(completion: $0) }).get() else { return nil }
        return frame
    }

    private func firstFrame(_ data: Data, _ width: Int, _ height: Int, in client: MediaDecodeClient) throws -> MediaDecodeFirstFrame {
        let size = CGSize(width: width, height: height)
        return try value { client.firstFrame(input: FilmInput(data), size: Int64(data.count), identity: UUID().uuidString, maximumSize: size, completion: $0) }.get()
    }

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

    func testBothHelpersAnswerTheClientOfTheApp() throws {
        let client = client()
        XCTAssertTrue(try value { client.prewarm(completion: $0) })
    }

    func testEveryPictureIsTheOneTheStandardAsksFor() throws {
        let client = client()
        for (name, count, expected) in [("tone.mp4", 120, 0xf33f_04ef_dfc7_dcc5), ("weighted.mp4", 35, 0xc2f3_8989_fde7_6c57), ("direct-quarter.mp4", 13, 0xf8ef_fad3_fd99_b0dc),
                                        ("raw-blocks.mp4", 3, 0xd841_b7ac_caf7_e68c)] as [(String, Int, UInt64)] {
            let stream = try open(Self.film(name), ignoreEditList: true, in: client)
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

    func testAFilmGoesOnWhereItStoppedAfterItsHelperIsKilled() throws {
        let earlier = Set(HelperProcesses.running(IsolatedHelper.mediaDecode.name))
        func running() -> [HelperProcesses.ID] { HelperProcesses.running(IsolatedHelper.mediaDecode.name).filter { !earlier.contains($0) } }
        let service = Self.service(), stream = try open(Self.tone, in: MediaDecodeClient { service })
        var ended = Set<HelperProcesses.ID>()
        for index in 0 ..< 60 {
            if index == 20 || index == 40 {
                let helper = try XCTUnwrap(running().first { !ended.contains($0) })
                XCTAssertTrue(HelperProcesses.end(helper))
                ended.insert(helper)
            }
            let frame = try picture(stream)
            XCTAssertEqual(frame.map { ($0.pts.seconds * 30).rounded() }, Double(index))
        }
        XCTAssertEqual(ended.count, 2)
        stream.close()
    }

    func testAFilmWaitsWhileTheAppHoldsAllItsPictures() throws {
        let stream = try open(Self.tone, in: client())
        var held = try (0 ..< MediaDecodeCommand.maximumReleasedFrames).map { _ in try XCTUnwrap(picture(stream)) }
        XCTAssertThrowsError(try picture(stream)) { XCTAssertEqual($0 as? MediaDecodeError, .busy) }
        let next = held.count
        held.removeAll()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(try picture(stream).map { ($0.pts.seconds * 30).rounded() }, Double(next))
        stream.close()
    }

    func testManyFilmsPlayAtOnce() throws {
        let client = client()
        DispatchQueue.concurrentPerform(iterations: 8) { film in
            do {
                let stream = try open(film % 2 == 0 ? Self.tone : Self.film("weighted.mp4"), in: client)
                var count = 0
                while try picture(stream) != nil { count += 1 }
                XCTAssertEqual(count, film % 2 == 0 ? 120 : 35)
                stream.close()
            } catch { XCTFail("\(film): \(error)") }
        }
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

    func testWhatIsNoH264FilmIsRefusedAndTheNextOneOpens() throws {
        let client = client()
        let others = try ["tone.mp3", "sticker.webm", "ten-bit.mp4", "wide-chroma.mp4", "interlaced.mp4"].map(Self.film)
        for (index, data) in ([Self.tone.prefix(40), Data(Self.tone.reversed()), Self.tone.prefix(3000)] + others).enumerated() {
            XCTAssertThrowsError(try open(data, in: client), "\(index)") { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
            XCTAssertThrowsError(try firstFrame(data, 32, 32, in: client)) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        }
        XCTAssertThrowsError(try open(Self.tone, in: client) { _ in Data() }) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        XCTAssertNotNil(try picture(open(Self.tone, in: client)))
    }

    func testSoundAndFactsOfAFileAreRefusedForNow() throws {
        let client = client(), path = Self.files.appendingPathComponent("tone.mp4").path
        let sound: Result<MediaDecodeStream, MediaDecodeError> = try value { client.open(input: FilmInput(Self.tone), size: Int64(Self.tone.count), identity: "sound", audio: true, completion: $0) }
        XCTAssertThrowsError(try sound.get()) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        XCTAssertThrowsError(try value { client.timing(path: path, completion: $0) }.get()) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        XCTAssertThrowsError(try value { client.metadata(path: path, completion: $0) }.get()) { XCTAssertEqual($0 as? MediaDecodeError, .rejected) }
        XCTAssertNotNil(try picture(open(Self.tone, in: client)))
    }

    func testInputInSmallPartsGivesTheSamePictures() throws {
        let client = client(), whole = try open(Self.tone, in: client), parts = try open(Self.tone, in: client) { $0.prefix(40_000) }
        for _ in 0 ..< 5 { XCTAssertEqual(try picture(parts)?.pixels.native?.bytes, try picture(whole)?.pixels.native?.bytes) }
        [whole, parts].forEach { $0.close() }
    }

    private func stream(_ data: Data, _ budget: MediaDecodeSurfaceBudget) -> (PortableMediaStream, (MediaDecodeAnswer) -> MediaDecodeAnswer) {
        let stream = PortableMediaStream(size: Int64(data.count), kind: .playback(audio: false), budget: budget)
        return (stream, { first in
            var answer = first
            while let need = answer.reply.need { answer = stream.supply(offset: need.offset, bytes: Data(data.dropFirst(Int(need.offset)).prefix(need.count))) }
            return answer
        })
    }

    func testASecondFilmWaitsForTheMemoryOfTheFirst() throws {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 24 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
        let (first, finishFirst) = stream(Self.tone, budget), (second, finishSecond) = stream(Self.tone, budget), (later, finishLater) = stream(Self.tone, budget)
        XCTAssertEqual(finishFirst(first.open(ignoreEditList: false)).reply.status, .opened)
        XCTAssertEqual(finishSecond(second.open(ignoreEditList: false)).reply.status, .busy)
        second.close()
        XCTAssertEqual(finishFirst(first.read()).reply.status, .frame)
        first.close()
        XCTAssertEqual(finishLater(later.open(ignoreEditList: false)).reply.status, .opened)
        later.close()
    }

    func testClosingWhileTheHelperWaitsForInputFreesItsStream() throws {
        let core = PortableMediaDecodeService(maximum: 1, reservedForAudio: 0), freed = expectation(description: "freed")
        let service = HeadlessIsolatedHelpers.service(.mediaDecode) { request, isCancelled in
            defer { if request.operation == MediaDecodeCommand.Kind.close.id { freed.fulfill() } }
            return core.answer(request, isCancelled: isCancelled)
        }
        freed.assertForOverFulfill = false
        let client = MediaDecodeClient { service }, cancellation = MediaDecodeOpenCancellation(), asked = expectation(description: "asked for input"), closed = expectation(description: "closed")
        let silent = FilmInput(Self.tone) { _ in
            asked.fulfill()
            return nil
        }
        client.openCancellableLocalInput(silent, size: Int64(Self.tone.count), identity: "silent", audio: false, cancellation: cancellation) { result in
            if case .failure(.closed) = result { closed.fulfill() }
        }
        wait(for: [asked], timeout: 10)
        XCTAssertThrowsError(try open(Self.tone, in: client)) { XCTAssertEqual($0 as? MediaDecodeError, .busy) }
        cancellation.cancel()
        wait(for: [closed, freed], timeout: 10)
        XCTAssertNotNil(try picture(open(Self.tone, in: client)))
    }
}
