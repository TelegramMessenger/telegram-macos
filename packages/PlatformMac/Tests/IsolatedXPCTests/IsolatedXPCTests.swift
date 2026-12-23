import BoundedMemory
import IOSurface
import IsolatedServiceChecks
import PlatformServices
import XCTest
@testable import IsolatedXPC

final class IsolatedXPCTests: XCTestCase {
    private final class Helpers: NSObject, NSXPCListenerDelegate {
        private let lock = NSLock()
        private var services: [XPCIsolatedHelper] = []
        private let listener = NSXPCListener.anonymous()
        var launches: Int { lock.withLock { services.count } }

        override init() {
            super.init()
            listener.delegate = self
            listener.resume()
        }

        deinit { listener.invalidate() }

        func connect(_ name: String) -> NSXPCConnection? { name == IsolatedFixture.name ? NSXPCConnection(listenerEndpoint: listener.endpoint) : nil }

        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            let service = XPCIsolatedHelper(IsolatedFixture.concurrentHelper, exit: { [weak connection] in connection?.invalidate() }, work: IsolatedFixture.run)
            lock.withLock { services.append(service) }
            return service.listener(listener, shouldAcceptNewConnection: connection)
        }
    }

    private func checks(_ helpers: Helpers) -> IsolatedBackendChecks { IsolatedBackendChecks(XPCIsolatedBackend(connect: helpers.connect), startupTime: 3) }

    func testTheSharedFixturesPassOverXPC() {
        let helpers = Helpers(), checks = checks(helpers)
        checks.goldenBytes()
        checks.framesOutOfOrder()
        checks.repliesAndRefusals()
        checks.idle()
        XCTAssertEqual(checks.failures, [])
    }

    func testAStalledHelperIsReplacedAndTheNextRequestSucceeds() {
        let helpers = Helpers(), checks = checks(helpers)
        checks.stall()
        XCTAssertEqual(checks.failures, [])
        XCTAssertEqual(helpers.launches, 3)
    }

    func testRequestsShareOneHelperAndTheUserGoesFirst() {
        let helpers = Helpers(), checks = checks(helpers)
        checks.concurrency()
        checks.priorities()
        XCTAssertEqual(checks.failures, [])
        XCTAssertEqual(helpers.launches, 2)
    }

    func testAMissingServiceIsUnavailable() {
        let checks = IsolatedBackendChecks(XPCIsolatedBackend())
        XCTAssertEqual(checks.outcome(checks.makeService()), .failure(.unavailable))
    }

    func testAHelperServesOneConnection() {
        let listener = NSXPCListener.anonymous(), service = XPCIsolatedHelper(IsolatedFixture.concurrentHelper, exit: {}, work: IsolatedFixture.run)
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let backend = { XPCIsolatedBackend { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) } }
        let first = IsolatedBackendChecks(backend()), second = IsolatedBackendChecks(backend(), startupTime: 1)
        let service1 = first.makeService()
        XCTAssertEqual(first.outcome(service1), .success(Data([1])))
        XCTAssertEqual(second.outcome(second.makeService()), .failure(.unavailable))
        XCTAssertEqual(first.outcome(service1), .success(Data([1])))
    }

    private final class Peer: NSObject, NSXPCListenerDelegate, IsolatedHelperXPC {
        private let answer: (IsolatedAppXPC) -> Void
        private var connection: NSXPCConnection?
        let listener = NSXPCListener.anonymous()

        init(_ answer: @escaping (IsolatedAppXPC) -> Void) {
            self.answer = answer
            super.init()
            listener.delegate = self
            listener.resume()
        }

        deinit { listener.invalidate() }

        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = IsolatedAttachments.helperInterface
            connection.exportedObject = self
            connection.remoteObjectInterface = NSXPCInterface(with: IsolatedAppXPC.self)
            self.connection = connection
            connection.resume()
            return true
        }

        func receive(_ frame: Data) { (connection?.remoteObjectProxy as? IsolatedAppXPC).map(answer) }
        func receive(_ frame: Data, files: [FileHandle], surfaces: [IOSurface]) {}
        func attach(crashBoard: IOSurface) {}
        func stop() {}
    }

    private static let attached = IsolatedHelper(name: "attached", operations: [
        IsolatedOperation(id: .echo, maximumRequestBytes: 16, maximumReplyBytes: IsolatedMessage.maximumInlineBytes, timeLimit: 5,
                          requestAttachments: IsolatedAttachmentCount(files: 1), replyAttachments: IsolatedAttachmentCount(surfaces: 1),
                          validateRequest: { _ in true }, validateReply: { reply, _ in reply.bulkCount != nil }),
    ])

    private func outcome(_ service: IsolatedService, _ message: IsolatedMessage) -> Result<IsolatedMessage, IsolatedServiceError>? {
        let done = expectation(description: "answered")
        var outcome: Result<IsolatedMessage, IsolatedServiceError>?
        service.submit(.echo, message: message, timeout: 10, priority: .user) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        return outcome
    }

    func testAFileGoesToTheHelperAndItsBytesComeBackInASurface() throws {
        let content = Data((0 ..< (3 << 20) + 5).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try content.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let listener = NSXPCListener.anonymous(), helper = XPCIsolatedHelper(Self.attached, exit: {}, messageWork: { request, _ in
            IsolatedMessage(bulk: request.attachments.files[0].readDataToEndOfFile()).map(Result.success) ?? .failure(.resourceLimit)
        })
        listener.delegate = helper
        listener.resume()
        defer { listener.invalidate() }
        let service = IsolatedTransport(helper: Self.attached, backend: XPCIsolatedBackend { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) })
        let file = try FileHandle(forReadingFrom: url)
        let reply = try XCTUnwrap(outcome(service, IsolatedMessage(Data(), attachments: IsolatedAttachments(files: [file])))).get()
        XCTAssertEqual(reply.attachments.surfaces.count, 1)
        XCTAssertEqual(reply.copyBulk(), content)
    }

    func testAHostilePeerCannotSendOtherObjectsOrTooMany() throws {
        let surface = try XCTUnwrap(IOSurface(properties: [.width: 16, .height: 16, .bytesPerElement: 4, .bytesPerRow: 64]))
        let file = try XCTUnwrap(FileHandle(forReadingAtPath: "/dev/null"))
        let answers: [(IsolatedAppXPC) -> Void] = [
            { $0.receive(Data(), files: (0 ..< 9).map { _ in file }, surfaces: []) },
            { $0.receive(Data([1]), files: [], surfaces: [surface]) },
        ]
        for answer in answers {
            let peer = Peer(answer), service = IsolatedTransport(helper: Self.attached, backend: XPCIsolatedBackend { _ in NSXPCConnection(listenerEndpoint: peer.listener.endpoint) })
            XCTAssertEqual(outcome(service, IsolatedMessage(Data(), attachments: IsolatedAttachments(files: [file]))), .failure(.unavailable))
        }
    }

    func testACrashBoardNamesOnlyTheRequestThatCrashed() throws {
        let app = try XCTUnwrap(CrashBoard()), helper = try XCTUnwrap(CrashBoard(app.surface))
        XCTAssertEqual(app.culprits, [])
        helper.track(7) {
            helper.track(8) {
                XCTAssertEqual(app.culprits, [])
                XCTAssertTrue(SurfaceBytes.write(Data([2, 0, 0, 0]), to: app.surface, at: 14 * 4))
                XCTAssertEqual(app.culprits, [8])
            }
        }
        XCTAssertEqual(app.culprits, [])
        for index in 0..<40 { XCTAssertEqual(helper.track(UInt64(index)) { index }, index) }

    }

    func testSurfacesNeverReadPastTheirEnd() throws {
        let small = try XCTUnwrap(IOSurface(properties: [.width: 4096, .height: 4, .bytesPerElement: 4, .bytesPerRow: 16384]))
        var header = IsolatedWriter()
        header.put(UInt32(IsolatedMessage.maximumInlineBytes + 1))
        XCTAssertNil(IsolatedMessage(header.data, attachments: IsolatedAttachments(ioSurfaces: [small])).copyBulk())
        XCTAssertNil(IsolatedMessage(Data(count: IsolatedMessage.maximumInlineBytes + 1)).copyBulk())
    }
}
