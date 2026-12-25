import Foundation
import XCTest
@testable import PlatformServices

final class IsolatedMediaFilesTests: XCTestCase {
    private static let helper = "MediaPlaybackHelper"
    private let helpers = HeadlessIsolatedHelpers()
    private lazy var files = Platform.headless(isolatedHelpers: helpers).mediaFiles
    private var reply: (MediaFileRequest) -> HeadlessIsolatedHelpers.Answer = { _ in .crash }

    private func file(_ bytes: Data) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try bytes.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.path
    }

    private func answer(_ reply: @escaping (MediaFileRequest) -> HeadlessIsolatedHelpers.Answer) {
        self.reply = reply
        helpers.handle(Self.helper) { [weak self] request, answer in
            guard let self, let request = MediaFileRequest(request.payload) else { return answer(.crash) }
            answer(self.reply(request))
        }
    }

    private static func missing(_ offset: UInt64) -> Data {
        var writer = IsolatedWriter()
        writer.put(false)
        writer.put(offset)
        return writer.data
    }

    private static func found(_ write: (inout IsolatedWriter) -> Void) -> Data {
        var writer = IsolatedWriter()
        writer.put(true)
        write(&writer)
        return writer.data
    }

    private static func song(_ duration: Double = 61.5, _ title: String = "Утро", _ performer: String = "Alex Ray") -> Data {
        found {
            $0.put(duration)
            $0.put(title)
            $0.put(performer)
        }
    }

    private static func cover(_ bytes: Data) -> Data { found { $0.put(bytes) } }

    private static func video(_ duration: Double = 2.75, _ width: UInt32 = 1080, _ height: UInt32 = 1920, hasAudio: Bool = true) -> Data {
        found {
            $0.put(duration)
            $0.put(width)
            $0.put(height)
            $0.put(hasAudio)
        }
    }

    private static func frame(_ width: UInt32, _ height: UInt32, _ count: Int? = nil) -> Data {
        found {
            $0.put(width)
            $0.put(height)
            $0.put(Data(repeating: 255, count: count ?? Int(width * height * 4)))
        }
    }

    private var requests: [MediaFileRequest] { helpers.receivedPayloads(of: Self.helper).compactMap(MediaFileRequest.init) }

    func testTheHelperGetsOnlyThePartsItAsksForAndTheAppItsAnswer() throws {
        let bytes = Data((0 ..< 5 << 20 + 100).map { UInt8(truncatingIfNeeded: $0 * 31 ^ $0 >> 9) }), path = try file(bytes)
        let wanted: [UInt64] = [5 << 20, 1 << 20, 2 << 20 + 256 << 10]
        answer { request in
            let round = request.parts.count - 1
            guard round == wanted.count else { return .reply(Self.missing(wanted[round])) }
            return .reply(request.question == .audio ? Self.song() : Self.cover(Data([0xff, 0xd8])))
        }
        XCTAssertEqual(files.audio(path: path), PlatformAudioFile(duration: 61.5, title: "Утро", performer: "Alex Ray"))
        XCTAssertEqual(files.artwork(path: path), Data([0xff, 0xd8]))
        XCTAssertEqual(requests.map(\.question), [.audio, .audio, .audio, .audio, .artwork, .artwork, .artwork, .artwork])
        let last = try XCTUnwrap(requests.last)
        XCTAssertEqual(last.size, UInt64(bytes.count))
        XCTAssertEqual(last.parts.map(\.offset), [0] + wanted)
        XCTAssertEqual(last.parts.map(\.bytes.count), [1 << 20, 100, 1 << 20, 2 << 20])
        for part in last.parts { XCTAssertEqual(part.bytes, bytes[Int(part.offset)...].prefix(part.bytes.count)) }
        XCTAssertEqual(helpers.launchCount(of: Self.helper), 1)
    }

    func testTheRequestKeepsItsFormat() {
        let request = MediaFileRequest(.firstFrame, limit: (320, 200), size: 5, parts: [(0, Data([1, 2, 3, 4, 5]))]).encode()
        XCTAssertEqual(Array(request), [4, 0, 0, 1, 64, 0, 0, 0, 200, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 1, 2, 3, 4, 5])
    }

    func testAnswersOutsideTheLimitsAreRefused() throws {
        let path = try file(Data(count: 3 << 20)), long = String(repeating: "x", count: 1025)
        let refused = [
            Data(), Data([2]), Self.song() + [0], Self.song().dropLast(), Self.song(-1), Self.song(604_801), Self.song(.nan), Self.song(.infinity),
            Self.song(1, long, ""), Self.song(1, "", long), Self.song(1, "A", "B").dropLast() + [0xff],
            Self.missing(0), Self.missing(768 << 10), Self.missing(1 << 20 + 1), Self.missing(3 << 20), Self.missing(.max), Self.missing(1 << 20) + [0],
        ]
        let request = IsolatedMessage(MediaFileRequest(.audio, size: 3 << 20, parts: [(0, Data(count: 1 << 20))]).encode())
        for reply in refused {
            XCTAssertFalse(IsolatedOperation.mediaFiles.accepts(reply: IsolatedMessage(reply), to: request), "\(Array(reply.prefix(24)))")
            answer { _ in .unchecked(reply) }
            XCTAssertEqual(files.audio(path: path), PlatformAudioFile(), "\(Array(reply.prefix(24)))")
        }
        XCTAssertEqual(requests.count, refused.count)
        let limits = Self.song(604_800, String(long.dropLast()), String(long.dropLast()))
        answer { _ in .reply(limits) }
        XCTAssertEqual(files.audio(path: path).duration, 604_800)
        answer { _ in .unchecked(Self.song()) }
        XCTAssertNil(files.artwork(path: path))
    }

    func testAVideoGivesItsFactsAndASmallFirstFrame() throws {
        let path = try file(Data([1]))
        answer { .reply($0.question == .video ? Self.video() : Self.frame(180, 320)) }
        let video = try XCTUnwrap(files.video(path: path))
        XCTAssertEqual([video.duration, video.size.width, video.size.height], [2.75, 1080, 1920])
        XCTAssertTrue(video.hasAudio)
        let frame = try XCTUnwrap(files.firstFrame(path: path, maximumSize: CGSize(width: 320.5, height: 320)))
        XCTAssertEqual([frame.width, frame.height], [180, 320])
        XCTAssertEqual(frame.pixels?.premultipliedRGBA, Data(repeating: 255, count: 180 * 320 * 4))
        for size in [CGSize.zero, CGSize(width: -1, height: CGFloat.nan), CGSize(width: CGFloat.infinity, height: 2048), CGSize(width: 0.5, height: 2047.5)] { XCTAssertNotNil(files.firstFrame(path: path, maximumSize: size)) }
        XCTAssertEqual(requests.map(\.question), [.video, .firstFrame, .firstFrame, .firstFrame, .firstFrame, .firstFrame])
        XCTAssertEqual(requests.map { [$0.limit.width, $0.limit.height] }, [[1, 1], [320, 320], [2048, 2048], [2048, 2048], [2048, 2048], [2048, 2047]])
    }

    func testVideosAndFramesOutsideTheLimitsAreRefused() throws {
        let path = try file(Data([1]))
        for reply in [Self.video(-1), Self.video(604_801), Self.video(1, 0), Self.video(1, 4097), Self.video(1, 1, 0), Self.video(1, 1, 4097), Self.video() + [0], Self.video().dropLast(), Self.song()] {
            answer { _ in .unchecked(reply) }
            XCTAssertNil(files.video(path: path), "\(Array(reply.prefix(24)))")
        }
        for reply in [Self.frame(0, 10), Self.frame(10, 0), Self.frame(101, 1), Self.frame(1, 51), Self.frame(10, 10, 396), Self.frame(10, 10, 404), Self.frame(10, 10) + [0], Self.video()] {
            answer { _ in .unchecked(reply) }
            XCTAssertNil(files.firstFrame(path: path, maximumSize: CGSize(width: 100, height: 50)), "\(Array(reply.prefix(24)))")
        }
        answer { .reply($0.question == .video ? Self.video(604_800, 4096, 4096, hasAudio: false) : Self.frame(100, 50)) }
        let longest = try XCTUnwrap(files.video(path: path))
        XCTAssertEqual([longest.duration, longest.size.width, longest.size.height], [604_800, 4096, 4096])
        XCTAssertFalse(longest.hasAudio)
        XCTAssertNotNil(files.firstFrame(path: path, maximumSize: CGSize(width: 100, height: 50)))
    }

    func testABrokenHelperOnlyLosesItsOwnFile() throws {
        let path = try file(Data([1]))
        for failure in [HeadlessIsolatedHelpers.Answer.crash, .failure(.unsupportedInput), .bytes(Data(count: 64))] {
            answer { _ in failure }
            XCTAssertEqual(files.audio(path: path), PlatformAudioFile())
            XCTAssertNil(files.artwork(path: path))
            answer { _ in .reply(Self.song()) }
            XCTAssertEqual(files.audio(path: path).title, "Утро")
        }
    }

    func testAFileIsReadUpToALimit() throws {
        let path = try file(Data())
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        try handle.truncate(atOffset: 40 << 20)
        try handle.close()
        answer { request in .reply(Self.missing(request.parts.reduce(0) { $0 + UInt64($1.bytes.count) })) }
        XCTAssertEqual(files.audio(path: path), PlatformAudioFile())
        XCTAssertEqual(requests.last?.parts.map(\.bytes.count), [1, 1, 2, 4, 4, 4, 4, 4].map { $0 << 20 })
    }

    func testAllPartsShareOneTimeLimit() throws {
        let path = try file(Data(count: 9 << 20))
        helpers.handle(Self.helper) { request, answer in
            let sent = MediaFileRequest(request.payload)?.parts.reduce(0) { $0 + UInt64($1.bytes.count) } ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { answer(.reply(Self.missing(sent))) }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.mediaFiles), done = expectation(description: "answer")
        DispatchQueue(label: "song").async {
            XCTAssertEqual(IsolatedMediaFiles(service: service, timeLimit: 0.5).audio(path: path), PlatformAudioFile())
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(requests.count, 3)
    }

    func testOnlyRegularFilesReachTheHelper() throws {
        answer { _ in .reply(Self.song()) }
        let path = try file(Data([1])), empty = try file(Data()), link = path + ".link"
        for path in [path + ".gone", FileManager.default.temporaryDirectory.path, empty, ""] { XCTAssertEqual(files.audio(path: path), PlatformAudioFile(), path) }
        XCTAssertEqual(helpers.launchCount(of: Self.helper), 0)
        #if !os(Windows)
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: path)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: link) }
        XCTAssertEqual(files.audio(path: link).title, "Утро")
        #endif
    }

    func testMalformedRequestsAreRefused() {
        func accepts(_ body: Data) -> Bool { IsolatedOperation.mediaFiles.accepts(request: IsolatedMessage(body)) }
        func request(_ size: UInt64, _ parts: [MediaFileRequest.Part]) -> Data { MediaFileRequest(.audio, size: size, parts: parts).encode() }
        let block = Data(count: 256 << 10), whole = request(5, [(0, Data(count: 5))])
        XCTAssertTrue(accepts(whole))
        XCTAssertTrue(accepts(request(4 << 30, [(0, block), (1 << 20, block)])))
        XCTAssertTrue(accepts(request(1 << 30, Array(repeating: (0, block), count: 32))))
        XCTAssertFalse(accepts(request(1 << 30, Array(repeating: (0, block), count: 33))))
        for limit: MediaFileRequest.Limit in [(0, 1), (1, 0), (2049, 1), (1, 2049)] { XCTAssertFalse(accepts(MediaFileRequest(.firstFrame, limit: limit, size: 5, parts: [(0, Data(count: 5))]).encode()), "\(limit)") }
        XCTAssertTrue(accepts(MediaFileRequest(.firstFrame, limit: (2048, 2048), size: 5, parts: [(0, Data(count: 5))]).encode()))
        for body in [Data(), Data([0]) + whole.dropFirst(), Data([5]) + whole.dropFirst(), whole + [0], whole.dropLast(),
                     request(0, []), request(4 << 30 + 1, [(0, block)]), request(5, [(0, Data())]), request(5, [(0, Data(count: 4))]), request(5, [(0, Data(count: 6))]),
                     request(5, [(0, block)]), request(1 << 20, [(1, block.dropFirst())]), request(1 << 20, [(1 << 20, block)]), request(1 << 20, [(0, block + [0])])] {
            XCTAssertFalse(accepts(body), "\(Array(body.prefix(32)))")
        }
    }

    func testAPlatformWithoutTheHelperAnswersAtOnce() throws {
        let path = try file(Data([1])), start = ProcessInfo.processInfo.systemUptime
        for _ in 0 ..< 4 {
            XCTAssertEqual(files.audio(path: path), PlatformAudioFile())
            XCTAssertNil(files.artwork(path: path))
            XCTAssertNil(files.video(path: path))
            XCTAssertNil(files.firstFrame(path: path, maximumSize: .zero))
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
    }

    func testTheSameProgramWithOtherOperationsIsAnotherService() {
        let platform = Platform.headless(isolatedHelpers: helpers), player = IsolatedHelper(name: Self.helper, operations: [.echo])
        XCTAssertTrue(platform.isolatedService(player) === platform.isolatedService(player))
        XCTAssertTrue(platform.isolatedService(.mediaFiles) === platform.isolatedService(.mediaFiles))
        XCTAssertFalse(platform.isolatedService(player) === platform.isolatedService(.mediaFiles))
    }
}
