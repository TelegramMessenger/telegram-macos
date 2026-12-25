import PlatformServices
import PlatformWindows
import XCTest

final class WindowsUserVerificationTests: XCTestCase {
    private final class Prompt: PlatformObservation {
        let onCancel: () -> Void
        init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
        func cancel() { onCancel() }
    }

    private final class FakeHost: WindowsHelloHost {
        var state = WindowsHelloState(availability: 0, present: .fingerprint, enrolled: .fingerprint)
        var holdsState = false
        var stateReplies: [(WindowsHelloState) -> Void] = []
        var messages: [String] = []
        var replies: [(Int32) -> Void] = []
        var closed: [Int] = []
        var immediateResult: Int32?
        var onRequest: (() -> Void)?
        var onCancel: (() -> Void)?

        func readState(reply: @escaping (WindowsHelloState) -> Void) {
            if holdsState { stateReplies.append(reply) } else { reply(state) }
        }

        func requestVerification(message: String, reply: @escaping (Int32) -> Void) -> PlatformObservation {
            let id = messages.count
            messages.append(message)
            replies.append(reply)
            onRequest?()
            if let result = immediateResult { reply(result) }
            return Prompt { [weak self] in
                self?.onCancel?()
                self?.closed.append(id)
            }
        }
    }

    private enum Outcome: Equatable {
        case success, failure(PlatformUserVerificationError)
    }

    private let host = FakeHost()
    private var outcomes: [String: [Outcome]] = [:]
    private lazy var verification = WindowsUserVerification(host: host, onMain: { $0() })

    private func verify(_ method: PlatformUserVerificationMethod = .deviceOwner, _ name: String = "a") -> PlatformObservation {
        verification.verify(method, reason: name) { [unowned self] result in
            switch result {
            case .success: self.outcomes[name, default: []].append(.success)
            case let .failure(error): self.outcomes[name, default: []].append(.failure(error))
            }
        }
    }

