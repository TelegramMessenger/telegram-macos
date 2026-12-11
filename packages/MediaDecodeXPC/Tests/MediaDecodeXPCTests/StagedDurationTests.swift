import XCTest
import AVFoundation
import IOSurface
@testable import MediaDecodeServer
@testable import MediaDecodeXPC

final class StagedDurationTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func fullDuration(_ client: MediaDecodeClient, url: URL) throws -> Double {
        let done = expectation(description: "metadata")
        var response: Result<MediaDecodeMetadata, MediaDecodeError>?
        client.metadata(path: url.path) { response = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        let value = try XCTUnwrap(response).get()
        return max(value.duration, value.audioDuration)
    }

    func testAlbumStagingFootprint() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let hold = environment["MEDIA_STAGED_BENCH_HOLD"].flatMap(TimeInterval.init) else {
            throw XCTSkip("Set MEDIA_STAGED_BENCH_HOLD to sample an album after staging")
        }
        let fixture = root.appendingPathComponent("tools/tests/media-production/fixtures/staged-cover.mp3")
        let reference = AVURLAsset(url: fixture)
        let expected = max(reference.duration.seconds, try XCTUnwrap(reference.tracks(withMediaType: .audio).first).timeRange.duration.seconds)
        XCTAssertGreaterThan(expected, 0)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = try (0 ..< 32).map { index in
            let copy = directory.appendingPathComponent("\(index).mp3")
            try FileManager.default.copyItem(at: fixture, to: copy)
            return copy
        }
        let host = MediaDecodeTestHost()
        defer { host.disconnect(); host.listener.invalidate() }
        var renderedBytes = 0
        var probes = 0
        host.metadataReply = { file, board, slot, ext, reply in
            guard let result = MediaDecodeMetadataProbe(file: file, fileExtension: ext),
                  MediaDecodeLimits.writeMetadata(result.values, board: board, slot: slot) else {
                reply(false, nil, nil, nil)
                return
            }
            probes += 1
            renderedBytes += result.artwork?.allocationSize ?? 0
            reply(true, result.title, result.performer, result.artwork)
        }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        let warm = expectation(description: "connected")
        client.prewarm { XCTAssertTrue($0); warm.fulfill() }
        wait(for: [warm], timeout: 5)
        func sample(_ phase: String) {
            print("STAGED phase=\(phase) pid=\(getpid()) coverBytes=\(renderedBytes) probes=\(probes)")
            fflush(stdout)
            Thread.sleep(forTimeInterval: hold)
        }
        sample("before")
        let read = fullDuration
        for file in files { XCTAssertEqual(try read(client, file), expected) }
        sample("staged")
        for file in files { XCTAssertEqual(try read(client, file), expected) }
        XCTAssertEqual(probes, files.count)
        withExtendedLifetime(client) { sample("idle") }
    }
}
