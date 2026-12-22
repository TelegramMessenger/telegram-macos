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
}
