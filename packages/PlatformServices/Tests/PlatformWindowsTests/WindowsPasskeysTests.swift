import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsPasskeysTests: XCTestCase {
    private final class FakeWindow: PlatformWindow {
        let isKeyWindow = true
        let canBecomeKey = true
        let windowNumber = 7
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation: CGPoint = .zero
        let frame: CGRect = .zero
        let isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private final class FakeHost: WindowsPasskeyHost {
        var isSupported = true
        var signsIn = true
        var queries: [WindowsAssertionQuery] = []
        var windows: [Int] = []
        var replies: [(WindowsAssertion?) -> Void] = []
        var closed: [Int] = []
        var immediateReply: WindowsAssertion?
        var registrations: [WindowsRegistrationQuery] = []
        var registrationReplies: [(Result<WindowsRegistration, WindowsPasskeyFailure>) -> Void] = []
        var closedRegistrations: [Int] = []

        func getAssertion(_ query: WindowsAssertionQuery, for window: PlatformWindow, reply: @escaping (WindowsAssertion?) -> Void) -> PlatformObservation {
            let id = queries.count
            queries.append(query)
            windows.append(window.windowNumber)
            replies.append(reply)
            if let assertion = immediateReply { reply(assertion) }
            return PlatformBlockObservation { [weak self] in self?.closed.append(id) }
        }

        func makeCredential(_ query: WindowsRegistrationQuery, for window: PlatformWindow, reply: @escaping (Result<WindowsRegistration, WindowsPasskeyFailure>) -> Void) -> PlatformObservation {
            let id = registrations.count
            registrations.append(query)
            windows.append(window.windowNumber)
            registrationReplies.append(reply)
            return PlatformBlockObservation { [weak self] in self?.closedRegistrations.append(id) }
        }
    }

    private let host = FakeHost()
    private let window = FakeWindow()
    private var results: [String: [PlatformPasskeyAssertion?]] = [:]
    private var registered: [String: [Result<PlatformPasskeyRegistration, PlatformPasskeyError>]] = [:]
    private var observations: [PlatformObservation] = []
    private lazy var passkeys = WindowsPasskeys(host: host, onMain: { $0() })

    private func assertion(credentialID: Data = Data([1]), authenticatorData: Data = Data(count: 37), signature: Data = Data([2]), userID: Data = Data("2:42".utf8)) -> WindowsAssertion {
        WindowsAssertion(credentialID: credentialID, authenticatorData: authenticatorData, signature: signature, userID: userID)
    }

    private func ask(_ name: String = "a", relyingParty: String = "telegram.org", challenge: Data = Data([0xfb, 0xff, 0xfe, 0x01]), anchor: PlatformWindow? = nil) {
        passkeys.assert(relyingParty: relyingParty, challenge: challenge, anchor: anchor ?? window) { [unowned self] in self.results[name, default: []].append($0) }
    }

    private func request(relyingParty: String = "telegram.org", challenge: Data = Data([0xfb, 0xff, 0xfe, 0x01]), userName: String = "Anna", userID: Data = Data("2:42".utf8), algorithms: [Int] = [-7, -257]) -> PlatformPasskeyRegistrationRequest {
        PlatformPasskeyRegistrationRequest(relyingParty: relyingParty, challenge: challenge, userName: userName, userID: userID, algorithms: algorithms)
    }

    private func credential(_ id: Data = Data([1, 2, 3])) -> WindowsRegistration {
        WindowsRegistration(credentialID: id, attestation: Data([9]) + id + Data([8]))
    }

    @discardableResult
    private func register(_ name: String = "a", _ request: PlatformPasskeyRegistrationRequest? = nil) -> PlatformObservation {
        let observation = passkeys.register(request ?? self.request(), anchor: window) { [unowned self] in self.registered[name, default: []].append($0) }
        observations.append(observation)
        return observation
    }

    func testTheClientDataIsBuiltForWindows() {
        ask()
        XCTAssertEqual(host.queries.map { String(decoding: $0.clientDataJSON, as: UTF8.self) },
                       [#"{"type":"webauthn.get","challenge":"-__-AQ","origin":"https://telegram.org","crossOrigin":false}"#])
        XCTAssertEqual(host.queries.map(\.relyingParty), ["telegram.org"])
        XCTAssertEqual(host.queries.map(\.hashAlgorithm), ["SHA-256"])
        XCTAssertEqual(host.queries.map(\.userVerification), [2])
        XCTAssertEqual(host.queries.map(\.timeoutMilliseconds), [60_000])
        XCTAssertEqual(host.windows, [7])
    }

    func testTheAssertionCarriesTheSignedClientData() {
        ask()
        host.replies[0](assertion())
        XCTAssertEqual(results["a"], [PlatformPasskeyAssertion(credentialID: Data([1]), clientDataJSON: host.queries[0].clientDataJSON, authenticatorData: Data(count: 37), signature: Data([2]), userID: Data("2:42".utf8))])
        XCTAssertEqual(host.closed, [0])
    }

    func testOnlyTelegramIsAccepted() {
        let others = ["", "telegram.org.", "Telegram.org", "a.telegram.org", "telegram.org:80", "telegram.org/", "localhost", "example.org", "a\",\"b", "телеграм.рф"]
        for name in others { ask(name, relyingParty: name) }
        XCTAssertTrue(host.queries.isEmpty)
        for name in others { XCTAssertEqual(results[name], [nil], name) }
        ask()
        XCTAssertEqual(host.queries.map(\.relyingParty), ["telegram.org"])
    }

    func testNothingIsAskedWithoutAChallengeAWindowOrWindowsSupport() {
        ask("challenge", challenge: Data())
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: nil) { [unowned self] in self.results["window", default: []].append($0) }
        host.isSupported = false
        ask("support")
        XCTAssertTrue(host.queries.isEmpty)
        XCTAssertEqual(results, ["challenge": [nil], "window": [nil], "support": [nil]])
    }

    func testAnIncompleteAnswerIsNotAnAssertion() {
        let broken = [nil, assertion(credentialID: Data()), assertion(authenticatorData: Data(count: 36)), assertion(signature: Data()), assertion(userID: Data()), assertion(userID: Data(count: 65))]
        for (index, reply) in broken.enumerated() {
            ask("\(index)")
            host.replies[index](reply)
            XCTAssertEqual(results["\(index)"], [nil])
        }
    }

    func testOnlyTheFirstAnswerCounts() {
        ask()
        host.replies[0](nil)
        host.replies[0](assertion())
        XCTAssertEqual(results["a"], [nil])
    }

    func testANewRequestCancelsTheOpenOneAndWaitsForItToEnd() {
        ask("first")
        ask("second")
        ask("third")
        XCTAssertEqual(host.closed, [0])
        XCTAssertEqual(host.queries.count, 1)
        XCTAssertEqual(results, ["first": [nil], "second": [nil]])
        host.replies[0](assertion())
        XCTAssertEqual(host.queries.count, 2)
        XCTAssertEqual(results, ["first": [nil], "second": [nil]])
        host.replies[1](assertion())
        XCTAssertEqual(results["third"]?.count, 1)
        XCTAssertNotNil(results["third"]?[0])
    }

    func testAnAnswerBeforeTheCallReturnsStillEndsTheRequest() {
        host.immediateReply = assertion()
        ask("first")
        ask("second")
        XCTAssertEqual(host.closed, [0, 1])
        XCTAssertEqual(results.values.map(\.count), [1, 1])
    }

    func testAWindowClosedBeforeTheRequestStartsEndsIt() {
        var pending: [() -> Void] = []
        let passkeys = WindowsPasskeys(host: host, onMain: { pending.append($0) })
        var results: [PlatformPasskeyAssertion?] = []
        var window: FakeWindow? = FakeWindow()
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: window) { results.append($0) }
        window = nil
        XCTAssertNil(window)
        while !pending.isEmpty { pending.removeFirst()() }
        XCTAssertTrue(host.queries.isEmpty)
        XCTAssertEqual(results, [nil])
    }

    func testTheResultIsDeliveredOnTheMainQueue() {
        var pending: [() -> Void] = []
        let passkeys = WindowsPasskeys(host: host, onMain: { pending.append($0) })
        var count = 0
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: window) { _ in count += 1 }
        XCTAssertTrue(host.queries.isEmpty)
        pending.removeFirst()()
        host.replies[0](assertion())
        XCTAssertEqual([pending.count, count], [1, 0])
        pending.removeFirst()()
        XCTAssertEqual(count, 1)
    }

    func testANewPasskeyIsAskedForAsTelegramWantsIt() {
        register()
        XCTAssertEqual(host.registrations.map { String(decoding: $0.clientDataJSON, as: UTF8.self) },
                       [#"{"type":"webauthn.create","challenge":"-__-AQ","origin":"https://telegram.org","crossOrigin":false}"#])
        XCTAssertEqual(host.registrations.map(\.relyingParty), ["telegram.org"])
        XCTAssertEqual(host.registrations.map(\.hashAlgorithm), ["SHA-256"])
        XCTAssertEqual(host.registrations.map(\.userID), [Data("2:42".utf8)])
        XCTAssertEqual(host.registrations.map(\.userName), ["Anna"])
        XCTAssertEqual(host.registrations.map(\.requiresResidentKey), [true])
        XCTAssertEqual(host.registrations.map { [$0.userVerification, $0.attestation, $0.timeoutMilliseconds] }, [[2, 1, 120_000]])
        XCTAssertEqual(host.windows, [7])
        XCTAssertTrue(registered.isEmpty)
    }

    func testANewPasskeyCarriesTheSignedClientData() {
        register()
        host.registrationReplies[0](.success(credential()))
        XCTAssertEqual(registered["a"], [.success(PlatformPasskeyRegistration(credentialID: Data([1, 2, 3]), clientDataJSON: host.registrations[0].clientDataJSON, attestation: Data([9, 1, 2, 3, 8])))])
        XCTAssertEqual(host.closedRegistrations, [0])
    }

    func testOnlyAlgorithmsOfTheServerAreOffered() {
        let cases: [([Int], [Int32])] = [([], [-7, -257]), ([-257, -7], [-257, -7]), ([-7], [-7]), ([-8, -7, -7, 5, .max, .min], [-7]), ([-39, -35], [-39, -35])]
        for (accepted, offered) in cases {
            register("\(accepted)", request(algorithms: accepted))
            XCTAssertEqual(host.registrations.last?.algorithms, offered)
            host.registrationReplies.last?(.success(credential()))
        }
        XCTAssertEqual(host.registrations.count, cases.count)
        register("unknown", request(algorithms: [-8, .min]))
        XCTAssertEqual(host.registrations.count, cases.count)
        XCTAssertEqual(registered["unknown"], [.failure(.failed)])
    }

    func testTheNameInTheWindowsDialogIsClean() {
        let names = ["Anna\0Eve": "AnnaEve", "Anna\r\n\tB": "Anna B", "": "telegram.org", "\u{1}\u{7f}": "telegram.org", String(repeating: "\u{442}", count: 200): String(repeating: "\u{442}", count: 128)]
        for (name, shown) in names {
            register(name, request(userName: name))
            XCTAssertEqual(host.registrations.last?.userName, shown)
            host.registrationReplies.last?(.success(credential()))
        }
    }

    func testNoPasskeyIsCreatedFromAnIncompleteRequest() {
        register("challenge", request(challenge: Data()))
        register("no user", request(userID: Data()))
        register("long user", request(userID: Data(count: 65)))
        host.isSupported = false
        register("support")
        XCTAssertTrue(host.registrations.isEmpty)
        XCTAssertEqual(registered, ["challenge": [.failure(.failed)], "no user": [.failure(.failed)], "long user": [.failure(.failed)], "support": [.failure(.failed)]])
    }

    func testPasskeysOfOtherDomainsAreNeverTouched() {
        for name in ["example.com", "web.telegram.org", "telegram.org.example.com", "Telegram.org"] {
            ask(name, relyingParty: name)
            register(name, request(relyingParty: name))
            XCTAssertEqual(results[name], [nil], name)
            XCTAssertEqual(registered[name], [.failure(.failed)], name)
        }
        XCTAssertTrue(host.queries.isEmpty)
        XCTAssertTrue(host.registrations.isEmpty)
    }

    func testARefusedDomainLeavesTheOpenRequestAlone() {
        register("open")
        ask("other", relyingParty: "example.com")
        register("another", request(relyingParty: "example.com"))
        XCTAssertTrue(host.closedRegistrations.isEmpty)
        host.registrationReplies[0](.success(credential()))
        XCTAssertNotNil(try registered["open"]?.first?.get())
    }

    func testAnIncompleteCredentialIsNotAPasskey() {
        let long = Data(repeating: 1, count: 1024)
        let broken = [WindowsRegistration(credentialID: Data(), attestation: Data([1])), WindowsRegistration(credentialID: Data([1, 2]), attestation: Data()), WindowsRegistration(credentialID: Data([1, 2]), attestation: Data([2, 1])),
                      WindowsRegistration(credentialID: long, attestation: long), WindowsRegistration(credentialID: Data([1]), attestation: Data(repeating: 1, count: 64 << 10 + 1))]
        for (index, answer) in broken.enumerated() {
            register("\(index)")
            host.registrationReplies[index](.success(answer))
            XCTAssertEqual(registered["\(index)"], [.failure(.failed)], "\(index)")
        }
        register("longest")
        host.registrationReplies[broken.count](.success(credential(Data(repeating: 1, count: 1023))))
        XCTAssertNotNil(try registered["longest"]?.first?.get())
    }

    func testAClosedDialogIsNotAnError() {
        let statuses: [(UInt32, PlatformPasskeyError)] = [(0x8009_0036, .cancelled), (0x8007_04C7, .cancelled), (0x8007_05B4, .failed), (0x8009_000F, .failed), (0x8009_0029, .failed), (0x8000_4005, .failed), (0, .failed)]
        for (index, (status, error)) in statuses.enumerated() {
            register("\(index)")
            host.registrationReplies[index](.failure(WindowsPasskeyFailure(status: Int32(bitPattern: status))))
            XCTAssertEqual(registered["\(index)"], [.failure(error)], String(status, radix: 16))
        }
    }

    func testCancellingARegistrationClosesTheDialogAndAnswersOnce() {
        let registration = register()
        registration.cancel()
        registration.cancel()
        XCTAssertEqual(host.closedRegistrations, [0])
        XCTAssertEqual(registered["a"], [.failure(.cancelled)])
        host.registrationReplies[0](.success(credential()))
        XCTAssertEqual(registered["a"], [.failure(.cancelled)])
    }

    func testSignInAndRegistrationNeverShowTwoDialogs() {
        ask("sign in")
        register("registration")
        XCTAssertEqual([host.closed, host.closedRegistrations], [[0], []])
        XCTAssertTrue(host.registrations.isEmpty)
        XCTAssertEqual(results["sign in"], [nil])
        host.replies[0](nil)
        XCTAssertEqual(host.registrations.count, 1)
        ask("again")
        XCTAssertEqual(registered["registration"], [.failure(.cancelled)])
        XCTAssertEqual(host.queries.count, 1)
        host.registrationReplies[0](.failure(WindowsPasskeyFailure(status: Int32(bitPattern: 0x8009_0036))))
        XCTAssertEqual(host.queries.count, 2)
        host.replies[1](assertion())
        XCTAssertNotNil(results["again"]?[0])
    }

    func testARegistrationWhoseWindowIsGoneIsCancelled() {
        var pending: [() -> Void] = []
        let passkeys = WindowsPasskeys(host: host, onMain: { pending.append($0) })
        var results: [Result<PlatformPasskeyRegistration, PlatformPasskeyError>] = []
        var window: FakeWindow? = FakeWindow()
        observations.append(passkeys.register(request(), anchor: window!) { results.append($0) })
        window = nil
        while !pending.isEmpty { pending.removeFirst()() }
        XCTAssertTrue(host.registrations.isEmpty)
        XCTAssertEqual(results, [.failure(.cancelled)])
    }

    func testAHostThatOnlySignsInFailsToRegister() {
        final class SignInHost: WindowsPasskeyHost {
            let isSupported = true
            func getAssertion(_ query: WindowsAssertionQuery, for window: PlatformWindow, reply: @escaping (WindowsAssertion?) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        }
        let passkeys = WindowsPasskeys(host: SignInHost(), onMain: { $0() })
        var results: [Result<PlatformPasskeyRegistration, PlatformPasskeyError>] = []
        for _ in 0 ..< 2 { observations.append(passkeys.register(request(), anchor: window) { results.append($0) }) }
        XCTAssertEqual(results, [.failure(.failed), .failure(.failed)])
    }

    func testPasskeysAreOfferedOnlyWhereWindowsHasThem() {
        XCTAssertTrue(passkeys.isAvailable)
        host.isSupported = false
        XCTAssertFalse(passkeys.isAvailable)
    }

    func testAHostThatOnlyRegistersOffersNoSignIn() {
        host.signsIn = false
        XCTAssertFalse(passkeys.isAvailable)
        ask("a")
        XCTAssertEqual(results["a"], [nil])
        XCTAssertTrue(host.queries.isEmpty)
        register()
        XCTAssertEqual(host.registrations.count, 1)
    }
}
