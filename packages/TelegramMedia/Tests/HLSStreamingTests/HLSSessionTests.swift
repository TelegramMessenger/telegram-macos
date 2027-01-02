import SwiftSignalKit
import TelegramCore
import TelegramRust
import XCTest
@testable import HLSStreaming

final class HLSSessionTests: MediaBoxTestCase {
    private var made: [HLSPartKey] = [], removed: [HLSPartKey] = [], ranges: [[Range<Int64>]] = []
    private var buffers: [HLSBuffer] = []

    private func video(_ height: Int32, size: Int64? = 3000) -> TelegramMediaFile {
        makeTestFile(id: Int64(height), mimeType: "video/mp4", size: size, attributes: [.Video(duration: 5, size: PixelDimensions(width: height * 16 / 9, height: height), flags: [], preloadSize: nil, coverTime: nil, videoCodec: "h264")])
    }

    private func playlist(_ height: Int32) -> TelegramMediaFile {
        makeTestFile(id: Int64(height) + 1, mimeType: "application/x-mpegurl", size: nil, attributes: [.FileName(fileName: "mtproto:\(height)")])
    }

    private func text(_ height: Int32, segments: [String] = ["2000@1000"]) -> Data {
        let segments = segments.map { "#EXTINF:5\n#EXT-X-BYTERANGE:\($0)\nmtproto:\(height)\n" }.joined()
        return Data("#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXT-X-MAP:URI=\"mtproto:\(height)\",BYTERANGE=\"900@0\"\n\(segments)#EXT-X-ENDLIST\n".utf8)
    }

    private func store(_ file: TelegramMediaFile, _ data: Data) {
        engine.resources.storeResourceData(id: EngineMediaResource.Id(file.resource.id), data: data, synchronous: true)
    }

    private func makeSession(_ videos: [TelegramMediaFile], quality: UniversalVideoContentVideoQuality = .auto) -> HLSSession? {
        let file = makeTestFile(alternatives: videos + videos.map { playlist(Int32($0.fileId.id)) })
        let session = HLSSession(engine: engine, userLocation: .other, file: .standalone(media: file), quality: quality)
        session?.onMake = { [unowned self] in
            made.append($0)
            ranges.append([$1, $2])
        }
        session?.onRemove = { [unowned self] in removed += $0 }
        session?.onShow = { [unowned self] in buffers.append($0) }
        session?.open()
        return session
    }

    private func open(_ heights: [Int32], quality: UniversalVideoContentVideoQuality = .auto) throws -> HLSSession {
        for height in heights { store(playlist(height), text(height)) }
        return try XCTUnwrap(makeSession(heights.map { video($0) }, quality: quality))
    }

    private func measured() throws -> String {
        let unknown = Double.nan.bitPattern
        let player = try XCTUnwrap(hlsAnswer(0, [0, 1, 480, 0, 480, 480, 1, 3000, unknown]).object)
        defer { _ = loom_bridge_free(player) }
        XCTAssertNotNil(hlsAnswer(player, [7, 0, unknown], Data("wifi".utf8)).bytes)
        let log = try String(decoding: XCTUnwrap(hlsAnswer(player, [17, 0]).bytes), as: UTF8.self)
        XCTAssertTrue(log.contains("network=wifi"))
        return String(log[try XCTUnwrap(log.range(of: "estimate=", options: .backwards)).upperBound...])
    }

    func testAPartIsMadeOnceItsBytesArrive() throws {
        let before = try measured()
        let session = try open([480])
        wait("the server is asked") { server.active == 1 }
        XCTAssertEqual(server.requests, [video(480).resource.id.stringRepresentation])
        server.send(Data(count: 1500))
        settle()
        XCTAssertEqual(made, [])
        server.send(Data(count: 1500), at: 1500)
        wait("the part is made") { !made.isEmpty }
        XCTAssertEqual(ranges, [[0 ..< 900, 1000 ..< 3000]])
        wait("the request ends") { server.active == 0 }
        XCTAssertNotEqual(try measured(), before)
        session.send(.made(made[0], audio: (0, 4.5), video: (0, 5)))
        XCTAssertEqual(buffers.last?.parts.map(\.key), [HLSPartKey(quality: 480, index: 0)])
        XCTAssertEqual(buffers.last?.parts.map(\.end), [5])
        XCTAssertEqual(buffers.last?.duration, 5)
        XCTAssertEqual(buffers.last?.status?.0.ranges.map { $0 }, [0 ..< 5000])
        settle()
        XCTAssertEqual(made.count, 1)
    }

