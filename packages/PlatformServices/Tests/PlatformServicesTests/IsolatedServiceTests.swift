import IsolatedServiceFixtures
import PlatformTestSupport
import XCTest
@testable import PlatformServices

final class IsolatedServiceTests: XCTestCase {
    private typealias Outcome = Result<Data, IsolatedServiceError>

    private final class Refusing: IsolatedBackend {
        func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
            throw IsolatedServiceError.connectionLost
        }
    }

    private func outcome(_ service: IsolatedService, _ operation: IsolatedOperationID = .echo, _ payload: Data = Data([1]),
                         timeout: TimeInterval = 5) -> Outcome? {
        let outcomes = Locked<[Outcome]>([]), done = expectation(description: "completed")
        service.submit(operation, payload: payload, timeout: timeout) { outcomes.add($0); done.fulfill() }
        wait(for: [done], timeout: 10)
        return outcomes.value.first
    }

    func testAHelperFindsItsFilesUnderTheNamesOfBothBuildSystems() throws {
        let files = FileManager.default, folder = temporaryFolder()
        for name in ["Old.resources", "New.bundle", "Both.resources", "Both.bundle", "Fixed.bundle"] {
            try files.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let helper = IsolatedHelper(name: "files", operations: [], files: ["Old.resources", "New.resources", "Both.resources", "Absent.resources", "Fixed.dat"])
        XCTAssertEqual(helper.files(in: folder).map(\.lastPathComponent), ["Old.resources", "New.bundle", "Both.resources", "Both.bundle", "Absent.resources", "Fixed.dat"])
    }

    func testAPlatformWithoutHelpersFailsClosed() {
        let platforms = [Platform.current, Platform.headless()]
        for platform in platforms {
            XCTAssertEqual(outcome(platform.isolatedService(.fixture)), .failure(.unavailable))
            XCTAssertFalse(platform.isolatedService(.fixture).isInstalled)
        }
        XCTAssertEqual(outcome(UnavailableIsolatedService()), .failure(.unavailable))
        let refusing = IsolatedTransport(helper: .fixture, backend: Refusing())
        XCTAssertTrue(refusing.isInstalled)
        XCTAssertEqual(outcome(refusing), .failure(.unavailable))
        XCTAssertTrue(refusing.usage == (0, 0))
    }

    func testTheHeadlessHelperAnswersThroughThePlatform() {
        let previous = Platform.current, helpers = HeadlessIsolatedHelpers()
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        let service = Platform.current.isolatedService(.fixture)
        XCTAssertFalse(service.isInstalled)
        helpers.handle("fixture") { request, answer in answer(.reply(request.payload)) }
        XCTAssertTrue(service.isInstalled)
        XCTAssertFalse(helpers.has(IsolatedHelper(name: "channels", operations: [])))
        helpers.handleChannels("channels") { IsolatedChannelHost(limits: .channels(maximumMessageBytes: 1), maximumChannels: 1) { _, _, _ in nil } }
        XCTAssertTrue(helpers.has(IsolatedHelper(name: "channels", operations: [])))
        XCTAssertTrue(service === Platform.current.isolatedService(.fixture))
        XCTAssertEqual(outcome(service, .echo, Data([0, 1, 2, 3])[2...]), .success(Data([2, 3])))
        XCTAssertEqual(outcome(service), .success(Data([1])))
        XCTAssertEqual(outcome(service, IsolatedOperationID(rawValue: 9)), .failure(.unsupportedOperation))
        XCTAssertEqual(outcome(service, .echo, Data()), .failure(.invalidRequest))
        XCTAssertEqual(outcome(service, .echo, Data(count: 4097)), .failure(.invalidRequest))
        XCTAssertEqual(helpers.receivedPayloads(of: "fixture"), [Data([2, 3]), Data([1])])
        XCTAssertEqual(helpers.launchCount(of: "fixture"), 1)
    }

    func testACrashFailsItsRequestOnceAndTheNextOneGetsAFreshHelper() {
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle("fixture") { request, answer in
            switch request.payload.first {
            case 1: answer(.crash)
            case 2: answer(.bytes(IsolatedGoldenFrames.unknownVersion))
            case 3: answer(.failure(.resourceLimit))
            default: answer(.reply(request.payload))
            }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.fixture)
        XCTAssertEqual(outcome(service, .echo, Data([1])), .failure(.connectionLost))
        XCTAssertEqual(outcome(service, .echo, Data([4])), .success(Data([4])))
        XCTAssertEqual(outcome(service, .echo, Data([2])), .failure(.protocolViolation(.unknownVersion(2))))
        XCTAssertEqual(outcome(service, .echo, Data([3])), .failure(.rejected(.resourceLimit)))
        XCTAssertEqual(helpers.launchCount(of: "fixture"), 3)
        XCTAssertEqual(helpers.receivedPayloads(of: "fixture").map { $0[0] }, [1, 4, 2, 3])
    }

    func testAStalledHelperTimesOutAndIsReplaced() {
        let operation = IsolatedOperation(id: .echo, maximumRequestBytes: 8, maximumReplyBytes: 8, timeLimit: 0.05,
                                          validateRequest: { _ in true }, validateReply: { $0 == $1 })
        let helpers = HeadlessIsolatedHelpers(honorsCancellation: false)
        helpers.handle("stall") { request, answer in if request.payload != Data([1]) { answer(.reply(request.payload)) } }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(IsolatedHelper(name: "stall", operations: [operation]))
        XCTAssertEqual(outcome(service), .failure(.timeLimitExceeded))
        for _ in 0..<20 where outcome(service, .echo, Data([2])) == .success(Data([2])) {
            XCTAssertEqual(helpers.receivedPayloads(of: "stall").filter { $0 == Data([1]) }.count, 1)
            return XCTAssertGreaterThanOrEqual(helpers.launchCount(of: "stall"), 2)
        }
        XCTFail("the fresh helper never answered")
    }

    func testALeaseReportsTheLossOfItsHelperOnce() {
        var limits = IsolatedLimits()
        limits.idleTime = 0.05
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle("fixture") { request, answer in answer(request.payload == Data([1]) ? .crash : .reply(request.payload)) }
        let service = IsolatedTransport(helper: .fixture, backend: helpers, limits: limits)
        let lost = expectation(description: "lost"), early = expectation(description: "ended lease")
        early.isInverted = true
        var ended: IsolatedLease? = service.lease { early.fulfill() }
        XCTAssertNotNil(ended)
        ended = nil
        let lease = service.lease { lost.fulfill() }
        XCTAssertEqual(outcome(service, .echo, Data([2])), .success(Data([2])))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(outcome(service, .echo, Data([3])), .success(Data([3])))
        XCTAssertEqual(helpers.launchCount(of: "fixture"), 1)
        XCTAssertEqual(outcome(service), .failure(.connectionLost))
        wait(for: [lost], timeout: 10)
        XCTAssertEqual(outcome(service, .echo, Data([4])), .success(Data([4])))
        wait(for: [early], timeout: 0.1)
        withExtendedLifetime(lease) {}
        XCTAssertEqual(helpers.launchCount(of: "fixture"), 2)
    }

    func testWhatAFinishedRequestHeldEndsOutsideTheLock() {
        let helpers = HeadlessIsolatedHelpers(), ended = expectation(description: "ended")
        helpers.handle("fixture") { _, _ in }
        let service = IsolatedTransport(helper: .fixture, backend: helpers)
        let useTheService = {
            let used = DispatchSemaphore(value: 0)
            DispatchQueue.global().async { _ = service.usage; used.signal() }
            XCTAssertEqual(used.wait(timeout: .now() + 5), .success)
            ended.fulfill()
        }
        let request = service.submit(.echo, message: IsolatedMessage(Data([1])), timeout: 60, priority: .user,
                                     progress: { [lease = IsolatedLease(onEnd: useTheService)] _ in withExtendedLifetime(lease) {} }) { _ in }
        request.cancel()
        wait(for: [ended], timeout: 10)
    }

    func testDroppingTheServiceFailsWhatIsPending() {
        let helpers = HeadlessIsolatedHelpers(), outcomes = Locked<[Outcome]>([]), done = expectation(description: "completed")
        helpers.handle("fixture") { _, _ in }
        var service: IsolatedService? = IsolatedTransport(helper: .fixture, backend: helpers)
        done.expectedFulfillmentCount = 2
        for _ in 0..<2 { service?.submit(.echo, payload: Data([1]), timeout: 1) { outcomes.add($0); done.fulfill() } }
        service = nil
        wait(for: [done], timeout: 10)
        XCTAssertEqual(outcomes.value, [.failure(.unavailable), .failure(.unavailable)])
    }

    func testRacingRepliesCancelsTimeoutsAndCrashesCompleteEachRequestOnce() {
        for concurrency in [1, 4] { race(IsolatedHelper(name: "fixture", operations: [.echo], maximumConcurrentRequests: concurrency)) }
    }

    private func race(_ helper: IsolatedHelper) {
        var limits = IsolatedLimits()
        limits.cancellationGrace = 0.002
        limits.relaunchDelay = 0.0005
        limits.maximumRelaunchDelay = 0.002
        limits.maximumRequests = 1000
        let helpers = HeadlessIsolatedHelpers(honorsCancellation: false)
        helpers.handle("fixture") { request, answer in
            let kind = request.payload[0] % 4
            DispatchQueue.global().asyncAfter(deadline: .now() + .microseconds(Int(request.payload[0]) * 4)) {
                if kind == 3 { answer(.crash) } else { answer(.reply(request.payload)) }
                answer(.reply(request.payload))
            }
        }
        let transport = IsolatedTransport(helper: helper, backend: helpers, limits: limits)
        let count = 400, outcomes = (0..<count).map { _ in Locked<[Outcome]>([]) }, done = expectation(description: "completed")
        done.expectedFulfillmentCount = count
        done.assertForOverFulfill = true
        DispatchQueue.concurrentPerform(iterations: count) { index in
            let payload = Data([UInt8(index % 251), UInt8(index / 251)])
            let handle = transport.submit(.echo, payload: payload, timeout: index % 5 == 0 ? 0.003 : 60) { outcomes[index].add($0); done.fulfill() }
            if index % 3 == 0 { DispatchQueue.global().asyncAfter(deadline: .now() + .microseconds(index * 20)) { handle.cancel(); handle.cancel() } }
        }
        wait(for: [done], timeout: 60)
        XCTAssertTrue(transport.usage == (0, 0))
        for (index, outcome) in outcomes.enumerated() {
            XCTAssertEqual(outcome.value.count, 1)
            if case let .success(reply)? = outcome.value.first { XCTAssertEqual(reply, Data([UInt8(index % 251), UInt8(index / 251)])) }
        }
        let received = helpers.receivedPayloads(of: "fixture")
        XCTAssertEqual(Set(received).count, received.count)
        helpers.handle("fixture") { request, answer in answer(.reply(request.payload)) }
        let fresh = IsolatedTransport(helper: helper, backend: helpers)
        XCTAssertEqual(outcome(fresh), .success(Data([1])))
    }
}
