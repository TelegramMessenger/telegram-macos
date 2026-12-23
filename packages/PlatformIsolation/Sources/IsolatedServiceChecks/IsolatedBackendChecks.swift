import Foundation
import IsolatedServiceFixtures
import PlatformServices

public final class IsolatedBackendChecks {
    public typealias Outcome = Result<Data, IsolatedServiceError>
    private typealias Golden = IsolatedGoldenFrames

    private final class Record<Value> {
        private let condition = NSCondition()
        private var values: [Value] = []
        func add(_ value: Value) {
            condition.lock()
            values.append(value)
            condition.broadcast()
            condition.unlock()
        }
        func wait(seconds: TimeInterval = 10, until isDone: ([Value]) -> Bool) -> [Value] {
            let limit = Date(timeIntervalSinceNow: seconds)
            condition.lock()
            defer { condition.unlock() }
            while !isDone(values), condition.wait(until: limit) {}
            return values
        }
    }

    public private(set) var failures: [String] = []
    private let backend: IsolatedBackend
    private let limits: IsolatedLimits
    private let blamesCrashes: Bool

    public init(_ backend: IsolatedBackend, startupTime: TimeInterval = 10, blamesCrashes: Bool = false) {
        self.backend = backend
        self.blamesCrashes = blamesCrashes
        var limits = IsolatedLimits()
        limits.startupTime = startupTime
        self.limits = limits
    }

    private func makeConcurrentService() -> IsolatedService {
        IsolatedTransport(helper: IsolatedFixture.concurrentHelper, backend: backend, limits: limits)
    }

    public func makeService(_ change: (inout IsolatedLimits) -> Void = { _ in }) -> IsolatedService {
        var limits = self.limits
        change(&limits)
        return IsolatedTransport(helper: IsolatedFixture.helper, backend: backend, limits: limits)
    }

    public func expect(_ isTrue: Bool, _ message: String) { if !isTrue { failures.append(message) } }

    public func outcome(_ service: IsolatedService, _ operation: IsolatedOperationID = .echo, _ payload: Data = Data([1]), timeout: TimeInterval = 25) -> Outcome? {
        let record = Record<Outcome>()
        service.submit(operation, payload: payload, timeout: timeout, completion: record.add)
        return record.wait(seconds: 30) { !$0.isEmpty }.first
    }

    public func value(_ service: IsolatedService, _ operation: IsolatedOperationID, _ text: String = "-") -> Int32? {
        guard case let .success(reply)? = outcome(service, operation, Data(text.utf8)) else { return nil }
        return IsolatedFixture.value(reply)
    }

    public func runAll() -> [String] {
        goldenBytes()
        framesOutOfOrder()
        repliesAndRefusals()
        crash()
        brokenChannel()
        stall()
        cancel()
        idle()
        race()
        concurrency()
        concurrentCrash()
        concurrentCancel()
        priorities()
        return failures
    }

    public func goldenBytes() {
        let record = Record<IsolatedConnectionEvent>()
        guard let connection = try? backend.launch(IsolatedFixture.helper, events: record.add) else { return expect(false, "golden: launch") }
        var expected = Data()
        func exchange(_ frames: [Data], _ reply: Data, _ name: String) {
            frames.forEach(connection.send)
            expected.append(reply)
            let received = Self.bytes(record.wait { Self.bytes($0).count >= expected.count || Self.isClosed($0) })
            expect(received == expected, "golden: \(name)")
        }
        exchange([Golden.start], Golden.ready, "ready")
        exchange([Golden.request], Golden.reply, "reply")
        exchange([Golden.secondRequest], Golden.malformedInput, "failure")
        exchange([Golden.thirdRequest, Golden.cancel], Golden.cancelled, "cancel")
        connection.terminate()
        connection.terminate()
        connection.send(Golden.cancel)
    }

    public func framesOutOfOrder() {
        for (name, frames) in [("request first", [Golden.request]), ("second start", [Golden.start, Golden.start]), ("excess length", [Golden.start, Golden.excessLength]),
                               ("unknown version", [Golden.start, Golden.unknownVersion])] {
            let record = Record<IsolatedConnectionEvent>()
            guard let connection = try? backend.launch(IsolatedFixture.helper, events: record.add) else { return expect(false, "order: launch") }
            for (index, frame) in frames.enumerated() {
                connection.send(frame)
                if index == 0, frames.count > 1 { _ = record.wait { !$0.isEmpty } }
            }
            expect(Self.isClosed(record.wait(until: Self.isClosed)), "order: \(name) left the helper running")
            connection.terminate()
        }
    }

