import Foundation
import PlatformServices

public struct WindowsAssertionQuery: Equatable, Sendable {
    public let relyingParty: String
    public let clientDataJSON: Data
    public let hashAlgorithm: String
    public let userVerification: UInt32
    public let timeoutMilliseconds: UInt32

    init?(relyingParty: String, challenge: Data) {
        guard let clientData = PlatformPasskeyClientData(.signIn, relyingParty: relyingParty, challenge: challenge) else { return nil }
        self.relyingParty = clientData.relyingParty
        clientDataJSON = clientData.json
        hashAlgorithm = "SHA-256"
        userVerification = 2
        timeoutMilliseconds = 60_000
    }
}

public struct WindowsAssertion: Equatable, Sendable {
    public static let minimumAuthenticatorData = 37
    public static let maximumUserID = 64

    public let credentialID: Data
    public let authenticatorData: Data
    public let signature: Data
    public let userID: Data

    public init(credentialID: Data, authenticatorData: Data, signature: Data, userID: Data) {
        self.credentialID = credentialID
        self.authenticatorData = authenticatorData
        self.signature = signature
        self.userID = userID
    }

    var isComplete: Bool {
        !credentialID.isEmpty && !signature.isEmpty && authenticatorData.count >= Self.minimumAuthenticatorData && (1 ... Self.maximumUserID).contains(userID.count)
    }
}

public struct WindowsRegistrationQuery: Equatable, Sendable {
    public static let supportedAlgorithms: [Int32] = [-7, -257, -35, -258, -36, -259, -37, -38, -39]
    public static let maximumUserName = 256

    public let relyingParty: String
    public let clientDataJSON: Data
    public let hashAlgorithm: String
    public let userID: Data
    public let userName: String
    public let algorithms: [Int32]
    public let requiresResidentKey: Bool
    public let userVerification: UInt32
    public let attestation: UInt32
    public let timeoutMilliseconds: UInt32

    init?(_ request: PlatformPasskeyRegistrationRequest) {
        guard let clientData = PlatformPasskeyClientData(.registration, relyingParty: request.relyingParty, challenge: request.challenge),
              (1 ... WindowsAssertion.maximumUserID).contains(request.userID.count),
              let algorithms = Self.algorithms(request.algorithms) else { return nil }
        relyingParty = clientData.relyingParty
        clientDataJSON = clientData.json
        hashAlgorithm = "SHA-256"
        userID = request.userID
        let name = WindowsSearchIndex.sanitizeText(request.userName, maxUTF8Bytes: Self.maximumUserName)
        userName = name.isEmpty ? clientData.relyingParty : name
        self.algorithms = algorithms
        requiresResidentKey = true
        userVerification = 2
        attestation = 1
        timeoutMilliseconds = 120_000
    }

    private static func algorithms(_ accepted: [Int]) -> [Int32]? {
        guard !accepted.isEmpty else { return [-7, -257] }
        var seen = Set<Int32>()
        let usable = accepted.compactMap { Int32(exactly: $0) }.filter { supportedAlgorithms.contains($0) && seen.insert($0).inserted }
        return usable.isEmpty ? nil : usable
    }
}

public struct WindowsRegistration: Equatable, Sendable {
    public static let maximumCredentialID = 1023
    public static let maximumAttestation = 64 << 10

    public let credentialID: Data
    public let attestation: Data

    public init(credentialID: Data, attestation: Data) {
        self.credentialID = credentialID
        self.attestation = attestation
    }

    var isComplete: Bool {
        (1 ... Self.maximumCredentialID).contains(credentialID.count) && attestation.count <= Self.maximumAttestation && attestation.range(of: credentialID) != nil
    }
}

public struct WindowsPasskeyFailure: Error, Equatable, Sendable {
    public static let notImplemented = WindowsPasskeyFailure(status: Int32(bitPattern: 0x8000_4001))

    public let status: Int32

    public init(status: Int32) {
        self.status = status
    }

    var isCancelled: Bool {
        let cancelledByUser: UInt32 = 0x8009_0036, cancelled: UInt32 = 0x8007_04C7
        return [cancelledByUser, cancelled].contains(UInt32(bitPattern: status))
    }
}

public protocol WindowsPasskeyHost: AnyObject {
    var isSupported: Bool { get }
    var signsIn: Bool { get }
    func getAssertion(_ query: WindowsAssertionQuery, for window: PlatformWindow, reply: @escaping (WindowsAssertion?) -> Void) -> PlatformObservation
    func makeCredential(_ query: WindowsRegistrationQuery, for window: PlatformWindow, reply: @escaping (Result<WindowsRegistration, WindowsPasskeyFailure>) -> Void) -> PlatformObservation
}

public extension WindowsPasskeyHost {
    var signsIn: Bool { true }

    func makeCredential(_ query: WindowsRegistrationQuery, for window: PlatformWindow, reply: @escaping (Result<WindowsRegistration, WindowsPasskeyFailure>) -> Void) -> PlatformObservation {
        reply(.failure(.notImplemented))
        return PlatformBlockObservation {}
    }
}

public final class WindowsPasskeys: PlatformPasskeys {
    private let host: WindowsPasskeyHost
    private let onMain: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var last: WindowsPasskeyTurn?

