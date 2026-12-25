import Foundation

public enum PlatformBiometryKind: Hashable {
    case fingerprint, face
}

public struct PlatformBiometry: Equatable {
    public let kind: PlatformBiometryKind?
    public let isAvailable: Bool

    public init(kind: PlatformBiometryKind?, isAvailable: Bool) {
        self.kind = kind
        self.isAvailable = isAvailable
    }

    public static let none = PlatformBiometry(kind: nil, isAvailable: false)
}

public enum PlatformUserVerificationMethod: Hashable {
    case biometrics, deviceOwner
}

public enum PlatformUserVerificationError: Error, Hashable {
    case unavailable, cancelled, failed
}

public protocol PlatformUserVerification: AnyObject {
    var biometry: PlatformBiometry { get }
    func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation
}

package final class PlatformBiometryState {
    private let read: (@escaping (PlatformBiometry) -> Void) -> Void
    private let lock = NSLock()
    private var known = PlatformBiometry.none
    private var isRefreshing = false

    package init(read: @escaping (@escaping (PlatformBiometry) -> Void) -> Void) {
        self.read = read
        refresh()
    }

    package var current: PlatformBiometry {
        refresh()
        return lock.withLock { known }
    }

    private func refresh() {
        let starts: Bool = lock.withLock {
            defer { isRefreshing = true }
            return !isRefreshing
        }
        guard starts else { return }
        read { [weak self] biometry in
            guard let self else { return }
            self.lock.withLock { (self.known, self.isRefreshing) = (biometry, false) }
        }
    }
}

package final class DesktopVerificationRequest {
    package let lock = NSLock()
    package private(set) var isFinished = false
    private let deliver: (@escaping () -> Void) -> Void
    private var completion: ((Result<Void, PlatformUserVerificationError>) -> Void)?
    private var observations: [PlatformObservation] = []
    private var turn: PlatformObservation?

    package init(deliver: @escaping (@escaping () -> Void) -> Void, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) {
        (self.deliver, self.completion) = (deliver, completion)
    }

    package var hasTurn: Bool { turn != nil }
    package var hasObservations: Bool { !observations.isEmpty }

    package func takeTurn(_ turn: PlatformObservation, onOpen: () -> Void = {}) -> Bool {
        lock.withLock {
            self.turn = turn
            guard !isFinished else { return false }
            onOpen()
            return true
        }
    }

    package func closeTurn(onClose: () -> Void = {}) {
        lock.withLock { onClose(); return self.turn }?.cancel()
    }

    @discardableResult
    package func keep(_ observation: PlatformObservation) -> Bool {
        let isOpen: Bool = lock.withLock { if !isFinished { observations.append(observation) }; return !isFinished }
        if !isOpen { observation.cancel() }
        return isOpen
    }

    package func cancel(then body: () -> Void) { withExtendedLifetime(takeCompletion()) { body() } }
    package func dispatch(_ body: @escaping () -> Void) { deliver(body) }

    @discardableResult
    package func finish(_ result: Result<Void, PlatformUserVerificationError>?, locked: () -> Void = {}) -> Bool {
        let ended: [PlatformObservation]? = lock.withLock {
            guard !isFinished else { return nil }
            isFinished = true
            locked()
            defer { observations = [] }
            return observations
        }
        guard let ended else { return false }
        ended.forEach { $0.cancel() }
        if let result { deliver { [self] in takeCompletion()?(result) } }
        return true
    }

    private func takeCompletion() -> ((Result<Void, PlatformUserVerificationError>) -> Void)? {
        lock.withLock { defer { completion = nil }; return completion }
    }
}

public final class HeadlessUserVerification: PlatformUserVerification {
    public var biometry: PlatformBiometry
    public var results: [PlatformUserVerificationMethod: Result<Void, PlatformUserVerificationError>] = [:]

    public init(biometry: PlatformBiometry = .none) {
        self.biometry = biometry
    }

    public func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation {
        let result = results[method] ?? .failure(.unavailable)
        let work = DispatchWorkItem { completion(result) }
        DispatchQueue.main.async(execute: work)
        return PlatformBlockObservation { work.cancel() }
    }
}
