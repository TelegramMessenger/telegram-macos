import Foundation
import PlatformServices

public struct WindowsAssertionQuery: Equatable, Sendable {
    public let relyingParty: String
    public let clientDataJSON: Data
    public let hashAlgorithm: String
    public let userVerification: UInt32
    public let timeoutMilliseconds: UInt32

    init?(relyingParty: String, challenge: Data) {
        guard Self.isHostName(relyingParty), !challenge.isEmpty else { return nil }
        self.relyingParty = relyingParty
        let encoded = challenge.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        clientDataJSON = Data("{\"type\":\"webauthn.get\",\"challenge\":\"\(encoded)\",\"origin\":\"https://\(relyingParty)\",\"crossOrigin\":false}".utf8)
        hashAlgorithm = "SHA-256"
        userVerification = 2
        timeoutMilliseconds = 60_000
    }

    private static func isHostName(_ name: String) -> Bool {
        guard (1 ... 253).contains(name.utf8.count) else { return false }
        return name.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false).allSatisfy { label in
            guard (1 ... 63).contains(label.count), let first = label.first, let last = label.last else { return false }
            let hyphen = UInt8(ascii: "-")
            return first != hyphen && last != hyphen && label.allSatisfy { (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == hyphen }
        }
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

public protocol WindowsPasskeyHost: AnyObject {
    var isSupported: Bool { get }
    func getAssertion(_ query: WindowsAssertionQuery, for window: PlatformWindow, reply: @escaping (WindowsAssertion?) -> Void) -> PlatformObservation
}

public final class WindowsPasskeys: PlatformPasskeys {
    private let host: WindowsPasskeyHost
    private let onMain: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var last: WindowsPasskeyRequest?

    public init(host: WindowsPasskeyHost, onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.host = host
        self.onMain = onMain
    }

    public func assert(relyingParty: String, challenge: Data, anchor: PlatformWindow?, completion: @escaping (PlatformPasskeyAssertion?) -> Void) {
        guard let window = anchor, let query = WindowsAssertionQuery(relyingParty: relyingParty, challenge: challenge), host.isSupported else {
            return onMain { completion(nil) }
        }
        let request = WindowsPasskeyRequest(host: host, query: query, window: window, onMain: onMain, completion: completion)
        let previous: WindowsPasskeyRequest? = lock.withLock {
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
}

private final class WindowsPasskeyRequest {
    private let host: WindowsPasskeyHost
    private let query: WindowsAssertionQuery
    private let onMain: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private weak var window: PlatformWindow?
    private var completion: ((PlatformPasskeyAssertion?) -> Void)?
    private var isStarted = false
    private var isClosed = false
    private var prompt: PlatformObservation?
    private var closedHandlers: [() -> Void] = []

    init(host: WindowsPasskeyHost, query: WindowsAssertionQuery, window: PlatformWindow, onMain: @escaping (@escaping () -> Void) -> Void, completion: @escaping (PlatformPasskeyAssertion?) -> Void) {
        self.host = host
        self.query = query
        self.window = window
        self.onMain = onMain
        self.completion = completion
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
            guard let window = window else { return end(nil) }
            let asks: Bool = lock.withLock {
                guard !isStarted, completion != nil else { return false }
                isStarted = true
                return true
            }
            guard asks else { return close() }
            keep(host.getAssertion(query, for: window) { [self] in answered($0) })
        }
    }

    func cancel() {
        finish(nil)
    }

    private func answered(_ assertion: WindowsAssertion?) {
        guard let assertion = assertion, assertion.isComplete else { return end(nil) }
        end(PlatformPasskeyAssertion(credentialID: assertion.credentialID, clientDataJSON: query.clientDataJSON, authenticatorData: assertion.authenticatorData,
                                     signature: assertion.signature, userID: assertion.userID))
    }

    private func end(_ assertion: PlatformPasskeyAssertion?) {
        finish(assertion)
        close()
    }

    private func finish(_ assertion: PlatformPasskeyAssertion?) {
        lock.lock()
        let completion = self.completion, prompt = self.prompt
        self.completion = nil
        self.prompt = nil
        lock.unlock()
        prompt?.cancel()
        if let completion = completion { onMain { completion(assertion) } }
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