    func testTheNextSegmentIsAskedForWhileTheOneBeforeItArrives() throws {
        store(playlist(480), text(480, segments: ["2000@1000", "1000000@3000", "2000@1003000"]))
        let session = try XCTUnwrap(makeSession([video(480, size: 1_005_000)]))
        wait("the first segment is asked for") { server.askedEnd == 3000 }
        server.send(Data(count: 3000))
        wait("the first part is made") { !made.isEmpty }
        session.send(.made(made[0], audio: nil, video: (0, 5)))
        wait("the second segment is asked for") { server.askedEnd == 1_003_000 }
        settle()
        XCTAssertEqual(server.askedEnd, 1_003_000)
        server.send(Data(count: 300_000), at: 3000)
        wait("the third segment is asked for") { server.askedEnd == 1_005_000 }
        XCTAssertEqual(made.count, 1)
    }

    func testAStoredVideoNeedsNoRequestAndMakesNothingInline() throws {
        store(video(480), Data(count: 3000))
        let session = try open([480])
        XCTAssertEqual(made, [])
        wait("the part is made") { !made.isEmpty }
        settle()
        XCTAssertEqual(server.requests, [])
        XCTAssertEqual(made.count, 1)
        withExtendedLifetime(session) {}
    }

    func testAnotherQualityDropsTheRequestAndThePart() throws {
        store(video(480), Data(count: 3000))
        let session = try open([480, 720], quality: .quality(480))
        wait("the part is made") { made.count == 1 }
        session.send(.made(made[0], audio: nil, video: (0, 5)))
        session.prefer(.quality(1080))
        XCTAssertEqual(session.preferred, .quality(480))
        XCTAssertEqual(removed, [])
        session.prefer(.quality(720))
        XCTAssertEqual(removed, made)
        wait("the other quality is asked for") { server.active == 1 }
        session.prefer(.quality(480))
        wait("the request is dropped") { server.active == 0 }
        server.send(Data(count: 3000))
        wait("the first quality is made again") { made.count == 2 }
        settle()
        XCTAssertEqual(made.map(\.quality), [480, 480])
    }

    func testAFailedFetchIsTriedAgainAfterASeek() throws {
        let session = try open([480])
        wait("the server is asked") { server.active == 1 }
        session.send(.seek(0))
        settle()
        XCTAssertEqual(server.requests.count, 1)
        server.fail()
        wait("the server is asked again") {
            session.send(.seek(0))
            return server.requests.count == 2
        }
        server.send(Data(count: 3000))
        wait("the part is made") { !made.isEmpty }
    }

    func testAFetchThatSomebodyElseBeganDoesNotMeasureTheNetwork() throws {
        let file = FileMediaReference.standalone(media: video(480))
        let preload = engine.resources.fetch(reference: file.resourceReference(file.media.resource), userLocation: .other, userContentType: .video, range: (0 ..< 3000, .default)).start()
        defer { preload.dispose() }
        wait("the preload runs") { server.active == 1 }
        let before = try measured()
        let session = try XCTUnwrap(makeSession([video(480)]))
        wait("the playlist is asked for") { server.active == 2 }
        settle()
        server.send(text(480), end: true, to: playlist(480))
        wait("the playlist is there") { server.active == 1 }
        settle()
        server.send(Data(count: 3000), to: video(480))
        wait("the part is made") { !made.isEmpty }
        XCTAssertEqual(try measured(), before)
        withExtendedLifetime(session) {}
    }

    func testOnlyAMissingPlaylistIsAskedFor() throws {
        store(playlist(480), text(480))
        store(video(720), Data(count: 3000))
        let session = try XCTUnwrap(makeSession([video(480), video(720)], quality: .quality(720)))
        wait("the server is asked") { server.active == 1 }
        XCTAssertEqual(server.requests, [playlist(720).resource.id.stringRepresentation])
        server.send(text(720), end: true)
        wait("the part is made") { !made.isEmpty }
        XCTAssertEqual(made, [HLSPartKey(quality: 720, index: 0)])
        wait("the request ends") { server.active == 0 }
        withExtendedLifetime(session) {}
    }