    public func repliesAndRefusals() {
        let service = makeService(), large = Data((0..<IsolatedFixture.largeReplyBytes).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        expect(outcome(service) == .success(Data([1])), "echo")
        expect(outcome(service, IsolatedFixture.large, large) == .success(large), "large reply")
        expect(outcome(service, .echo, Data(count: 4097)) == .failure(.invalidRequest), "oversized request")
        expect(outcome(service, IsolatedOperationID(rawValue: 99)) == .failure(.unsupportedOperation), "unknown operation")
        expect(outcome(service) == .success(Data([1])), "echo after refusals")
    }

    public func crash() {
        let service = makeService(), record = Record<(Int, Outcome)>()
        expect(outcome(service) == .success(Data([1])), "crash: warm up")
        service.submit(IsolatedFixture.crash, payload: Data([1]), timeout: 20) { record.add((0, $0)) }
        service.submit(.echo, payload: Data([2]), timeout: 20) { record.add((1, $0)) }
        let results = record.wait(seconds: 25) { $0.count == 2 }
        expect(results.filter { $0.0 == 0 }.map(\.1) == [.failure(.connectionLost)], "crash: \(results)")
        expect(results.filter { $0.0 == 1 }.map(\.1) == [.success(Data([2]))], "crash: the next request \(results)")
    }

    public func brokenChannel() {
        let record = Record<IsolatedConnectionEvent>()
        guard let connection = try? backend.launch(IsolatedFixture.helper, events: record.add) else { return expect(false, "broken: launch") }
        connection.send(Golden.start)
        _ = record.wait { !$0.isEmpty }
        connection.send(Golden.unknownVersion)
        for _ in 0..<4 { connection.send(Data(count: 4 << 20)) }
        let events = record.wait(until: Self.isClosed)
        expect(events.filter { Self.isClosed([$0]) }.count == 1, "broken: \(events.count) events")
        connection.terminate()
    }

    public func stall() {
        let service = makeService()
        var result = outcome(service, IsolatedFixture.stall)
        expect(result == .failure(.timeLimitExceeded), "stall: \(String(describing: result))")
        expect(outcome(service) == .success(Data([1])), "stall: the next request")
        result = outcome(service, IsolatedFixture.stall, timeout: 0.2)
        expect(result == .failure(.deadlineExceeded), "timeout: \(String(describing: result))")
        expect(outcome(service) == .success(Data([1])), "timeout: the next request")
    }

    public func cancel() {
        let service = makeService(), record = Record<Outcome>()
        expect(outcome(service) == .success(Data([1])), "cancel: warm up")
        let handle = service.submit(IsolatedFixture.spin, payload: Data([1]), timeout: 20, completion: record.add)
        Thread.sleep(forTimeInterval: 0.1)
        handle.cancel()
        handle.cancel()
        expect(outcome(service) == .success(Data([1])), "cancel: the next request")
        expect(record.wait { !$0.isEmpty } == [.failure(.cancelled)], "cancel")
    }

    public func idle() {
        let service = makeService { $0.idleTime = 0.05 }
        expect(outcome(service) == .success(Data([1])), "idle: first")
        Thread.sleep(forTimeInterval: 0.3)
        expect(outcome(service) == .success(Data([1])), "idle: after a stop")
    }

    public func race() {
        let count = 60, record = Record<(Int, Outcome)>()
        let service = makeService {
            $0.maximumRequests = count
            $0.relaunchDelay = 0.01
            $0.maximumRelaunchDelay = 0.05
            $0.cancellationGrace = 0.05
        }
        DispatchQueue.concurrentPerform(iterations: count) { index in
            let operation = index % 10 == 9 ? IsolatedFixture.crash : index % 15 == 7 ? IsolatedFixture.stall : .echo
            let handle = service.submit(operation, payload: Data([UInt8(index)]), timeout: 25) { record.add((index, $0)) }
            if index % 3 == 1 { DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(index * 7)) { handle.cancel() } }
        }
        let results = record.wait(seconds: 30) { $0.count >= count }
        expect(results.count == count && Set(results.map(\.0)).count == count, "race: \(results.count) completions")
        for (index, result) in results { if case let .success(reply) = result { expect(reply == Data([UInt8(index)]), "race: reply \(index)") } }
        expect(results.contains { if case .success = $0.1 { return true } else { return false } }, "race: nothing succeeded")
        expect(outcome(service) == .success(Data([1])), "race: the next request")
    }

