import IsolatedServiceFixtures
import XCTest
@testable import PlatformServices

final class IsolatedFrameTests: XCTestCase {
    private typealias Golden = IsolatedGoldenFrames

    private func frame(_ kind: IsolatedFrame.Kind, _ id: UInt64 = 0, detail: UInt32 = 0, payload: Data = Data()) -> IsolatedFrame {
        IsolatedFrame(IsolatedFrame.Header(kind: kind, generation: 1, requestID: id, operation: IsolatedOperationID(rawValue: id == 0 ? 0 : 1),
                                           detail: detail), payload: payload)
    }

    private func decode(_ chunks: [Data]) throws -> [IsolatedFrame] {
        var decoder = IsolatedFrameDecoder(), frames: [IsolatedFrame] = []
        for chunk in chunks {
            decoder.append(chunk)
            while let frame = try decoder.next(admit: { _ in }) { frames.append(frame) }
        }
        try decoder.finish()
        return frames
    }

    private func error(_ chunks: [Data]) -> IsolatedFrameError? {
        do { _ = try decode(chunks) } catch { return error as? IsolatedFrameError }
        return nil
    }

    private var vectors: [(IsolatedFrame, Data)] {
        [(frame(.start), Golden.start), (frame(.ready), Golden.ready),
         (frame(.request, 1, detail: 2000, payload: Golden.payload), Golden.request),
         (frame(.reply, 1, payload: Golden.payload), Golden.reply),
         (frame(.failure, 2, detail: 1), Golden.malformedInput), (frame(.cancel, 3), Golden.cancel), (frame(.message, payload: Golden.payload), Golden.message),
         (IsolatedFrame(IsolatedFrame.Header(kind: .reply, generation: 0x0102030405060708, requestID: 0x1112131415161718,
                                             operation: IsolatedOperationID(rawValue: 0x21222324)), payload: Data([0xa1, 0xb2])), Golden.byteOrder)]
    }

    func testFramesMatchTheGoldenBytes() throws {
        for (frame, bytes) in vectors {
            XCTAssertEqual(frame.encoded, bytes)
            XCTAssertEqual(Data(frame.encodedHead) + frame.payload, bytes)
            XCTAssertEqual(try decode([bytes]), [frame])
        }
    }

    func testAnySplitOfTheStreamDecodesTheSameFrames() throws {
        let stream = vectors.reduce(Data()) { $0 + $1.1 }, frames = vectors.map(\.0)
        XCTAssertEqual(try decode(stream.map { Data([$0]) }), frames)
        for split in 0...stream.count { XCTAssertEqual(try decode([stream[..<split], stream[split...]]), frames) }
    }

    func testAPayloadThatArrivesInPiecesIsAdmittedOnce() throws {
        var decoder = IsolatedFrameDecoder(), admitted: [IsolatedFrame.Kind] = [], payloads: [Data] = []
        for byte in Golden.request + Golden.message {
            decoder.append(Data([byte]))
            while let frame = try decoder.next(admit: { admitted.append($0.kind) }) { payloads.append(frame.payload) }
        }
        XCTAssertEqual(admitted, [.request, .message])
        XCTAssertEqual(payloads, [Golden.payload, Golden.payload])
    }

    func testEveryTruncatedPrefixIsRejectedAtTheEndOfTheStream() {
        for (_, bytes) in vectors {
            for count in 1..<bytes.count { XCTAssertEqual(error([bytes.prefix(count)]), .truncated) }
        }
    }

    func testMalformedHeadersAreRejectedWholeOrByteByByte() {
        let malformed: [(Data, IsolatedFrameError)] = [
            (Golden.unknownVersion, .unknownVersion(2)), (Golden.wrongMagic, .wrongMagic), (Golden.unknownKind, .unknownKind(9)),
            (Golden.reservedBits, .invalidHeader), (Golden.unknownFailure, .invalidHeader),
            (Golden.shortLength, .shortLength), (Golden.excessLength, .excessLength),
        ]
        for (bytes, expected) in malformed {
            XCTAssertEqual(error([bytes]), expected)
            XCTAssertEqual(error(bytes.map { Data([$0]) }), expected)
        }
    }

