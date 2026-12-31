#if !os(macOS)
import Foundation
import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeFileTests: XCTestCase {
    private final class Helper {
        typealias Answer = HeadlessIsolatedHelpers.Answer

        private let helpers = HeadlessIsolatedHelpers(), lock = NSLock()
        private var pieces: [Data] = [], probes: [MediaDecodePortableCommand] = []
        var onProbe: (() -> Void)?
        private(set) lazy var client: MediaDecodeClient = {
            var limits = IsolatedHelper.mediaDecode.limits
            (limits.relaunchDelay, limits.maximumRelaunchDelay) = (0.001, 0.001)
            let service = IsolatedTransport(helper: .mediaDecode, backend: helpers, limits: limits)
            return MediaDecodeClient { service }
        }()
        var received: [Data] { lock.withLock { pieces } }
        var probeCount: Int { lock.withLock { probes.count } }

        init(needs: [MediaDecodeNeed] = [], facts: [Int64] = [], crashes: Bool = false) {
            helpers.handle(IsolatedHelper.mediaDecode.name) { [unowned self] request, answer in
                guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodePortableCommand(kind, request.payload) else {
                    return answer(.failure(.malformedInput))
                }
                switch command {
                case .probe:
                    lock.withLock { probes.append(command) }
                    onProbe?()
                    if crashes { return answer(.blamedCrash) }
                case let .session(.supply(_, offset, bytes)):
                    let index = lock.withLock { pieces.count }
                    guard needs.indices.contains(index), needs[index].offset == offset else { return answer(.failure(.malformedInput)) }
                    lock.withLock { pieces.append(bytes ?? Data()) }
                default: return answer(.message(MediaDecodeFrames.message(MediaDecodeReply(.done))))
                }
                let count = lock.withLock { pieces.count }
                let reply = count < needs.count ? MediaDecodeReply(.waiting, need: needs[count]) : MediaDecodeReply(.facts, values: facts)
                answer(.message(MediaDecodeFrames.message(reply)))
            }
        }
    }

    private func file(_ data: Data, _ name: String = "Фильм 🎬.mp4") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func answer<Value>(_ start: (@escaping (Result<Value, MediaDecodeError>) -> Void) -> Void) -> Result<Value, MediaDecodeError>? {
        let answered = expectation(description: "answer")
        var answer: Result<Value, MediaDecodeError>?
        start { result in
            answer = result
            answered.fulfill()
        }
        wait(for: [answered], timeout: 20)
        return answer
    }

    private let timing = [1, MediaDecodeWire.word(0), MediaDecodeWire.word(2.5), 1, MediaDecodeWire.word(0.25), MediaDecodeWire.word(2), 2]
    private let metadata = [2.5, 2.5, 0, 640, 360, 30, 0].map(MediaDecodeWire.word) + [1, 1]

    func testTheHelperGetsThePiecesOfTheFileThatItAsksFor() throws {
        let bytes = Data((0 ..< 300_001).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
        let needs = [(0, 4096), (299_000, 1001), (131_072, 65_536), (300_000, 1)].map { MediaDecodeNeed(offset: Int64($0.0), count: $0.1) }
        let helper = Helper(needs: needs, facts: timing), path = try file(bytes).path
        let result = try XCTUnwrap(answer { helper.client.timing(path: path, completion: $0) }).get()
        XCTAssertEqual(result.audio?.duration, 2.5)
        XCTAssertEqual(result.video?.start, 0.25)
        XCTAssertEqual(result.videoCodecName, "h264")
        XCTAssertEqual(helper.received, needs.map { bytes[Int($0.offset) ..< Int($0.offset) + $0.count] })
    }

    func testMetadataIsAskedForAgainOnlyAfterTheFileChanged() throws {
        let helper = Helper(facts: metadata), url = try file(Data([1, 2, 3]))
        for _ in 0 ..< 3 {
            XCTAssertEqual(try answer { helper.client.metadata(path: url.path, completion: $0) }?.get(), MediaDecodeMetadata(duration: 2.5, audioDuration: 2.5, hasVideo: true, hasAudio: true, size: (640, 360)))
        }
        XCTAssertEqual(helper.probeCount, 1)
        try Data([1, 2, 3, 4]).write(to: url)
        XCTAssertNoThrow(try answer { helper.client.metadata(path: url.path, completion: $0) }?.get())
        XCTAssertEqual(helper.probeCount, 2)
    }

    func testAFileThatCrashedTheHelperIsKnownByItsContent() throws {
        let helper = Helper(crashes: true), bytes = Data(repeating: 7, count: 300_000)
        let first = try file(bytes), copy = try file(bytes, "copy.mp4")
        XCTAssertEqual(answer { helper.client.timing(path: first.path, completion: $0) }?.failure, .poisoned)
        XCTAssertEqual(answer { helper.client.timing(path: first.path, completion: $0) }?.failure, .poisoned)
        for _ in 0 ..< 200 where answer({ helper.client.timing(path: copy.path, completion: $0) })?.failure == .busy { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(answer { helper.client.timing(path: copy.path, completion: $0) }?.failure, .poisoned)
        XCTAssertEqual(helper.probeCount, 1)
    }

    func testMissingEmptyAndOtherItemsAreRejected() throws {
        let helper = Helper(facts: timing), empty = try file(Data())
        let paths = [empty.path, empty.deletingLastPathComponent().path, empty.path + ".missing", empty.path + "\0", ""]
        for path in paths { XCTAssertEqual(answer { helper.client.timing(path: path, completion: $0) }?.failure, .rejected, path) }
        XCTAssertEqual(helper.probeCount, 0)
    }

    func testAFailedReadIsNotAnAnswerAboutTheFile() throws {
        let helper = Helper(needs: [MediaDecodeNeed(offset: 0, count: 3)], facts: metadata), url = try file(Data([1, 2, 3]))
        helper.onProbe = { try? FileHandle(forWritingTo: url).truncate(atOffset: 0) }
        XCTAssertEqual(answer { helper.client.metadata(path: url.path, completion: $0) }?.failure, .interrupted)
        XCTAssertEqual(helper.received, [])
    }
}

private extension Result {
    var failure: Failure? { if case let .failure(error) = self { return error } else { return nil } }
}
#endif
