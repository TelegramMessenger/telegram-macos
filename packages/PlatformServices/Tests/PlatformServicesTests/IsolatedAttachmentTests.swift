import IsolatedServiceFixtures
import XCTest
@testable import PlatformServices

final class IsolatedAttachmentTests: XCTestCase {
    private typealias Golden = IsolatedGoldenFrames
    private final class Surface {}

    private let helper = IsolatedHelper(name: "attached", operations: [
        IsolatedOperation(id: .echo, maximumRequestBytes: 4096, maximumReplyBytes: 4096, timeLimit: 2,
                          requestAttachments: IsolatedAttachmentCount(files: 1), replyAttachments: IsolatedAttachmentCount(surfaces: 1),
                          validateRequest: { !$0.data.isEmpty }, validateReply: { reply, request in reply.data == request.data })
    ])
    private let file = FileHandle.nullDevice

    private func attached(files: Int = 0, surfaces: Int = 0) -> IsolatedAttachments {
        IsolatedAttachments(files: (0..<files).map { _ in file }, surfaces: (0..<surfaces).map { _ in Surface() })
    }

    private func outcome(_ service: IsolatedService, _ message: IsolatedMessage) -> Result<IsolatedMessage, IsolatedServiceError>? {
        let done = expectation(description: "answered")
        var outcome: Result<IsolatedMessage, IsolatedServiceError>?
        service.submit(.echo, message: message, timeout: 5, priority: .user) { result in
            XCTAssertNil(outcome)
            outcome = result
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return outcome
    }

    private func outcome(_ answer: HeadlessIsolatedHelpers.Answer) -> Result<IsolatedMessage, IsolatedServiceError>? {
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle(helper.name) { _, reply in reply(answer) }
        return outcome(IsolatedTransport(helper: helper, backend: helpers), IsolatedMessage(Golden.payload, attachments: attached(files: 1)))
    }

    private func replyFrame(_ kind: IsolatedFrame.Kind = .reply, detail: UInt32 = 0) -> Data {
        IsolatedFrame(IsolatedFrame.Header(kind: kind, generation: 1, requestID: 1, operation: .echo, detail: detail),
                      payload: kind == .reply ? Golden.payload : Data()).encoded
    }

    func testAFileTravelsToTheHelperAndASurfaceTravelsBack() throws {
        let surface = Surface(), file = file
        let service = HeadlessIsolatedHelpers.service(helper, messageWork: { request, _ in
            guard request.attachments == IsolatedAttachments(files: [file]) else { return .failure(.malformedInput) }
            return .success(IsolatedMessage(request.payload, attachments: IsolatedAttachments(surfaces: [surface])))
        })
        let reply = try XCTUnwrap(outcome(service, IsolatedMessage(Golden.payload, attachments: IsolatedAttachments(files: [file])))).get()
        XCTAssertEqual(reply, IsolatedMessage(Golden.payload, attachments: IsolatedAttachments(surfaces: [surface])))
    }

    func testAReplyMayLeaveItsAttachmentsOut() {
        XCTAssertEqual(outcome(.reply(Golden.payload)), .success(IsolatedMessage(Golden.payload)))
    }

    func testARequestNeedsExactlyItsAttachments() {
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle(helper.name) { request, answer in answer(.reply(request.payload)) }
        let service = IsolatedTransport(helper: helper, backend: helpers)
        for attachments in [attached(), attached(files: 2), attached(surfaces: 1), attached(files: 1, surfaces: 1)] {
            XCTAssertEqual(outcome(service, IsolatedMessage(Golden.payload, attachments: attachments)), .failure(.invalidRequest))
        }
        XCTAssertEqual(helpers.launchCount(of: helper.name), 0)
    }

    func testABackendThatCannotCarryAttachmentsRefusesTheRequest() {
        let helpers = HeadlessIsolatedHelpers(carriesAttachments: false)
        helpers.handle(helper.name) { request, answer in answer(.reply(request.payload)) }
        let service = IsolatedTransport(helper: helper, backend: helpers)
        XCTAssertEqual(outcome(service, IsolatedMessage(Golden.payload, attachments: attached(files: 1))), .failure(.unavailable))
        XCTAssertEqual(helpers.launchCount(of: helper.name), 0)
    }

    func testAHostileReplyWithTheWrongAttachmentsIsRefused() {
        for attachments in [attached(files: 1), attached(surfaces: 2), attached(files: 1, surfaces: 1), attached(surfaces: 9)] {
            XCTAssertEqual(outcome(.uncheckedMessage(IsolatedMessage(Golden.payload, attachments: attachments))), .failure(.invalidReply))
        }
    }

    func testAttachmentsNextToAnythingButOneWholeReplyBreakTheStream() {
        let surface = attached(surfaces: 1), whole = replyFrame()
        for (bytes, error) in [(Data(), IsolatedFrameError.truncated), (whole.dropLast(), .truncated), (whole + whole, .unexpectedFrame),
                               (whole + Data([0]), .unexpectedFrame), (replyFrame(.failure, detail: 1), .unexpectedFrame)] {
            XCTAssertEqual(outcome(.attached(Data(bytes), surface)), .failure(.protocolViolation(error)))
        }
    }

    func testAttachmentsNeverJoinAPartialFrame() {
        let whole = replyFrame()
        for first in [IsolatedMessage(whole.prefix(10)), IsolatedMessage(whole, attachments: attached(surfaces: 1))] {
            var decoder = IsolatedFrameDecoder()
            decoder.append(first)
            decoder.append(IsolatedMessage(Data(whole.dropFirst(10)), attachments: attached(surfaces: 1)))
            XCTAssertThrowsError(try decoder.next { _ in }) { XCTAssertEqual($0 as? IsolatedFrameError, .unexpectedFrame) }
        }
        var decoder = IsolatedFrameDecoder()
        decoder.append(IsolatedMessage(Data(whole.dropLast())))
        XCTAssertNil(try decoder.next { _ in })
        decoder.append(IsolatedMessage(Data(whole.suffix(1)), attachments: attached(surfaces: 1)))
        XCTAssertThrowsError(try decoder.next { _ in }) { XCTAssertEqual($0 as? IsolatedFrameError, .unexpectedFrame) }
    }

    func testTheHelperRefusesAttachmentsItDidNotDeclare() throws {
        func started() throws -> IsolatedHelperSession {
            var session = IsolatedHelperSession(helper: helper)
            _ = try session.receive(Golden.start)
            _ = session.ready()
            return session
        }
        for attachments in [attached(), attached(files: 2), attached(surfaces: 1)] {
            var session = try started()
            guard case let .respond(refusal)? = try session.receive(Golden.request, attachments: attachments).first else { return XCTFail() }
            XCTAssertEqual(refusal.data, replyFrame(.failure, detail: IsolatedFailureCode.malformedInput.rawValue))
        }
        var session = try started()
        guard case .request? = try session.receive(Golden.request, attachments: attached(files: 1)).first else { return XCTFail() }
        XCTAssertThrowsError(try session.receive(replyFrame(.cancel), attachments: attached(files: 1)))
        var fresh = IsolatedHelperSession(helper: helper)
        XCTAssertThrowsError(try fresh.receive(Golden.start, attachments: attached(files: 1)))
    }

    func testTheHelperDoesNotSendAttachmentsItDidNotDeclare() throws {
        var session = IsolatedHelperSession(helper: helper)
        _ = try session.receive(Golden.start)
        _ = session.ready()
        _ = try session.receive(Golden.request, attachments: attached(files: 1))
        let answer = session.reply(IsolatedMessage(Golden.payload, attachments: attached(files: 1)), to: 1)
        XCTAssertEqual(answer, IsolatedMessage(replyFrame(.failure, detail: IsolatedFailureCode.internalError.rawValue)))
    }
}