    func testFieldsThatDoNotBelongToAKindAreRejected() {
        let frames = [frame(.start, 1), frame(.ready, detail: 1), frame(.start, payload: Data([1])), frame(.request, 1), frame(.request, detail: 1),
                      frame(.reply, 1, detail: 1), frame(.reply), frame(.failure, 1), frame(.failure, 1, detail: 1, payload: Data([1])),
                      frame(.cancel, 1, detail: 1), frame(.cancel, 1, payload: Data([1])),
                      IsolatedFrame(IsolatedFrame.Header(kind: .start, generation: 0))]
        for frame in frames { XCTAssertEqual(error([frame.encoded]), .invalidHeader) }
    }

    func testARefusedHeaderStopsBeforeItsPayloadArrives() {
        var decoder = IsolatedFrameDecoder()
        decoder.append(Golden.excessOperationLength)
        XCTAssertThrowsError(try decoder.next { header in
            XCTAssertEqual(header.payloadBytes, 4097)
            throw IsolatedFrameError.excessLength
        })
    }

    func testTimeLimitsRoundUpAndStayInRange() {
        XCTAssertEqual([0, -1, 0.0001, 1.0001, 5000, .infinity].map(IsolatedFrame.milliseconds), [1, 1, 1, 1001, 600_000, 600_000])
    }

    func testTheHelperAnswersTheGoldenRequestsWithTheGoldenReplies() throws {
        var helper = IsolatedHelperSession(helper: .fixture)
        XCTAssertNil(helper.ready())
        guard case .start? = try helper.receive(Golden.start).first else { return XCTFail() }
        XCTAssertEqual(helper.ready()?.data, Golden.ready)
        XCTAssertNil(helper.ready())
        guard case let .request(request)? = try helper.receive(Golden.request).first else { return XCTFail() }
        XCTAssertEqual(request.payload, Golden.payload)
        XCTAssertEqual(request.timeLimit, 2)
        XCTAssertEqual(helper.reply(request.message, to: 1)?.data, Golden.reply)
        XCTAssertNil(helper.reply(request.message, to: 1))
        _ = try helper.receive(Golden.secondRequest)
        XCTAssertEqual(helper.fail(.malformedInput, to: 2)?.data, Golden.malformedInput)
        _ = try helper.receive(Golden.thirdRequest)
        guard case .cancel(3)? = try helper.receive(Golden.cancel).first else { return XCTFail() }
        XCTAssertEqual(helper.fail(.cancelled, to: 3)?.data, Golden.cancelled)
        XCTAssertTrue(try helper.receive(Golden.cancel).isEmpty)
        try helper.finish()
    }

    func testTheHelperRefusesInvalidInputAndItsOwnInvalidReplies() throws {
        var helper = IsolatedHelperSession(helper: .fixture)
        _ = try helper.receive(Golden.start)
        _ = helper.ready()
        guard case let .respond(refusal)? = try helper.receive(frame(.request, 1, detail: 1).encoded).first else { return XCTFail() }
        XCTAssertEqual(refusal.data, frame(.failure, 1, detail: IsolatedFailureCode.malformedInput.rawValue).encoded)
        _ = try helper.receive(Golden.secondRequest)
        XCTAssertEqual(helper.reply(IsolatedMessage(Data([9])), to: 2)?.data, frame(.failure, 2, detail: IsolatedFailureCode.internalError.rawValue).encoded)
    }

    func testTheHelperRefusesFramesOutOfOrder() throws {
        let oversized = frame(.request, 1, detail: 1, payload: Data(count: 4097)).encoded
        for frames in [[Golden.request], [Golden.start, Golden.request], [Golden.start, Golden.start], [Golden.ready], [Golden.reply]] {
            var helper = IsolatedHelperSession(helper: .fixture)
            XCTAssertThrowsError(try frames.forEach { _ = try helper.receive($0) })
        }
        for frames in [[oversized], [Golden.request, Golden.secondRequest], [Golden.cancel], [Golden.byteOrder]] {
            var helper = IsolatedHelperSession(helper: .fixture)
            _ = try helper.receive(Golden.start)
            _ = helper.ready()
            XCTAssertThrowsError(try frames.forEach { _ = try helper.receive($0) })
        }
    }
}

extension IsolatedHelper {
    static let fixture = IsolatedHelper(name: "fixture", operations: [.echo])
}
