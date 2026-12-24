#if os(Linux)
import Foundation
import IsolatedProcess
import MediaDecodeValidation
import MediaDecodeXPC
import PlatformServices
import XCTest
@testable import MediaDecodeServer

final class MediaDecodeProcessTests: XCTestCase {
    private func service(_ helper: IsolatedHelper = .portableMediaDecode) -> IsolatedService {
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        return Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: directory)).isolatedService(helper)
    }

    private func client(_ service: IsolatedService, _ data: Data) -> MediaDecodePortableClient {
        MediaDecodePortableClient(service: service, size: Int64(data.count)) { need in
            guard need.fits(Int64(data.count)) else { throw MediaDecodeError.invalidReply }
            return data.dropFirst(Int(need.offset)).prefix(need.count)
        }
    }

    private func video(_ client: MediaDecodePortableClient, index: Int) async throws -> Int64 {
        guard case let .video(id, pts, duration, pixels)? = try await client.read() else {
            throw MediaDecodeError.invalidReply
        }
        let reference = MediaDecodeSessionTests.pictures[index]
        XCTAssertEqual(pts, MediaDecodeTimestamp(value: reference.pts, timescale: 1000))
        XCTAssertEqual(duration, MediaDecodeTimestamp(value: 100, timescale: 1000))
        XCTAssertEqual(pixels.bytes, [Data(reference.luma), Data(reference.chroma)])
        return id
    }

    func testWebMThroughBothServices() async throws {
        let clip = try XCTUnwrap(Data(base64Encoded: MediaDecodeSessionTests.losslessVP9))
        for helper in [IsolatedHelper.portableMediaDecode, .portableMediaDecodeStandby] {
            let stream = client(service(helper), clip)
            let info = try await stream.open()
            XCTAssertEqual([info.width, info.height], [16, 16])
            XCTAssertEqual(info.frameRate, 10)
            let first = try await video(stream, index: 0)
            try await stream.seek(to: XCTUnwrap(MediaDecodeTimestamp(value: 700, timescale: 1000)), releasing: [first])
            let sought = try await video(stream, index: 5)
            do {
                try await stream.release([first])
                XCTFail("Reused a released frame")
            } catch MediaDecodeError.rejected {}
            try await stream.release([sought])
            await stream.close()
        }
    }

    func testInvalidSupplyReleasesAdmissionAndAStaleIDCannotReleaseANewFrame() throws {
        let core = PortableMediaDecodeService(maximum: 1, reservedForAudio: 0)
        let service = HeadlessIsolatedHelpers.service(.portableMediaDecode, work: core.answer)
        let clip = try XCTUnwrap(Data(base64Encoded: MediaDecodeSessionTests.losslessVP9))
        let open = MediaDecodeCommand.open(stream: 1, size: Int64(clip.count), audio: false, hardware: false, ignoreEditList: false)
        func send(_ command: MediaDecodeCommand) throws -> MediaDecodeReply {
            let data = try service.submitAndWait(command.kind.id, payload: command.data, timeout: 3)
            return try XCTUnwrap(MediaDecodePortableReply(data, for: command.kind)).reply
        }
        func frame() throws -> Int64 {
            let start = try send(open)
            XCTAssertEqual(start.need, MediaDecodeNeed(offset: 0, count: clip.count))
            let info = try send(.supply(stream: 1, offset: 0, bytes: clip))
            XCTAssertEqual(info.status, .opened)
            let result = try send(.read(stream: 1, released: []))
            guard result.status == .frame else { throw MediaDecodeError.invalidReply }
            return result.values[3]
        }
        XCTAssertEqual(try send(open).status, .waiting)
        XCTAssertEqual(try send(.supply(stream: 1, offset: 1, bytes: clip)).status, .rejected)
        let old = try frame()
        XCTAssertEqual(try send(.close(stream: 1)).status, .done)
        let current = try frame()
        XCTAssertNotEqual(current, old)
        for ids in [[old], [current, old], [current, current]] {
            XCTAssertThrowsError(try send(.release(stream: 1, frames: ids))) { error in
                XCTAssertEqual(error as? IsolatedServiceError, .rejected(.malformedInput))
            }
        }
        XCTAssertEqual(try send(.release(stream: 1, frames: [current])).status, .done)
        XCTAssertEqual(try send(.close(stream: 1)).status, .done)
    }

    func testStreamCanResumeAfterReachingTheFrameLimit() async throws {
        let clip = try XCTUnwrap(Data(base64Encoded: MediaDecodeSessionTests.losslessVP9))
        let stream = client(service(), clip)
        _ = try await stream.open()
        var held: [Int64] = []
        for index in 0 ..< MediaDecodeCommand.maximumReleasedFrames {
            if index == 10 { try await stream.seek(to: .zero) }
            held.append(try await video(stream, index: index % 10))
        }
        do {
            _ = try await stream.read()
            XCTFail("Exceeded the frame limit")
        } catch MediaDecodeError.busy {}
        try await stream.release(held)
        _ = try await video(stream, index: held.count % 10)
        await stream.close()
    }

    func testAudioSamplesAndEndOfStream() async throws {
        let (wave, samples) = MediaDecodeSessionTests.pcm()
        let stream = client(service(), wave)
        let info = try await stream.open(audio: true)
        XCTAssertEqual([info.sampleRate, info.channels], [44100, 2])
        var data = Data()
        while let frame = try await stream.read() {
            guard case let .audio(packets) = frame else { return XCTFail("Expected PCM") }
            for packet in packets {
                XCTAssertEqual(packet.ptsValue, Int64(data.count / 4))
                XCTAssertEqual(packet.ptsTimescale, 44100)
                XCTAssertEqual(packet.sampleCount * 4, packet.data.count)
                data.append(packet.data)
            }
            if data.count > samples.count { return XCTFail("Unexpected extra samples") }
        }
        XCTAssertEqual(data, samples)
        await stream.close()
    }

    private func movie() throws -> Data {
        try XCTUnwrap(Data(base64Encoded: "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"))
    }

    func testMetadataAndTimingFromBothTracks() async throws {
        let data = try movie()
        let service = service()
        let metadata = try await client(service, data).metadata()
        XCTAssertEqual(metadata, MediaDecodeMetadata(duration: 6, audioDuration: 1, hasVideo: true, title: "Motion résumé", performer: "Видео"))
        let timing = try await client(service, data).timing()
        XCTAssertEqual(timing.audio?.duration, 1)
        XCTAssertEqual(timing.video?.start, 5)
        XCTAssertEqual(timing.video?.duration, 1)
        XCTAssertEqual(timing.videoCodecName, "h264")
    }

    func testThumbnailUsesDisplayMatrixAndSampleAspectRatio() async throws {
        let movie = try movie()
        let pixels = try await client(service(), movie).thumbnail(width: 32, height: 32)
        XCTAssertEqual([pixels.layout[0].width, pixels.layout[0].height], [8, 32])
        XCTAssertEqual(pixels.color, MediaDecodePlanes.Color(matrix: 2, primaries: 1, transfer: 2, fullRange: true))
        XCTAssertEqual(pixels.bytes[0], Data(repeating: 200, count: 128) + Data(repeating: 16, count: 128))
    }

    func testThumbnailAndTruncatedInput() async throws {
        let clip = try XCTUnwrap(Data(base64Encoded: MediaDecodeSessionTests.losslessVP9))
        let service = service()
        let partial = MediaDecodePortableClient(service: service, size: Int64(clip.count)) { need in
            clip.dropFirst(Int(need.offset)).prefix(need.count <= 4 ? min(2, need.count) : need.count)
        }
        let pixels = try await partial.thumbnail(width: 8, height: 12)
        XCTAssertEqual(pixels.bytes.map(\.count), [64, 32])
        XCTAssertEqual(pixels.bytes[0].prefix(3), Data([19, 21, 23]))
        do {
            _ = try await client(service, clip.prefix(40)).open()
            XCTFail("Opened a truncated clip")
        } catch MediaDecodeError.rejected {}
    }

    private actor DelayedInput {
        var reply: CheckedContinuation<Data, Never>?

        func read(_ waiting: XCTestExpectation) async -> Data {
            await withCheckedContinuation {
                reply = $0
                waiting.fulfill()
            }
        }

        func resume(_ data: Data) {
            reply?.resume(returning: data)
            reply = nil
        }
    }

    func testCancellationWhileWaitingForInputReturnsTheStreamSlot() async throws {
        let core = PortableMediaDecodeService(maximum: 1, reservedForAudio: 0)
        let service = HeadlessIsolatedHelpers.service(.portableMediaDecode, work: core.answer)
        let clip = try XCTUnwrap(Data(base64Encoded: MediaDecodeSessionTests.losslessVP9))
        let waiting = expectation(description: "requested input")
        let delayed = DelayedInput()
        let first = MediaDecodePortableClient(service: service, size: Int64(clip.count)) { _ in await delayed.read(waiting) }
        let completed = expectation(description: "cancelled without waiting for input")
        let open = Task {
            defer { completed.fulfill() }
            return try await first.open()
        }
        await fulfillment(of: [waiting], timeout: 3)
        let next = client(service, clip)
        do {
            _ = try await next.open()
            XCTFail("Exceeded the stream limit")
        } catch MediaDecodeError.busy {}
        open.cancel()
        await fulfillment(of: [completed], timeout: 3)
        await delayed.resume(clip)
        do {
            _ = try await open.value
            XCTFail("Completed a cancelled open")
        } catch is CancellationError {}
        _ = try await next.open()
        _ = try await video(next, index: 0)
        await next.close()
    }
}
#endif
