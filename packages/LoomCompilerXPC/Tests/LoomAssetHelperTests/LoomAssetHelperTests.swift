import Foundation
import LoomAssetClient
import LoomAssetHelper
import LoomAssetHelperServer
import LoomAssetWire
import LoomCMSHelperServer
import PlatformServices
import XCTest

final class LoomAssetHelperTests: XCTestCase {
    private typealias Message = LoomAssetWireMessage

    private let helpers = HeadlessIsolatedHelpers()
    private var hostile: ((IsolatedHelperRequest) -> HeadlessIsolatedHelpers.Answer?)?
    private lazy var platform = Platform.headless(isolatedHelpers: helpers)
    private lazy var service = platform.isolatedService(.loomAssets)
    private lazy var client = LoomAssetClient.isolated { self.service }

    override func setUp() {
        serve(.loomAssets, LoomAssetHelperService.answer)
        serve(.cmsVerifier, LoomCMSHelperService.answer)
    }

    private func serve(_ helper: IsolatedHelper, _ work: @escaping (IsolatedHelperRequest, () -> Bool) -> Result<Data, IsolatedFailureCode>) {
        helpers.handle(helper.name) { [unowned self] request, answer in
            if let hostile { return hostile(request).map(answer) ?? () }
            switch work(request, { false }) {
            case let .success(payload): answer(.reply(payload))
            case let .failure(code): answer(.failure(code))
            }
        }
    }

