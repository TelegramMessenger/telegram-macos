import Foundation
import PlatformServices
import TelegramCore
import XCTest
@testable import MediaDecodeXPC
@testable import TelegramCallsCore
#if os(macOS)
@testable import MediaDecodeServer
#endif

final class BroadcastPartReaderTests: XCTestCase {
    private final class Helper {
        private let helpers = HeadlessIsolatedHelpers(), lock = NSLock()
        private var answers: [HeadlessIsolatedHelpers.Answer], asked = 0
        private(set) lazy var client: MediaDecodeClient = {
            var limits = IsolatedHelper.mediaDecode.limits
            (limits.relaunchDelay, limits.maximumRelaunchDelay) = (0.001, 0.001)
            let service = IsolatedTransport(helper: .mediaDecode, backend: helpers, limits: limits)
            return MediaDecodeClient { service }
        }()
        var count: Int { lock.withLock { asked } }

        init(_ answers: [HeadlessIsolatedHelpers.Answer]) {
            self.answers = answers
            helpers.handle(IsolatedHelper.mediaDecode.name) { [unowned self] request, answer in
                guard request.operation != MediaDecodeCommand.Kind.warmUp.id else { return answer(BroadcastPartReaderTests.answer(MediaDecodeReply(.done))) }
                answer(lock.withLock {
                    asked += 1
                    return self.answers.isEmpty ? .failure(.malformedInput) : self.answers.removeFirst()
                })
            }
        }
    }

    override class func setUp() {
        EngineTempBox.initializeShared(basePath: NSTemporaryDirectory() + UUID().uuidString, processType: "tests", launchSpecificId: 0)
    }

    private static func answer(_ reply: MediaDecodeReply) -> HeadlessIsolatedHelpers.Answer {
        #if os(macOS)
        return .message(IsolatedMessage(reply.data))
        #else
        return .message(MediaDecodeFrames.message(reply))
        #endif
    }

    private func timing(start: Double = 0, audio: Double) -> HeadlessIsolatedHelpers.Answer {
        Self.answer(MediaDecodeReply(.facts, values: [1, MediaDecodeWire.word(start), MediaDecodeWire.word(audio), 1, MediaDecodeWire.word(0), MediaDecodeWire.word(1), 2]))
    }

    private func part(_ film: Data) -> Data {
        func number(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func text(_ value: String) -> Data {
            let bytes = Data([UInt8(value.utf8.count)]) + Data(value.utf8)
            return bytes + Data(count: (4 - bytes.count % 4) % 4)
        }
        return number(0xa12e_810d) + text("mp4") + number(1) + number(1) + number(0) + text("unified") + number(0) + number(0) + film
    }

    private func read(_ parts: [Data], _ client: MediaDecodeClient) -> [BroadcastPartReader.Part?] {
        let reader = BroadcastPartReader(client: client), answered = expectation(description: "parts")
        answered.expectedFulfillmentCount = parts.count
        var result: [BroadcastPartReader.Part?] = []
        for part in parts {
            reader.read(part) {
                XCTAssertTrue(Thread.isMainThread)
                result.append($0)
                answered.fulfill()
            }
        }
        wait(for: [answered], timeout: 20)
        result.forEach { part in part.map { EngineTempBox.shared.dispose($0.file) } }
        return result
    }

    func testPartsComeBackInOrderWithTheLengthOfTheirSoundWithoutItsStart() {
        let helper = Helper([timing(audio: 1), timing(audio: 1.02), timing(start: 41, audio: 41.5), timing(start: 3, audio: 2)]), films = (1 ... 4).map { Data(repeating: $0, count: 5_000) }
        let parts = read(films.map(part), helper.client)
        XCTAssertEqual(parts.map { $0?.audioDuration }, [1, 1.02, 0.5, 0])
        XCTAssertEqual(parts.map { $0?.codecName }, ["h264", "h264", "h264", "h264"])
    }

    func testEmptyCutAndOversizedPartsNeverReachTheHelper() {
        let helper = Helper([]), whole = part(Data([1])), oversized = part(Data(count: BroadcastPartReader.maximumBytes))
        XCTAssertEqual(read([Data(), part(Data()), whole.prefix(9), whole.dropLast(), oversized], helper.client).filter { $0 != nil }.count, 0)
        XCTAssertEqual(helper.count, 0)
    }

    func testAHelperThatDiesOnAPartLosesOnlyThatPart() {
        let helper = Helper([timing(audio: 1), .blamedCrash, timing(audio: 1.5)]), films = (1 ... 3).map { Data(repeating: $0, count: 5_000) }
        XCTAssertEqual(read(films.map(part), helper.client).map { $0?.audioDuration }, [1, nil, 1.5])
        XCTAssertEqual(read([part(films[1])], helper.client).filter { $0 != nil }.count, 0)
        XCTAssertEqual(helper.count, 3)
    }

    func testAPartIsAskedOnceMoreWhenTheConnectionBreaks() {
        let helper = Helper([.crash, timing(audio: 1)]), broken = Helper(Array(repeating: .crash, count: 4)), film = part(Data(repeating: 1, count: 5_000))
        XCTAssertEqual(read([film], helper.client).map { $0?.audioDuration }, [1])
        XCTAssertEqual(read([film], broken.client).filter { $0 != nil }.count, 0)
        XCTAssertEqual([helper.count, broken.count], [2, 2])
    }

    func testAStoppedReaderForgetsThePartsThatWait() {
        let helper = Helper([timing(audio: 1), timing(audio: 1)]), reader = BroadcastPartReader(client: helper.client), first = expectation(description: "the running part")
        reader.read(part(Data(repeating: 1, count: 10))) { part in
            part.map { EngineTempBox.shared.dispose($0.file) }
            first.fulfill()
        }
        reader.read(part(Data(repeating: 2, count: 10))) { _ in XCTFail("a part was read after the stop") }
        reader.stop()
        wait(for: [first], timeout: 20)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(helper.count, 1)
    }

    #if os(macOS)
    func testRealPartsAreTimedAndCutOnesAreRefused() throws {
        let core = MediaDecodeHelperCore(), service = HeadlessIsolatedHelpers.service(.mediaDecode, messageWork: core.answer), client = MediaDecodeClient { service }
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures")
        let films = try ["h264", "hevc", "av1"].map { try Data(contentsOf: fixtures.appendingPathComponent("\($0).mp4")) }
        XCTAssertEqual(read(films.map(part), client).map { $0?.codecName }, ["h264", "hevc", "av1"])
        XCTAssertEqual(read([part(films[0].prefix(200)), part(Data(repeating: 7, count: 4_000))], client).filter { $0 != nil }.count, 0)
    }
    #endif
}
