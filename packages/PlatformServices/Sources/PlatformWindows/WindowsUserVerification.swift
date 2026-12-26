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
    private let prompt: PlatformPromptTurn<Result<Void, PlatformUserVerificationError>>
    private let lock = NSLock()
    private var hasTurn = false
    private var isPrompting = false

    init(host: WindowsHelloHost, method: PlatformUserVerificationMethod, message: String, onMain: @escaping (@escaping () -> Void) -> Void, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) {
        (self.host, self.method, self.message, self.onMain) = (host, method, message, onMain)
        prompt = PlatformPromptTurn(deliver: onMain, completion: completion)
    }

    func start(_ turn: PlatformObservation) {
        guard prompt.begin(turn) else { return }
        let isOpen = lock.withLock {
            guard prompt.isOpen else { return false }
            hasTurn = true
            return true
        }
        guard isOpen else { return prompt.close() }
        guard method == .biometrics else { return ask() }
        host.readState { [self] state in
            if state.biometry.isAvailable { ask() } else { end(.failure(.unavailable)) }
        }
    }

    func cancel() { prompt.cancel(afterDeliver: { [self] in closeIfReady(hadPrompt: $0) }) }

    private func ask() {
        onMain { [self] in
            let asks = lock.withLock {
                guard prompt.isOpen, !isPrompting else { return false }
                isPrompting = true
                return true
            }
            guard asks else { return }
            if !prompt.keep(host.requestVerification(message: message) { [self] in answered($0) }) { prompt.close() }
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

    private func end(_ result: Result<Void, PlatformUserVerificationError>) {
        prompt.finish(result, afterDeliver: { [self] in closeIfReady(hadPrompt: $0) })
    }

    private func closeIfReady(hadPrompt: Bool) {
        if lock.withLock({ hasTurn && (!isPrompting || hadPrompt) }) { prompt.close() }
    }
}
