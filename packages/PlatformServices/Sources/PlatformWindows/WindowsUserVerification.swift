import Foundation
import PlatformServices

public enum WindowsHelloAvailability: Int32, Sendable {
    case available = 0, deviceNotPresent = 1, notConfiguredForUser = 2, disabledByPolicy = 3, deviceBusy = 4
}

public enum WindowsHelloResult: Int32, Sendable {
    case verified = 0, deviceNotPresent = 1, notConfiguredForUser = 2, disabledByPolicy = 3, deviceBusy = 4, retriesExhausted = 5, canceled = 6
}

public struct WindowsBiometricFactors: OptionSet, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let face = WindowsBiometricFactors(rawValue: 0x02)
    public static let fingerprint = WindowsBiometricFactors(rawValue: 0x08)
    public static let iris = WindowsBiometricFactors(rawValue: 0x10)
    public static let all: WindowsBiometricFactors = [.face, .fingerprint, .iris]
}

public struct WindowsHelloState: Equatable, Sendable {
    public let availability: Int32
    public let present: WindowsBiometricFactors
    public let enrolled: WindowsBiometricFactors

    public init(availability: Int32, present: WindowsBiometricFactors, enrolled: WindowsBiometricFactors) {
        self.availability = availability
        self.present = present
        self.enrolled = enrolled
    }

    var biometry: PlatformBiometry {
        let usable = present.intersection(enrolled).intersection(.all)
        let factors = usable.isEmpty ? present : usable
        let kind: PlatformBiometryKind? = factors.contains(.face) ? .face : factors.contains(.fingerprint) ? .fingerprint : nil
        return PlatformBiometry(kind: kind, isAvailable: !usable.isEmpty && availability == WindowsHelloAvailability.available.rawValue)
    }
}

public protocol WindowsHelloHost: AnyObject {
    func readState(reply: @escaping (WindowsHelloState) -> Void)
    func requestVerification(message: String, reply: @escaping (_ result: Int32) -> Void) -> PlatformObservation
}

public final class WindowsUserVerification: PlatformUserVerification {
    private let host: WindowsHelloHost
    private let onMain: (@escaping () -> Void) -> Void
    private let state: PlatformVerificationState<WindowsHelloState?>
    private let prompts = PlatformPromptQueue()

    public init(host: WindowsHelloHost, onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.host = host
        self.onMain = onMain
        state = PlatformVerificationState(nil) { reply in host.readState { reply($0) } }
    }

    public var biometry: PlatformBiometry { state.current?.biometry ?? .none }

    public var isAvailable: Bool { state.current.map { $0.availability == WindowsHelloAvailability.available.rawValue } ?? true }

    public func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation {
        let message = String(String.UnicodeScalarView(reason.unicodeScalars.filter { $0.value != 0 }))
        let request = WindowsHelloRequest(host: host, method: method, message: message, onMain: onMain, completion: completion)
        prompts.add(request.start)
        return PlatformBlockObservation { request.cancel() }
    }
}

private final class WindowsHelloRequest {
    private let host: WindowsHelloHost
    private let method: PlatformUserVerificationMethod
    private let message: String
    private let onMain: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var completion: ((Result<Void, PlatformUserVerificationError>) -> Void)?
    private var turn: PlatformObservation?
    private var isFinished = false
    private var isPrompting = false
    private var prompt: PlatformObservation?

    init(host: WindowsHelloHost, method: PlatformUserVerificationMethod, message: String, onMain: @escaping (@escaping () -> Void) -> Void, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) {
        self.host = host
        self.method = method
        self.message = message
        self.onMain = onMain
        self.completion = completion
    }

    func start(_ turn: PlatformObservation) {
        let starts = lock.withLock {
            self.turn = turn
            return !isFinished
        }
        guard starts else { return close() }
        guard method == .biometrics else { return ask() }
        host.readState { [self] state in
            if state.biometry.isAvailable { ask() } else { end(.failure(.unavailable)) }
        }
    }

    func cancel() {
        withExtendedLifetime(takeCompletion()) { end(nil) }
    }

    private func takeCompletion() -> ((Result<Void, PlatformUserVerificationError>) -> Void)? {
        lock.withLock {
            defer { completion = nil }
            return completion
        }
    }

    private func ask() {
        onMain { [self] in
            let asks = lock.withLock {
                guard !isFinished, !isPrompting else { return false }
                isPrompting = true
                return true
            }
            guard asks else { return }
            keep(host.requestVerification(message: message) { [self] in answered($0) })
        }
    }

    private func answered(_ result: Int32) {
        switch WindowsHelloResult(rawValue: result) {
        case .verified: end(.success(()))
        case .canceled: end(.failure(.cancelled))
        case .deviceNotPresent, .notConfiguredForUser, .disabledByPolicy, .deviceBusy: end(.failure(.unavailable))
        case .retriesExhausted, nil: end(.failure(.failed))
        }
    }

    private func end(_ result: Result<Void, PlatformUserVerificationError>?) {
        lock.lock()
        guard !isFinished else { return lock.unlock() }
        isFinished = true
        let prompt = self.prompt
        let closes = turn != nil && (!isPrompting || prompt != nil)
        self.prompt = nil
        lock.unlock()
        prompt?.cancel()
        if let result { onMain { [self] in takeCompletion()?(result) } }
        if closes { close() }
    }

    private func close() {
        lock.withLock { turn }?.cancel()
    }

    private func keep(_ observation: PlatformObservation) {
        let isOpen: Bool = lock.withLock {
            if !isFinished { prompt = observation }
            return !isFinished
        }
        if !isOpen {
            observation.cancel()
            close()
        }
    }
}