    private func value(_ text: String, _ operation: LoomAssetServiceInterface.Operation = .json) -> Result<LoomAssetValue, LoomAssetClient.Failure> {
        var outcome = Result<LoomAssetValue, LoomAssetClient.Failure>.failure(.unavailable)
        let done = expectation(description: "The answer")
        Thread.detachNewThread { [client] in
            outcome = Result { try client.value(Data(text.utf8), operation: operation) }.mapError { $0 as? LoomAssetClient.Failure ?? .unavailable }
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return outcome
    }

    private func submit(_ operation: UInt32, _ payload: Data) -> Result<Data, IsolatedServiceError> {
        Result { try service.submitAndWait(IsolatedOperationID(rawValue: operation), payload: payload, timeout: 10) }
            .mapError { $0 as? IsolatedServiceError ?? .unavailable }
    }

    func testValuesComeBackAndMalformedInputIsRefusedWithoutStoppingTheHelper() {
        XCTAssertEqual(value("[1, \"two\"]"), .success(.list([.int(1), .string("two")])))
        XCTAssertEqual(value("{"), .failure(.malformed))
        XCTAssertEqual(value("[1]", .widgetState), .failure(.malformed))
        XCTAssertEqual(value("{\"a\": 1, \"a\": 2}", .pluginMetadata), .failure(.malformed))
        XCTAssertEqual(value("[2]"), .success(.list([.int(2)])))
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.loomAssets.name), 1)
    }

    func testEveryOperationKeepsItsLimits() throws {
        for operation in LoomAssetServiceInterface.Operation.allCases {
            let frame = try XCTUnwrap(Message.encodeRequest(Data("{".utf8), operation: operation, requestId: 5, generation: 2))
            let reply = try submit(UInt32(operation.rawValue), frame).get()
            XCTAssertEqual(Message.decodeReply(reply, expectedOperation: operation, requestId: 5, generation: 2), .status(.malformed))
            XCTAssertNil(Message.encodeRequest(Data(count: operation.maxInputBytes + 1), operation: operation))
            var oversized = frame
            oversized.append(Data(count: operation.maxInputBytes))
            XCTAssertEqual(submit(UInt32(operation.rawValue), oversized), .failure(.invalidRequest))
        }
        XCTAssertEqual(submit(10, Data([1])), .failure(.unsupportedOperation))
    }

    func testARequestForAnotherOperationNeverReachesTheHelper() throws {
        let frame = try XCTUnwrap(Message.encodeRequest(Data("[1]".utf8), operation: .json))
        let reply = try XCTUnwrap(Message.encodeFailureReply(.malformed, operation: .json))
        for (operation, payload) in [(LoomAssetServiceInterface.Operation.archive, frame), (.json, Data(frame.dropLast())), (.json, frame + [0]), (.json, reply), (.json, Data())] {
            XCTAssertEqual(submit(UInt32(operation.rawValue), payload), .failure(.invalidRequest))
        }
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.loomAssets.name), 0)
    }

    func testAHostileReplyFailsItsRequestAndTheNextOneGetsAFreshHelper() throws {
        let json = LoomAssetServiceInterface.Operation.json, list = LoomAssetValue.list([.int(1)])
        let replies: [(LoomAssetEnvelope) -> Data?] = [
            { _ in Data() },
            { _ in Data(repeating: 0xff, count: 64) },
            { Message.encodeValueReply(list, operation: json, requestId: $0.requestId + 1, generation: $0.generation) },
            { Message.encodeValueReply(list, operation: json, requestId: $0.requestId, generation: $0.generation + 1) },
            { Message.encodeValueReply(list, operation: .pluginMetadata, requestId: $0.requestId, generation: $0.generation) },
            { Message.encodeFilesReply(["a": Data([1])], operation: .archive, requestId: $0.requestId, generation: $0.generation) },
            { Message.encodeValueReply(list, operation: json, requestId: $0.requestId, generation: $0.generation).map { $0.dropLast() } },
            { Message.encodeValueReply(list, operation: json, requestId: $0.requestId, generation: $0.generation).map { $0 + [0] } },
            { Message.encodeRequest(Data("[1]".utf8), operation: json, requestId: $0.requestId, generation: $0.generation) },
            { LoomAssetEnvelope(kind: .reply, operation: json, requestId: $0.requestId, generation: $0.generation, body: Data([0xff]))?.encode() },
        ]
        for (index, reply) in replies.enumerated() {
            hostile = { LoomAssetEnvelope.decode($0.payload).flatMap(reply).map { .unchecked($0) } }
            XCTAssertEqual(value("[1]"), .failure(.invalidReply), "\(index)")
            hostile = nil
            XCTAssertEqual(value("[1]"), .success(list), "\(index)")
            XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.loomAssets.name), index + 2)
        }
    }

    func testACrashFailsOneRequestAndTheNextSucceedsAtOnce() {
        XCTAssertEqual(value("[1]"), .success(.list([.int(1)])))
        hostile = { _ in .crash }
        XCTAssertEqual(value("[1]"), .failure(.unavailable))
        hostile = nil
        XCTAssertEqual(value("[1]"), .success(.list([.int(1)])))
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.loomAssets.name), 2)
    }

    func testASilentHelperIsReplacedAfterTheTimeLimit() {
        hostile = { _ in nil }
        XCTAssertEqual(value("[1]"), .failure(.unavailable))
        hostile = nil
        XCTAssertEqual(value("[1]"), .success(.list([.int(1)])))
    }

    func testTheSignerRequestKeepsItsBounds() throws {
        let digest = Data(repeating: 1, count: 32), signature = Data(repeating: 2, count: 32 << 10), certificate = Data(repeating: 3, count: 16 << 10)
        let request = try XCTUnwrap(LoomCMSRequest(signature: signature, digest: digest, certificate: certificate))
        let encoded = request.encoded
        XCTAssertEqual(LoomCMSRequest(encoded), request)
        XCTAssertNil(LoomCMSRequest(encoded.dropLast()))
        XCTAssertNil(LoomCMSRequest(encoded + [0]))
        XCTAssertNil(LoomCMSRequest(Data()))
        XCTAssertNil(LoomCMSRequest(signature: signature + [0], digest: digest, certificate: certificate))
        XCTAssertNil(LoomCMSRequest(signature: signature, digest: digest, certificate: certificate + [0]))
        XCTAssertNil(LoomCMSRequest(signature: signature, digest: digest.dropLast(), certificate: certificate))
        XCTAssertNil(LoomCMSRequest(signature: Data(), digest: digest, certificate: certificate))
        XCTAssertNil(LoomCMSRequest(signature: signature, digest: digest, certificate: Data()))
        let verifier = platform.isolatedService(.cmsVerifier)
        XCTAssertNil(verifier.signerRecord(request))
        XCTAssertThrowsError(try verifier.submitAndWait(.cmsVerify, payload: encoded, timeout: 5)) { XCTAssertEqual($0 as? IsolatedServiceError, .rejected(.unsupportedInput)) }
        XCTAssertThrowsError(try verifier.submitAndWait(.cmsVerify, payload: encoded + [0], timeout: 5)) { XCTAssertEqual($0 as? IsolatedServiceError, .invalidRequest) }
    }

    func testAHostileSignerRecordIsRefused() throws {
        let request = try XCTUnwrap(LoomCMSRequest(signature: Data([1]), digest: Data(count: 32), certificate: Data([1])))
        let record = try XCTUnwrap(LoomCMSSignerRecord(algorithm: .rsaSHA256, signature: Data(repeating: 4, count: 256), signedAttributes: Data([0x31, 0])))
        let verifier = platform.isolatedService(.cmsVerifier), encoded = record.encoded
        hostile = { _ in .unchecked(encoded) }
        XCTAssertEqual(verifier.signerRecord(request), record)
        var unknown = encoded
        unknown[4] = 9
        let replies: [(Data, IsolatedServiceError)] = [(Data(), .invalidReply), (Data(encoded.dropLast()), .invalidReply), (encoded + [0], .invalidReply), (unknown, .invalidReply),
                                                       (Data(repeating: 0xff, count: 9), .invalidReply), (Data(count: 6000), .protocolViolation(.excessLength))]
        for (reply, error) in replies {
            hostile = { _ in .unchecked(reply) }
            XCTAssertThrowsError(try verifier.submitAndWait(.cmsVerify, payload: request.encoded, timeout: 5)) { XCTAssertEqual($0 as? IsolatedServiceError, error) }
            hostile = { _ in .unchecked(encoded) }
            XCTAssertEqual(verifier.signerRecord(request), record)
        }
        hostile = { _ in .crash }
        XCTAssertNil(verifier.signerRecord(request))
        hostile = { _ in .unchecked(encoded) }
        XCTAssertEqual(verifier.signerRecord(request), record)
    }
}