    func testAQualityWhosePlaylistDoesNotFitItsFileIsNotOffered() throws {
        for data in [text(480), text(720, segments: ["2001@1000"]), Data("<html>".utf8), Data([0xff, 0xfe])] {
            store(playlist(480), text(480))
            store(playlist(720), data)
            let session = try XCTUnwrap(makeSession([video(480), video(720)]))
            XCTAssertEqual(session.qualities.offered, [720, 480])
            wait("the playlist is judged") { session.qualities.offered == [480] }
        }
    }

    func testAClosedSessionDropsItsRequestsAndStaysSilent() throws {
        do {
            let sessions = [try open([480]), try XCTUnwrap(makeSession([video(720)]))]
            wait("the video and the playlist are asked for") { server.active == 2 }
            withExtendedLifetime(sessions) {}
        }
        wait("the requests are dropped") { server.active == 0 }
        store(playlist(720), text(720))
        settle()
        XCTAssertEqual(made, [])
    }

    func testQualitiesNeedAFileOfAKnownSize() throws {
        let session = try XCTUnwrap(makeSession([video(480, size: 5000), video(720, size: 10000), video(1080, size: 0)]))
        XCTAssertEqual(session.qualities.offered, [720, 480])
        XCTAssertEqual(session.files.mapValues(\.media.fileId.id), [480: 480, 720: 720])
        XCTAssertNil(makeSession([video(720, size: nil)]))
        XCTAssertNil(makeSession([]))
    }

    func testThePrefixOfAVideoIsFoundThroughItsPlaylist() throws {
        let file = FileMediaReference.standalone(media: makeTestFile(alternatives: [video(480), playlist(480)]))
        var found: [Range<Int64>?] = []
        for data in [text(480), Data("<html>".utf8)] {
            store(playlist(480), data)
            let prefix = HLSVideoContent.minimizedHLSQualityPreloadData(engine: engine, file: file, userLocation: .other, prefixSeconds: 3, autofetchPlaylist: false)
            let disposable = (prefix |> deliverOnMainQueue).start(next: { found.append($0?.1) })
            defer { disposable.dispose() }
            let count = found.count
            wait("the playlist is read") { found.count > count }
        }
        XCTAssertEqual(found, [0 ..< 3000, nil])
    }

    func testSegmentsBelongToTheirFile() throws {
        let found = try XCTUnwrap(HLSVideoContent.segments(text(480), of: video(480)))
        XCTAssertEqual(found.header, 0 ..< 900)
        XCTAssertEqual(found.segments.map(\.bytes), [1000 ..< 3000])
        XCTAssertEqual(found.segments.map { [$0.start, $0.end] }, [[0, 5]])
        XCTAssertNil(HLSVideoContent.segments(text(720), of: video(480)))
        XCTAssertNil(HLSVideoContent.segments(text(480), of: video(480, size: 2999)))
        XCTAssertNil(HLSVideoContent.segments(Data(), of: video(480)))
    }

    func testSegmentsAreReadFromTheDiskFetchedOrDroppedWithTheirReader() {
        var found: [[Range<Int64>]?] = []
        func read(_ height: Int32, of file: Int32) -> Disposable {
            let segments = HLSVideoContent.segments(engine: engine, playlist: .standalone(media: playlist(height)), of: video(file), userLocation: .other)
            return (segments |> deliverOnMainQueue).start(next: { found.append($0?.segments.map(\.bytes)) })
        }
        store(playlist(480), text(480))
        let stored = read(480, of: 480)
        wait("the stored playlist is read") { found.count == 1 }
        let other = read(480, of: 720)
        wait("the playlist of another file is refused") { found.count == 2 }
        settle()
        XCTAssertEqual(found, [[1000 ..< 3000], nil])
        XCTAssertEqual(server.requests, [])
        let missing = read(720, of: 720)
        wait("the server is asked") { server.active == 1 }
        server.send(text(720), end: true)
        wait("the missing playlist arrives") { found.count == 3 }
        wait("the request ends") { server.active == 0 }
        let dropped = read(1080, of: 1080)
        wait("the server is asked again") { server.active == 1 }
        dropped.dispose()
        wait("the request is dropped") { server.active == 0 }
        store(playlist(1080), text(1080))
        settle()
        XCTAssertEqual(found, [[1000 ..< 3000], nil, [1000 ..< 3000]])
        [stored, other, missing].forEach { $0.dispose() }
    }
}