    private func pause(_ service: IsolatedService, _ milliseconds: Int, _ priority: IsolatedRequestPriority = .user,
                       _ completion: @escaping (Outcome) -> Void) -> IsolatedRequestHandle {
        service.submit(IsolatedFixture.pause, payload: Data(String(milliseconds).utf8), timeout: 25, priority: priority, completion: completion)
    }

    public func concurrency() {
        let service = makeConcurrentService(), record = Record<Outcome>()
        expect(outcome(service) == .success(Data([1])), "concurrency: warm up")
        let started = Date()
        for _ in 0..<4 { _ = pause(service, 500, .user, record.add) }
        let results = record.wait { $0.count == 4 }, seconds = Date().timeIntervalSince(started)
        expect(results == Array(repeating: .success(Data(count: 4)), count: 4), "concurrency: \(results)")
        expect(seconds < 1.5, "concurrency: four pauses of 0.5 s took \(seconds) s")
    }

    public func concurrentCrash() {
        let service = makeConcurrentService(), record = Record<(Int, Outcome)>()
        expect(outcome(service) == .success(Data([1])), "concurrent crash: warm up")
        for index in 0..<3 { _ = pause(service, 3000, .user) { record.add((index, $0)) } }
        service.submit(IsolatedFixture.crash, payload: Data([1]), timeout: 20, priority: .user) { record.add((3, $0)) }
        for index in 4..<6 { service.submit(.echo, payload: Data([UInt8(index)]), timeout: 20, priority: .user) { record.add((index, $0)) } }
        let results = record.wait(seconds: 25) { $0.count == 6 }
        for (index, result) in results {
            expect(result == (index < 4 ? .failure(index == 3 && blamesCrashes ? .crashed : .connectionLost) : .success(Data([UInt8(index)]))), "concurrent crash: request \(index) \(result)")
        }
        expect(results.count == 6, "concurrent crash: \(results.count) completions")
    }

    public func concurrentCancel() {
        let service = makeConcurrentService(), cancelled = Record<Outcome>(), other = Record<Outcome>()
        expect(outcome(service) == .success(Data([1])), "concurrent cancel: warm up")
        let handle = pause(service, 2000, .user, cancelled.add)
        _ = pause(service, 1000, .user, other.add)
        handle.cancel()
        expect(cancelled.wait { !$0.isEmpty } == [.failure(.cancelled)], "concurrent cancel")
        expect(other.wait { !$0.isEmpty } == [.success(Data(count: 4))], "concurrent cancel: the other request")
        expect(outcome(service) == .success(Data([1])), "concurrent cancel: the next request")
    }

    public func priorities() {
        let service = makeConcurrentService(), background = Record<Outcome>()
        expect(outcome(service) == .success(Data([1])), "priority: warm up")
        for _ in 0..<9 { _ = pause(service, 700, .background, background.add) }
        let started = Date(), user = Record<Outcome>()
        service.submit(.echo, payload: Data([5]), timeout: 20, priority: .user, completion: user.add)
        expect(user.wait { !$0.isEmpty } == [.success(Data([5]))], "priority: the user request")
        let seconds = Date().timeIntervalSince(started)
        expect(seconds < 0.5, "priority: the user request waited \(seconds) s")
        expect(background.wait { $0.count == 9 } == Array(repeating: .success(Data(count: 4)), count: 9), "priority: the background requests")
    }

    private static func bytes(_ events: [IsolatedConnectionEvent]) -> Data {
        events.reduce(Data()) { if case let .received(bytes) = $1 { return $0 + bytes } else { return $0 } }
    }

    private static func isClosed(_ events: [IsolatedConnectionEvent]) -> Bool {
        events.contains { if case .closed = $0 { return true } else { return false } }
    }
}