    func testValuesMatchWindows() {
        XCTAssertEqual([WindowsHelloAvailability.available, .deviceNotPresent, .notConfiguredForUser, .disabledByPolicy, .deviceBusy].map(\.rawValue), [0, 1, 2, 3, 4])
        XCTAssertEqual([WindowsHelloResult.verified, .deviceNotPresent, .notConfiguredForUser, .disabledByPolicy, .deviceBusy, .retriesExhausted, .canceled].map(\.rawValue), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertEqual([WindowsBiometricFactors.face, .fingerprint, .iris].map(\.rawValue), [2, 8, 16])
    }

    func testBiometryNeedsAnEnrolledSensorAndWindowsHello() {
        let cases: [(Int32, WindowsBiometricFactors, WindowsBiometricFactors, PlatformBiometry)] = [
            (0, .fingerprint, .fingerprint, PlatformBiometry(kind: .fingerprint, isAvailable: true)),
            (0, [.fingerprint, .face], .fingerprint, PlatformBiometry(kind: .fingerprint, isAvailable: true)),
            (0, [.fingerprint, .face], [.fingerprint, .face], PlatformBiometry(kind: .face, isAvailable: true)),
            (0, .iris, .iris, PlatformBiometry(kind: nil, isAvailable: true)),
            (0, .fingerprint, [], PlatformBiometry(kind: .fingerprint, isAvailable: false)),
            (0, .face, .fingerprint, PlatformBiometry(kind: .face, isAvailable: false)),
            (0, WindowsBiometricFactors(rawValue: 4), WindowsBiometricFactors(rawValue: 4), .none),
            (0, [], .fingerprint, .none),
            (3, .fingerprint, .fingerprint, PlatformBiometry(kind: .fingerprint, isAvailable: false)),
            (9, .fingerprint, .fingerprint, PlatformBiometry(kind: .fingerprint, isAvailable: false)),
        ]
        for (availability, present, enrolled, expected) in cases {
            host.state = WindowsHelloState(availability: availability, present: present, enrolled: enrolled)
            _ = verification.biometry
            XCTAssertEqual(verification.biometry, expected, "\(availability) \(present) \(enrolled)")
        }
    }

    func testThePinOfWindowsHelloIsEnoughToAskTheUser() {
        host.holdsState = true
        XCTAssertTrue(verification.isAvailable)
        host.holdsState = false
        host.stateReplies.removeFirst()(host.state)
        for (availability, expected) in [(0, true), (1, false), (2, false), (3, false), (4, false), (9, false)] as [(Int32, Bool)] {
            host.state = WindowsHelloState(availability: availability, present: [], enrolled: [])
            _ = verification.isAvailable
            XCTAssertEqual(verification.isAvailable, expected, "\(availability)")
            XCTAssertEqual(verification.biometry, .none)
        }
    }

    func testBiometryIsReadOnceAtATime() {
        host.holdsState = true
        XCTAssertEqual(verification.biometry, .none)
        XCTAssertEqual(verification.biometry, .none)
        XCTAssertEqual(host.stateReplies.count, 1)
        host.stateReplies.removeFirst()(host.state)
        XCTAssertEqual(verification.biometry, PlatformBiometry(kind: .fingerprint, isAvailable: true))
        XCTAssertEqual(host.stateReplies.count, 1)
    }

    func testOnlyVerifiedIsASuccess() {
        let expected: [(Int32, Outcome)] = [(0, .success), (1, .failure(.unavailable)), (2, .failure(.unavailable)), (3, .failure(.unavailable)), (4, .failure(.unavailable)),
                                            (5, .failure(.failed)), (6, .failure(.cancelled)), (7, .failure(.failed)), (-1, .failure(.failed))]
        for (index, (code, outcome)) in expected.enumerated() {
            let request = verify(.biometrics, "\(code)")
            host.replies[index](code)
            XCTAssertEqual(outcomes["\(code)"], [outcome])
            request.cancel()
        }
        XCTAssertEqual(outcomes.count, expected.count)
    }

    func testOnlyTheFirstAnswerCounts() {
        let request = verify()
        host.replies[0](5)
        host.replies[0](0)
        XCTAssertEqual(outcomes["a"], [.failure(.failed)])
        request.cancel()
    }

    func testBiometricsNeedAnEnrolledSensorButTheDeviceOwnerDoesNot() {
        host.state = WindowsHelloState(availability: 0, present: .fingerprint, enrolled: [])
        let biometrics = verify(.biometrics, "finger")
        XCTAssertEqual(outcomes["finger"], [.failure(.unavailable)])
        XCTAssertTrue(host.messages.isEmpty)
        let owner = verify(.deviceOwner, "pin")
        host.replies[0](0)
        XCTAssertEqual(outcomes["pin"], [.success])
        [biometrics, owner].forEach { $0.cancel() }
    }

    func testACancelledPromptIsClosedAndCanNotSucceed() {
        let request = verify()
        request.cancel()
        XCTAssertEqual(host.closed, [0])
        host.replies[0](0)
        XCTAssertTrue(outcomes.isEmpty)
    }

    func testDroppingTheObservationCancels() {
        var request: PlatformObservation? = verify()
        XCTAssertNotNil(request)
        request = nil
        XCTAssertEqual(host.closed, [0])
        let next = verify(.deviceOwner, "next")
        XCTAssertEqual(host.messages, ["a", "next"])
        host.replies[0](0)
        XCTAssertTrue(outcomes.isEmpty)
        next.cancel()
    }

    func testCancellingBeforeTheStateArrivesShowsNoPrompt() {
        _ = verification.biometry
        host.holdsState = true
        let request = verify(.biometrics)
        request.cancel()
        XCTAssertTrue(host.messages.isEmpty)
        let next = verify(.deviceOwner, "next")
        XCTAssertEqual(host.messages, ["next"])
        host.stateReplies.removeFirst()(host.state)
        XCTAssertEqual(host.messages, ["next"])
        next.cancel()
    }

    func testANewRequestWaitsForThePreviousPrompt() throws {
        let first = verify(.deviceOwner, "first")
        let second = verify(.deviceOwner, "second")
        let third = verify(.deviceOwner, "third")
        second.cancel()
        XCTAssertEqual(host.messages, ["first"])
        first.cancel()
        XCTAssertEqual(host.closed, [0])
        XCTAssertEqual(host.messages, ["first", "third"])
        host.replies[0](0)
        host.replies[0](0)
        XCTAssertTrue(outcomes.isEmpty)
        try XCTUnwrap(host.replies.dropFirst().first)(0)
        XCTAssertEqual(outcomes, ["third": [.success]])
        third.cancel()
        XCTAssertEqual(host.closed, [0, 1])
    }

    func testCancellingDuringTheHostCallWaitsForTheReturnedPrompt() throws {
        _ = verification.biometry
        host.holdsState = true
        let first = verify(.biometrics, "first")
        let next = verify(.deviceOwner, "next")
        host.onRequest = {
            self.host.onRequest = nil
            first.cancel()
            XCTAssertEqual(self.host.messages, ["first"])
        }
        host.onCancel = {
            self.host.onCancel = nil
            self.host.replies[0](0)
            XCTAssertEqual(self.host.messages, ["first"])
        }
        host.stateReplies.removeFirst()(host.state)
        XCTAssertEqual(host.closed, [0])
        XCTAssertEqual(host.messages, ["first", "next"])
        XCTAssertTrue(outcomes.isEmpty)
        try XCTUnwrap(host.replies.dropFirst().first)(4)
        XCTAssertEqual(outcomes, ["next": [.failure(.unavailable)]])
        next.cancel()
        XCTAssertEqual(host.closed, [0, 1])
    }

    func testCancellingBeforeTheMainQueueRunsSkipsThePrompt() {
        var pending: [() -> Void] = []
        let service = WindowsUserVerification(host: host, onMain: { pending.append($0) })
        let first = service.verify(.deviceOwner, reason: "first") { _ in XCTFail() }
        let next = service.verify(.deviceOwner, reason: "next") { _ in XCTFail() }
        first.cancel()
        while !pending.isEmpty { pending.removeFirst()() }
        XCTAssertEqual(host.messages, ["next"])
        next.cancel()
        XCTAssertEqual(host.closed, [0])
    }

    func testAnAnswerBeforeTheCallReturnsClosesThePrompt() {
        host.immediateResult = 1
        let first = verify(.deviceOwner, "first")
        let second = verify(.deviceOwner, "second")
        XCTAssertEqual(outcomes, ["first": [.failure(.unavailable)], "second": [.failure(.unavailable)]])
        XCTAssertEqual(host.closed, [0, 1])
        [first, second].forEach { $0.cancel() }
    }

    func testTheReasonIsShownWithoutNullCharacters() {
        let request = verification.verify(.deviceOwner, reason: "Un\0lock") { _ in }
        XCTAssertEqual(host.messages, ["Unlock"])
        request.cancel()
    }

    func testTheResultIsDeliveredOnTheMainQueueUnlessCancelled() {
        var pending: [() -> Void] = []
        let verification = WindowsUserVerification(host: host, onMain: { pending.append($0) })
        var count = 0
        let request = verification.verify(.deviceOwner, reason: "") { _ in count += 1 }
        XCTAssertTrue(host.messages.isEmpty)
        pending.removeFirst()()
        host.replies[0](0)
        XCTAssertEqual([pending.count, count], [1, 0])
        request.cancel()
        pending.removeFirst()()
        XCTAssertEqual(count, 0)
    }
}