    public init(host: WindowsPasskeyHost, onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.host = host
        self.onMain = onMain
    }

    public var isAvailable: Bool { host.isSupported && host.signsIn }

    public func assert(relyingParty: String, challenge: Data, anchor: PlatformWindow?, completion: @escaping (PlatformPasskeyAssertion?) -> Void) {
        guard let window = anchor, let query = WindowsAssertionQuery(relyingParty: relyingParty, challenge: challenge), isAvailable else {
            return onMain { completion(nil) }
        }
        begin(WindowsPasskeyRequest(window: window, cancelled: nil, onMain: onMain, completion: completion) { [host] window, answered in
            host.getAssertion(query, for: window) { answered($0.flatMap { Self.assertion($0, query) }) }
        })
    }

    public func register(_ request: PlatformPasskeyRegistrationRequest, anchor: PlatformWindow, completion: @escaping (Result<PlatformPasskeyRegistration, PlatformPasskeyError>) -> Void) -> PlatformObservation {
        guard let query = WindowsRegistrationQuery(request), host.isSupported else {
            onMain { completion(.failure(.failed)) }
            return PlatformBlockObservation {}
        }
        let registration = WindowsPasskeyRequest(window: anchor, cancelled: .failure(.cancelled), onMain: onMain, completion: completion) { [host] window, answered in
            host.makeCredential(query, for: window) { answered(Self.registration($0, query)) }
        }
        begin(registration)
        return PlatformBlockObservation { registration.cancel() }
    }

    private func begin(_ request: WindowsPasskeyTurn) {
        let previous: WindowsPasskeyTurn? = lock.withLock {
            defer { last = request }
            return last
        }
        if let previous = previous {
            previous.whenClosed { request.start() }
            previous.cancel()
        } else {
            request.start()
        }
    }

    private static func assertion(_ answer: WindowsAssertion, _ query: WindowsAssertionQuery) -> PlatformPasskeyAssertion? {
        guard answer.isComplete else { return nil }
        return PlatformPasskeyAssertion(credentialID: answer.credentialID, clientDataJSON: query.clientDataJSON, authenticatorData: answer.authenticatorData,
                                        signature: answer.signature, userID: answer.userID)
    }

    private static func registration(_ answer: Result<WindowsRegistration, WindowsPasskeyFailure>, _ query: WindowsRegistrationQuery) -> Result<PlatformPasskeyRegistration, PlatformPasskeyError> {
        switch answer {
        case let .success(credential) where credential.isComplete:
            return .success(PlatformPasskeyRegistration(credentialID: credential.credentialID, clientDataJSON: query.clientDataJSON, attestation: credential.attestation))
        case let .failure(failure) where failure.isCancelled: return .failure(.cancelled)
        default: return .failure(.failed)
        }
    }
}

private protocol WindowsPasskeyTurn: AnyObject {
    func whenClosed(_ handler: @escaping () -> Void)
    func start()
    func cancel()
}

private final class WindowsPasskeyRequest<Answer>: WindowsPasskeyTurn {
    private let cancelled: Answer
    private let onMain: (@escaping () -> Void) -> Void
    private let ask: (PlatformWindow, @escaping (Answer) -> Void) -> PlatformObservation
    private let lock = NSLock()
    private weak var window: PlatformWindow?
    private var completion: ((Answer) -> Void)?
    private var isStarted = false
    private var isClosed = false
    private var prompt: PlatformObservation?
    private var closedHandlers: [() -> Void] = []

    init(window: PlatformWindow, cancelled: Answer, onMain: @escaping (@escaping () -> Void) -> Void, completion: @escaping (Answer) -> Void,
         ask: @escaping (PlatformWindow, @escaping (Answer) -> Void) -> PlatformObservation) {
        self.window = window
        self.cancelled = cancelled
        self.onMain = onMain
        self.completion = completion
        self.ask = ask
    }

    func whenClosed(_ handler: @escaping () -> Void) {
        let runsNow: Bool = lock.withLock {
            if !isClosed { closedHandlers.append(handler) }
            return isClosed
        }
        if runsNow { handler() }
    }

    func start() {
        onMain { [self] in
            guard let window = window else { return end(cancelled) }
            let asks: Bool = lock.withLock {
                guard !isStarted, completion != nil else { return false }
                isStarted = true
                return true
            }
            guard asks else { return close() }
            keep(ask(window) { [self] in end($0) })
        }
    }

    func cancel() {
        finish(cancelled)
    }

    private func end(_ answer: Answer) {
        finish(answer)
        close()
    }

    private func finish(_ answer: Answer) {
        lock.lock()
        let completion = self.completion, prompt = self.prompt
        self.completion = nil
        self.prompt = nil
        lock.unlock()
        prompt?.cancel()
        if let completion = completion { onMain { completion(answer) } }
    }

    private func close() {
        let handlers: [() -> Void] = lock.withLock {
            defer { closedHandlers = [] }
            isClosed = true
            return closedHandlers
        }
        handlers.forEach { $0() }
    }

    private func keep(_ observation: PlatformObservation) {
        let isOpen: Bool = lock.withLock {
            if completion != nil { prompt = observation }
            return completion != nil
        }
        if !isOpen { observation.cancel() }
    }
}
