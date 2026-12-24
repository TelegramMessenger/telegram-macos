import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodePortableTests: XCTestCase {
    private let frame: [Int64] = [0, 100, 1000, 1, 1, 1, 1, 0, 0]

    private func packet(_ words: [Int64], width: UInt32 = 3, height: UInt32 = 3, alpha: Bool = false, tenBit: Bool = false, lengths: [Int] = [9, 8]) -> Data {
        var writer = IsolatedWriter()
        writer.put(MediaDecodeReply(.frame, values: words).data)
        writer.put(width)
        writer.put(height)
        writer.put(alpha)
        writer.put(tenBit)
        for length in lengths { writer.put(Data(count: length)) }
        return writer.data
    }

    func testOddSizedPlanesAndExactLengths() throws {
        let data = packet(frame)
        let result = try XCTUnwrap(MediaDecodePortableReply(data, for: .read))
        XCTAssertEqual(result.pixels?.layout.map(\.bytesPerRow), [3, 4])
        XCTAssertEqual(result.pixels?.layout.map(\.offset), [0, 9])
        XCTAssertEqual(result.data, data)
        XCTAssertNotNil(MediaDecodePortableReply(packet(frame, alpha: true, lengths: [9, 8, 9]), for: .supply))
        XCTAssertNotNil(MediaDecodePortableReply(packet(frame, tenBit: true, lengths: [18, 16]), for: .read))
        for count in 0 ..< data.count { XCTAssertNil(MediaDecodePortableReply(data.prefix(count), for: .read)) }
        for bytes in [packet(frame, lengths: [8, 9]), packet(frame, lengths: [9, 7]), packet(frame, lengths: [9, 9]),
                      packet(frame, width: .max), packet(frame, width: 8192, height: 2049),
                      packet(frame, alpha: true), packet(frame, alpha: true, tenBit: true, lengths: [18, 16, 18]), data + Data([0])] {
            XCTAssertNil(MediaDecodePortableReply(bytes, for: .read))
        }
        XCTAssertNil(MediaDecodePortableReply(data, for: .open))
    }

    func testProbeRejectsExcessiveTimeAndFactsForAbsentTracks() {
        func timing(_ words: [Int64]) -> MediaDecodePortableReply? {
            MediaDecodePortableReply(MediaDecodePortableReply(MediaDecodeReply(.facts, values: words)).data, for: .timing)
        }
        let second = MediaDecodeWire.word(1)
        XCTAssertNotNil(timing([1, 0, second, 0, 0, 0, 0]))
        XCTAssertNil(timing([1, 0, second, 0, 0, 0, 2]))
        XCTAssertNil(timing([1, 0, second, 0, second, 0, 0]))
        XCTAssertNil(timing([1, MediaDecodeWire.word(.greatestFiniteMagnitude), second, 0, 0, 0, 0]))
        XCTAssertNil(timing([0, 0, second, 1, 0, second, 2]))
    }

    func testTimeAndRangeBounds() {
        for (index, value) in [(0, Int64.max), (1, -1), (2, 0), (2, Int64.max), (3, 0), (4, 4), (7, 2), (8, 1)] {
            var bad = frame
            bad[index] = value
            XCTAssertNil(MediaDecodePortableReply(packet(bad), for: .read))
        }
        for command in [MediaDecodeCommand.seek(stream: 1, value: 0, timescale: 0, released: []),
                        .seek(stream: 1, value: .max, timescale: 1, released: []),
                        .supply(stream: 1, offset: MediaDecodeLimits.maximumInputBytes, bytes: Data([0]))] {
            XCTAssertNil(MediaDecodePortableCommand(command.kind, command.data))
        }
        for bytes in [nil, Data()] {
            let supply = MediaDecodeCommand.supply(stream: 1, offset: 0, bytes: bytes)
            XCTAssertNotNil(MediaDecodePortableCommand(supply.kind, supply.data))
        }
        XCTAssertTrue(MediaDecodeNeed(offset: 4, count: 2).fits(6))
        XCTAssertFalse(MediaDecodeNeed(offset: 4, count: 3).fits(6))
        XCTAssertFalse(MediaDecodeNeed(offset: .max, count: 1).fits(6))
        XCTAssertFalse(MediaDecodeNeed(offset: 0, count: .max).fits(6))
    }

    #if !os(macOS)
    func testRangeOutsideApprovedInputNeverReachesReader() async throws {
        let service = HeadlessIsolatedHelpers.service(.portableMediaDecode) { request, _ in
            let reply = request.operation == MediaDecodeCommand.Kind.open.id
                ? MediaDecodeReply(.waiting, need: MediaDecodeNeed(offset: 7, count: 2))
                : MediaDecodeReply(.done)
            return .success(MediaDecodePortableReply(reply).data)
        }
        let client = MediaDecodePortableClient(service: service, size: 8) { _ in
            XCTFail("Out-of-bounds read")
            return Data()
        }
        do {
            _ = try await client.open()
            XCTFail("Accepted an invalid range")
        } catch MediaDecodeError.invalidReply {}
    }

    func testLostLeaseCannotReleaseFramesInAReplacementProcess() async throws {
        let backend = HeadlessIsolatedHelpers()
        let helper = IsolatedHelper.portableMediaDecode
        let opened = MediaDecodeReply(.opened, info: [3, 3, 0, 0, 1, 1, 0, MediaDecodeWire.word(1), 0, 0, 0, 0, 0, 0, 0, 0])
        let data = packet(frame)
        backend.handle(helper.name) { request, answer in
            switch MediaDecodeCommand.Kind(request.operation) {
            case .open: answer(.reply(MediaDecodePortableReply(opened).data))
            case .read: answer(.reply(data))
            case .close: answer(.reply(MediaDecodePortableReply(MediaDecodeReply(.done)).data))
            default: XCTFail("Sent a stale release"); answer(.failure(.malformedInput))
            }
        }
        let service = IsolatedTransport(helper: helper, backend: backend)
        let first = MediaDecodePortableClient(service: service, size: 8) { _ in Data() }
        _ = try await first.open()
        guard case let .video(id, _, _, _)? = try await first.read() else { return XCTFail("Missing frame") }
        let lost = expectation(description: "lost helper")
        let observer = service.lease { lost.fulfill() }
        backend.crash(helper.name)
        await fulfillment(of: [lost], timeout: 3)
        withExtendedLifetime(observer) {}
        let second = MediaDecodePortableClient(service: service, size: 8) { _ in Data() }
        _ = try await second.open()
        _ = try await second.read()
        XCTAssertEqual(backend.launchCount(of: helper.name), 2)
        do {
            try await first.release([id])
            XCTFail("Accepted a stale frame")
        } catch MediaDecodeError.interrupted {}
        await second.close()
    }
    #endif
}
